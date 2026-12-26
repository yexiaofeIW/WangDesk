# 自建服务端客户端接口约定

本文档描述自研管理后台需要提供给本客户端的接口。客户端只要求输入一次服务端地址；ID 服务器、Relay、API 地址和公钥由客户端自动获取并写入 RustDesk 配置。

## 总体流程

1. 用户首次启动客户端，输入服务端地址（域名或 IP，可带端口）。
2. 客户端请求 `GET https://<服务端地址>/api/client/bootstrap`。
3. 用户使用账号密码登录，或用管理员发出的邀请码注册并自行设置账号密码。
4. 登录成功后，客户端把当前电脑绑定到该账号，然后获取当前账号的设备列表。
5. 用户仍然使用 RustDesk 原有的“远端 ID + 设备密码”流程发起远程控制。

客户端只接受 HTTPS。如果使用 IP 地址，服务端需要为该 IP 配置可信证书，或使用客户端信任的内部 CA。不能用明文 HTTP 传输账号密码。

## 通用约定

- API 地址由 `bootstrap` 返回的 `apiServer` 指定；未返回时使用用户输入的服务端地址。
- 请求和响应的字符编码均为 UTF-8，JSON 内容使用 `Content-Type: application/json`。
- 需要登录的接口使用请求头：
  ```http
  Authorization: Bearer <accessToken>
  ```
- 非 2xx 响应建议返回：
  ```json
  {"message": "可展示给用户的错误信息"}
  ```
  客户端会优先读取 `message`，同时也兼容 `error`、`msg`。HTTP 401 会清除本地登录状态并回到登录页。
- 客户端对字段同时接受 camelCase 和 snake_case，例如 `accessToken` / `access_token`、`rustdeskId` / `rustdesk_id`。下文的示例使用 camelCase。

## 1. 获取客户端配置

```http
GET /api/client/bootstrap
```

无需认证。成功返回 `200`：

```json
{
  "serverName": "公司远程桌面",
  "idServer": "rd.example.com",
  "relayServer": "rd.example.com",
  "apiServer": "https://rd.example.com",
  "publicKey": "hbbspublickey..."
}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `serverName` | 否 | 登录页展示的名称；不返回时显示域名 |
| `idServer` | 是 | RustDesk ID/Rendezvous 服务器地址，不包含 `https://` |
| `relayServer` | 否 | RustDesk Relay 地址；不返回时使用 `idServer` |
| `apiServer` | 否 | 管理后台 API 的基地址，例如 `https://rd.example.com`；不返回时使用用户输入的服务端地址 |
| `publicKey` | 是 | RustDesk Server 的 `id_ed25519.pub` 公钥内容 |

`publicKey` 也可以使用 `serverPublicKey`、`public_key` 或 `key` 字段名。

客户端会把返回的配置写入 RustDesk 的 `custom-rendezvous-server`、`relay-server`、`api-server`、`key` 四项设置。用户不需要手工填写这些内容。`bootstrap` 请求本身需要走 HTTPS，避免公钥被中间人替换。

## 2. 账号密码登录

```http
POST /api/client/login
```

请求：

```json
{
  "username": "alice",
  "password": "secret"
}
```

成功返回 `200`：

```json
{
  "accessToken": "eyJ...",
  "refreshToken": "optional",
  "user": {
    "id": "1001",
    "username": "alice",
    "displayName": "Alice",
    "isAdmin": false
  }
}
```

`accessToken` 必填，客户端会保存登录状态并用于后续设备列表请求。`refreshToken` 可选，当前版本不使用它刷新令牌；令牌失效时重新登录即可。`user` 必须包含非空的 `username`，否则客户端会视为配置错误。`isAdmin` 用于控制客户端里“修改设备 ID”等仅管理员可用的入口，服务端仍会校验。

账号不存在或密码错误返回 `401`（也接受 `400`/`403`），响应体带 `message`。客户端会停留在登录页并显示该消息。

## 3. 使用邀请码注册

客户端先校验邀请码，通过后才显示设置用户名和密码的表单：

```http
POST /api/client/invite/verify
```

```json
{"inviteCode": "ABCD234567"}
```

有效时返回 `200` 和 `{"valid": true}`；无效、过期、撤销或用完时返回 `400` 并带 `message`。这个接口只校验，不消耗邀请码次数；最终注册时服务端仍会再次检查邀请码。

```http
POST /api/client/register
```

请求：

```json
{
  "inviteCode": "ABCD234567",
  "username": "alice",
  "password": "secret123",
  "displayName": "Alice"
}
```

成功返回与 `/api/client/login` 相同的 `accessToken` 和 `user` 结构。注册出来的账号固定为普通用户。客户端注册成功后会直接进入已登录状态。

邀请码由管理员在管理台生成，可设置有效期、最大使用次数并可撤销。邀请码无效、过期、已撤销或已用完时返回 `400`，响应带 `message`；用户名已存在返回 `409`。注册失败不应减少邀请码的可用次数。

## 4. 绑定当前电脑

```http
POST /api/client/devices/bind
Authorization: Bearer <accessToken>
```

