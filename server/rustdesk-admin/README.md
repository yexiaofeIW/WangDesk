# RustDesk 管理后台（含托管客户端接口）

这是原 `rustdesk-admin` 管理台的源码，保留原管理界面和 Pro 兼容接口，同时增加新客户端使用的 `/api/client/*` 接口。

## 新增接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/client/bootstrap` | 返回 ID 服务器、Relay、API 地址和 RustDesk 公钥 |
| POST | `/api/client/login` | 用户账号密码登录，返回 `accessToken` |
| POST | `/api/client/invite/verify` | 只校验邀请码是否有效，不消耗次数 |
| POST | `/api/client/register` | 使用邀请码注册普通账号，成功后返回登录凭据 |
| GET | `/api/client/devices` | 返回当前账号可见的设备 |
| POST | `/api/client/devices/bind` | 登录时把当前电脑绑定到登录账号，换账号时改绑 |
| POST | `/api/client/devices/check-id` | 管理员检查新设备 ID 是否可用 |
| POST | `/api/client/logout` | 注销当前 token |

`/api/login`、`/api/peers`、`/api/ab/*`、`/api/admin/*` 等原有接口保持兼容。

## 客户端配置来源

`bootstrap` 使用以下环境变量。未设置时：

- `idServer` 使用请求的 Host
- `relayServer` 使用 `idServer`
- `apiServer` 使用请求的协议 + Host（`X-Forwarded-Proto` 可指定反代协议）
- 公钥从 `/var/lib/rustdesk-server/id_ed25519.pub` 读取

| 环境变量 | 说明 |
|---|---|
| `RD_CLIENT_ID_SERVER` | 客户端连接的 hbbs 地址，可带端口，例如 `192.168.5.47` 或 `192.168.5.47:22116` |
| `RD_CLIENT_RELAY_SERVER` | hbbr 地址，可带端口 |
| `RD_CLIENT_API_SERVER` | 客户端访问本后台的基地址，可写 `http://` 或 `https://`，例如 `https://rd.example.com` |
| `RD_CLIENT_PUBLIC_KEY` | 直接提供 hbbs 公钥内容 |
| `RD_CLIENT_PUBLIC_KEY_FILE` | 公钥文件路径，默认 `/var/lib/rustdesk-server/id_ed25519.pub` |
| `RD_CLIENT_SERVER_NAME` | 登录页显示的服务端名称，可选 |

`server.py` 启动时会读取同目录下可选的 `admin.env`（只加载 `RD_*` 变量），方便 systemd 未设置 `EnvironmentFile` 时配置；已存在的环境变量优先。

### 管理后台仅限局域网

设置 `RD_ADMIN_LAN_ONLY=1` 后，管理页面、管理员登录相关接口和 `/api/admin/*` 只允许来自 `RD_ADMIN_LAN_CIDRS` 的客户端访问（默认 `192.168.5.0/24`，loopback 始终允许）。`/api/client/*`、`/api/heartbeat`、`/api/sysinfo` 和 `/download/client` 不受影响，家里的定制客户端仍可登录和远控。

## 设备权限

- `/api/client/devices` 只返回 `devices.owner` 等于当前**登录用户名**的设备，管理员账号也一样。
- 客户端登录成功后调用 `/api/client/devices/bind` 把当前电脑绑定到当前账号；如果该设备属于其他账号，会改绑到当前登录账号。
- 退出登录不会清除设备归属，设备仍属于最后登录的账号。
- 管理台的 `/api/admin/devices` 仍可查看全部设备，管理员可在“设备台账 → 编辑 → 使用人”转移归属。
- 修改设备 ID 仅管理员可以操作；新 ID 已存在时 `/api/client/devices/check-id` 返回 409，不覆盖、不合并。
- 原有的 `/api/peers` 行为保持不变，仍返回全部设备，避免影响旧客户端。

设备在线状态由原有 `/api/heartbeat` 更新，`/api/client/devices` 用 `online` 和 `lastSeen` 返回。

## 邀请码注册

