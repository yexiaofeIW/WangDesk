# 自建服务端客户端接口约定

本文档描述自研管理后台需要提供给本客户端的接口。客户端只要求输入一次服务端地址；ID 服务器、Relay、API 地址和公钥由客户端自动获取并写入 RustDesk 配置。

## 总体流程

1. 用户首次启动客户端，输入服务端地址（域名或 IP，可带端口）。
2. 客户端请求 `GET https://<服务端地址>/api/client/bootstrap`。
3. 用户使用管理后台的账号密码登录。
4. 登录成功后，客户端获取当前账号的设备列表。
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
    "displayName": "Alice"
  }
}
```

`accessToken` 必填，客户端会保存登录状态并用于后续设备列表请求。`refreshToken` 可选，当前版本不使用它刷新令牌；令牌失效时重新登录即可。`user` 必须包含非空的 `username`，否则客户端会视为配置错误。

账号不存在或密码错误返回 `401`（也接受 `400`/`403`），响应体带 `message`。客户端会停留在登录页并显示该消息。

## 3. 获取当前账号的设备列表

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
| `platform` | 否 | 系统/平台文字 |
| `online` | 否 | 布尔值；不返回时客户端不显示在线状态 |
| `lastSeen` | 否 | 最后在线时间，原样显示 |

顶层也可以直接返回设备数组，或使用 `devices` / `data` 字段代替 `items`。返回的设备列表就是该账号有权限在客户端看到和连接的设备，过滤和授权由管理后台负责。

## 4. 退出登录

```http
POST /api/client/logout
Authorization: Bearer <accessToken>
```

该请求为尽力而为：客户端清除本地登录状态时调用，不依赖它的响应结果。可以返回 `204` 或 `200`。

## 客户端登录后的行为

- 默认打开“我的设备”页，也保留原有“Home”页。
- 点击设备只会把该设备的 RustDesk ID 带入原有远控流程；**仍然要求输入该设备的连接密码**，不会因为登录管理后台而免密。
- “通过 ID 连接”按钮保留手工输入远端 ID 的入口。
- RustDesk 原有的“记住密码”选项仍然有效。客户端退出当前平台账号或切换服务端时会清除当前已知设备的已保存设备密码。
- 管理后台登录只是客户端入口与设备列表权限，不改变 RustDesk 原有的设备连接认证机制。

## 后台参考实现

仓库中的 `server/rustdesk-admin/` 是在现有管理后台源码上补齐上述接口的实现，原有 Pro 兼容接口和地址簿接口保持不变。

- 管理员可以在“设备台账 → 编辑 → 使用人（登录用户名）”填写账号用户名，普通账号只能看到 `owner` 等于自己用户名的设备。
- 管理员账号可以看到全部设备。
- 设备在线状态和最近在线时间来自原有的 `/api/heartbeat`。
- 部署环境变量和 HTTPS 配置见 `server/rustdesk-admin/README.md`。