请求：

```json
{
  "id": "123456789",
  "uuid": "client-uuid"
}
```

客户端每次登录成功后（不是每次刷新设备列表时）会发送当前电脑的 RustDesk ID。规则：

- 设备无归属：绑定到当前登录账号；
- 设备已属于当前账号：幂等成功；
- 设备已属于其他账号：改绑到当前登录账号；
- 请求中的 ID 尚未被心跳登记：创建一条设备记录并绑定。
- 退出登录不会清除归属，设备仍属于最后登录的账号；下次用另一个账号登录才会改绑。

绑定成功后，`/api/client/devices` 会返回该设备。通过“通过 ID 连接”临时连接的设备不会自动加入“我的设备”。

管理员修改设备 ID 前，可调用 `POST /api/client/devices/check-id`（请求 `{"id":"NEWID1234"}`，需要管理员 bearer token）。ID 已存在时返回 `409`，格式无效返回 `400`，可用返回 `200`；检查不会修改设备记录。

## 5. 获取当前账号的设备列表

```http
GET /api/client/devices
Authorization: Bearer <accessToken>
```

成功返回 `200`：

```json
{
  "items": [
    {
      "id": "device-1001",
      "rustdeskId": "123456789",
      "name": "财务部-01",
      "platform": "Windows",
      "online": true,
      "lastSeen": "2026-12-25T14:00:00+08:00"
    }
  ]
}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `rustdeskId` | 是 | RustDesk 设备 ID；如果未返回，客户端会尝试使用 `id` |
| `id` | 否 | 后台内部设备记录 ID |
| `name` | 否 | 设备显示名称，不返回时显示设备 ID |
| `alias` | 否 | 管理员设置的设备别名，用于官方样式卡片标题 |
| `hostname` | 否 | 设备主机名，与 `username` 一起显示在卡片说明行 |
| `username` | 否 | 设备登录用户名，与 `hostname` 一起显示在卡片说明行 |
| `platform` | 否 | 系统/平台文字 |
| `online` | 否 | 布尔值；不返回时客户端不显示在线状态 |
| `lastSeen` | 否 | 最后在线时间，原样显示 |

顶层也可以直接返回设备数组，或使用 `devices` / `data` 字段代替 `items`。返回的设备列表就是该账号在客户端看到的“我的设备”。每一个账号（包括管理员）都只返回 `owner` 等于自己登录用户名的设备；管理台 `/api/admin/devices` 才由管理员查看全部。

## 6. 退出登录

```http
POST /api/client/logout
Authorization: Bearer <accessToken>
```

该请求为尽力而为：客户端清除本地登录状态时调用，不依赖它的响应结果。可以返回 `204` 或 `200`。

## 客户端登录后的行为

- 配置好服务器地址后直接进入“主页”；未登录也能查看本机 ID、密码、在线状态并修改本机密码。
- 未登录时右上角只提供“登录”“注册”，不能发起远控；下方只保留“最近会话”和“我的设备”两个标签，内容为空并提示“请登录”。
- 登录后默认打开主页内的“我的设备”子标签，只显示当前账号名下的设备；“最近会话”保留连接任意 ID（包括不属于自己的设备）的记录。
- “最近会话”和“我的设备”共用官方卡片样式及“更改视图”菜单，支持大卡片、小卡片、列表三种视图；视图偏好保存在本机。
- 登录成功后会自动把当前电脑绑定到当前账号；设备原属于其他账号时会改绑；退出登录不会自动解绑。
- 点击设备只会把该设备的 RustDesk ID 带入原有远控流程；**仍然要求输入该设备的连接密码**，不会因为登录管理后台而免密。
- 主页顶部的“控制远程桌面”输入框保留手工输入任意远端 ID 的入口，不限制为该账号名下设备。
- RustDesk 原有的“记住密码”选项仍然有效。客户端退出当前平台账号或切换服务端时会清除当前已知设备的已保存设备密码。
- 管理后台登录只是客户端入口与设备列表权限，不改变 RustDesk 原有的设备连接认证机制。
- 自研客户端隐藏了依赖官方账号、官方更新和官方服务器的设置项：自动更新、连接结束备注、2FA/可信设备、MCP、网络页、打印机页，以及“关于”里的官网链接。

## 后台参考实现

仓库中的 `server/rustdesk-admin/` 是在现有管理后台源码上补齐上述接口的实现，原有 Pro 兼容接口和地址簿接口保持不变。

- 客户端登录成功后自动把当前电脑归属到登录账号，已有归属会被改绑；退出登录不解除归属。
- 管理员也可以在“设备台账 → 编辑 → 使用人（登录用户名）”调整归属。
- 客户端“我的设备”只显示 `owner` 等于当前登录用户名的设备，管理员账号也不例外；管理台仍可查看全部设备。
- 管理台新增“邀请码”页，管理员可以创建、复制和撤销邀请码。
- 设备在线状态和最近在线时间来自原有的 `/api/heartbeat`。
- 部署环境变量和 HTTPS 配置见 `server/rustdesk-admin/README.md`。
