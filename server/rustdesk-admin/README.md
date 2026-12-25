# RustDesk 管理后台（含托管客户端接口）

这是原 `rustdesk-admin` 管理台的源码，保留原管理界面和 Pro 兼容接口，同时增加新客户端使用的 `/api/client/*` 接口。

## 新增接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/client/bootstrap` | 返回 ID 服务器、Relay、API 地址和 RustDesk 公钥 |
| POST | `/api/client/login` | 用户账号密码登录，返回 `accessToken` |
| GET | `/api/client/devices` | 返回当前账号可见的设备 |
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
| `RD_CLIENT_API_SERVER` | 客户端访问本后台的 HTTPS 基地址，例如 `https://rd.example.com` |
| `RD_CLIENT_PUBLIC_KEY` | 直接提供 hbbs 公钥内容 |
| `RD_CLIENT_PUBLIC_KEY_FILE` | 公钥文件路径，默认 `/var/lib/rustdesk-server/id_ed25519.pub` |
| `RD_CLIENT_SERVER_NAME` | 登录页显示的服务端名称，可选 |

## 设备权限

- `admin` 账号可以看到全部设备。
- 普通账号只能看到 `devices.owner` 等于其 **登录用户名** 的设备。
- 管理员在管理台的“设备台账 → 编辑 → 使用人”填写用户名，即完成设备归属分配。
- 原有的 `/api/peers` 行为保持不变，仍返回全部设备，避免影响旧客户端。

设备在线状态由原有 `/api/heartbeat` 更新，`/api/client/devices` 用 `online` 和 `lastSeen` 返回。

## HTTPS

服务端支持直接加载 PEM 证书：

```bash
python3 server.py run \
  --host 0.0.0.0 --port 21124 \
  --db /var/lib/rustdesk-admin/admin.sqlite3 \
  --tls-cert /etc/rustdesk-admin/tls.crt \
  --tls-key /etc/rustdesk-admin/tls.key
```

也可以在前面放 Nginx/Caddy 做 TLS，反向代理时传递 `Host` 和 `X-Forwarded-Proto: https`。
客户端会校验 HTTPS 证书，生产环境应使用受客户端信任的证书。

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