- 管理员在管理台“邀请码”页生成邀请码，可设置有效期和最大使用次数（0 表示不限），也可撤销。
- 员工在新客户端登录页选择“注册账号”，输入邀请码并自行设置用户名、显示名称和密码。
- 客户端会先调用 `/api/client/invite/verify` 校验邀请码，通过后才显示设置账号密码的表单；验证不消耗邀请码次数，注册时服务端仍会再校验一次。
- 邀请码注册的账号固定为普通用户；不能通过邀请码注册管理员。
- 注册成功后客户端直接登录，并自动绑定当前电脑。
- `POST /api/client/register` 请求字段：`inviteCode`、`username`、`password`、`displayName`（可选）。
- 管理员邀请码接口：`GET /api/admin/invites`、`POST /api/admin/invites`、`PATCH /api/admin/invites/<id>`（`{"revoked": true}`）。

## 客户端下载

- 管理台左侧“客户端下载”页分别提供 Windows 和 macOS 两个发布位置；macOS 未上传时显示“尚未发布”，不影响 Windows。
- 每个平台保留多个版本：`GET /api/admin/client-packages` 返回 `packages`（当前最新版本）和
  `history`（旧版本列表，按上传时间倒序）；macOS 当前版本为 `null` 表示尚未上传。
- `POST /api/admin/client-packages/<windows|macos>` 上传包本体（最大 256 MB），需要携带
  `X-Package-Filename`（URL 编码）、`X-Package-Version`、`X-Package-Build-Date`。
  Windows 只接受包含 `rustdesk.exe` 的有效 zip；macOS 只接受 `.dmg`。
- 上传新版本后旧版本和文件继续保留；同一平台、同一版本号再次上传会替换该版本记录。
  公开下载地址：Windows 为 `GET /download/client`，macOS 为 `GET /download/client/macos`，均不需要管理员登录；
  历史版本使用返回信息里的 `downloadPath`（`GET /download/client/version/<id>`）。
- 管理台历史版本表格的“操作”列提供“删除”按钮；接口为 `DELETE /api/admin/client-packages/<windows|macos>/<id>`，仅管理员可调用。
  只能删除历史版本，当前最新版本会返回 409；删除会移除记录、清理未被其他版本引用的文件并写入审计日志。
- 旧的 `GET /api/admin/client-package`、`POST /api/admin/client-package` 保留为 Windows 平台的兼容入口。
- 文件默认保存到数据库同级的 `client-downloads/`（按平台和内容哈希命名），可用 `--download-dir` 指定目录。
  这里只放客户端，不放服务端部署包或密钥。

## 客户端主页与设置

- 配置服务器地址后先进入“主页”，未登录也能查看或修改本机被控信息；此时远控区域只显示登录、注册按钮。
- 主页下方只保留“最近会话”和“我的设备”两个标签：前者记录任意 ID 的连接，后者只显示 `owner` 为当前账号的设备。
- 登录后默认选中“我的设备”；退出登录后设备归属保留，主页回到未登录状态。
- 自研客户端不使用官方账号、官方更新和官方设置页面；自动更新、连接结束备注、2FA/可信设备、MCP、网络、打印机及官网链接等入口已隐藏。

## HTTPS / HTTP

客户端支持把管理后台地址配置为 `http://` 或 `https://`；不写协议时默认按 `https://` 处理。
HTTP 会明文传输账号密码和 Token，请只在可信网络中使用；能部署 HTTPS 时仍建议使用 HTTPS。

服务端支持直接加载 PEM 证书：

```bash
python3 server.py run \
  --host 0.0.0.0 --port 21124 \
  --db /var/lib/rustdesk-admin/admin.sqlite3 \
  --tls-cert /etc/rustdesk-admin/tls.crt \
  --tls-key /etc/rustdesk-admin/tls.key
```

也可以在前面放 Nginx/Caddy 做 TLS，反向代理时传递 `Host` 和 `X-Forwarded-Proto: https`。
使用 HTTPS 时，客户端会校验证书，生产环境应使用受客户端信任的证书。

如果直接启用 TLS，请使用 443（经反向代理）或 21114 以外的端口，并把该地址写进
`RD_CLIENT_API_SERVER`。RustDesk 内置心跳会把 `https://host:21114` 规范成
`https://host`（除非启用了 `allow-https-21114` 构建选项），使用 21114 直连会导致
心跳地址与客户端 API 地址不一致。用 443 时 `RD_CLIENT_API_SERVER` 写
`https://域名`；直接 TLS 可例如写 `https://域名:21124`。

## 测试

```bash
python3 tests/test_api.py
```

测试覆盖原有管理/Pro 接口和新增 `/api/client/*` 接口，包括账号权限过滤、在线状态、注销 token 失效和旧接口兼容。
