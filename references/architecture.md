# 架构与校验规则

## 路由

插件 `@linxin666/dsh-remote-web-ui` 在宿主 webserver 上注册这些精确路由（`src/routes.ts` 的 `PAIR_PATHS`）：

| 路由 | 作用 |
|---|---|
| `POST /api/pair/issue` | 铸造一枚限时配对令牌；仅回环可调用 |
| `GET /api/pair/status` | 配对状态；回环返回完整快照，公网只返回最小字段 |
| `POST /api/pair/revoke` `stop` `rename` `merge` | 设备管理；仅回环 |
| `GET /pair-accept?pair=<token>` | 手机打开的入口：校验令牌、种 `dsh_pair` Cookie、303 到 `/pair-app?grant=...` |
| `GET /pair-app?grant=<一次性>` | 交付打过补丁的官方应用壳，并在 `<head>` 注入设备捕获脚本 |
| `GET /pair-app.sw.js` | service worker：接管 https 源上对 `/` 的导航 |
| `/remote/*` | 配对后的 API/WebSocket 通道；按请求校验 `dsh_pair` 设备 Cookie |

配对成功后，客户端对 `/api/*` 的 fetch 会被改写为 `/remote/api/*`，并附带设备凭据；手机通过 `/remote` 走完整主机 API。

## 两套令牌，别混

| | 配对令牌 | DSH 登录令牌 |
|---|---|---|
| 生成方 | 插件面板 / `POST /api/pair/issue` | 主程序：设置 → 远程连接 |
| 形态 | 32 位 hex，`?pair=` | 43 位 base64url，`?token=` |
| 消费方 | `/pair-accept` 与 `/api/pair/accept` | 宿主自带“连接到此 Host”页 |
| 默认有效期 | 10 分钟（`tokenTtlMs`） | 主程序控制 |

把插件配对链接粘到宿主登录框，解析不到 `token` 参数 → “此登录令牌无效或已过期”。

## Host 校验在哪几层

1. **宿主 webserver**：`authorize()` 遇到策略为 deny 直接 403，正文 `forbidden`。
2. **`@deepseek-ai/dsh-client-connection`**：监听 `webserver/authorize`，用自己的 `isTrustedApiRequest` 判定：Host 必须是回环、监听地址或 `trustedHosts` 之一；`Sec-Fetch-Site: cross-site` 直接拒绝；有 `Origin` 时必须与 Host 同 authority。拒绝返回 `{kind:'deny', status:403}`。
3. **插件 `routes.ts` 的 `lanFence`/`isTrustedApiRequest`**：同样看 Host 白名单 + 浏览器标记。它的 `trustedHosts` 来自**插件自己的 config 和 `DSH_REMOTE_TRUSTED_HOSTS` 环境变量**。
4. **第三方插件**：各自实现，互相独立。如 `dsh-connect-workbuddy` 的 `requireLoopback` 读它自己的 `config.trustedHosts`，不读宿主配置。

## trustedHosts 匹配规则（connection）

- 配置项必须能经 WHATWG URL 解析且规范化后与原文一致，否则启动时报错。
- 带显式端口：只匹配该 `hostname:port`。
- 不带端口：匹配该主机名任意端口。
- 比较时大小写不敏感、默认端口归一化。
- **不支持通配符 / 后缀匹配**：`*.trycloudflare.com` 不会生效（会被当普通字符串解析失败或永不匹配）。

因此：局域网 IP 建议不带端口；公网入口用 `relay: true` 的固定 `<id>.dsh-market.com`，避免每次重启换临时域名。

## 局域网转发器

`lanBind: true` 时插件启动运行时转发器：在本机局域网 IPv4、web 端口上监听，请求转发到 `127.0.0.1:<同端口>`，并覆盖 `Host` 为局域网 authority、追加 `X-Forwarded-For`。因此：

- 宿主 `connection` 必须信任该局域网 authority，否则回环上游以 403 拒绝；
- 桌面浏览器在局域网 authority 上打开会看到“配对面板仅限本机使用”（控制端点仅回环）；
- 不写任何 profile 文件，切换即时生效。

## 网络与持久化

- 配对设备会话：`%USERPROFILE%\.dsh\remote-web-ui-devices.json`，默认空闲 30 天（`idleExpireMs`）过期。
- 固定中继身份与密钥：`%USERPROFILE%\.dsh\remote-web-ui-registry\desktop.json`。
- 中继连接状态：`%USERPROFILE%\.dsh\remote-web-ui-relay-bridge.json`。
- 二维码令牌不持久化：重启后旧的 `/pair-accept?pair=...` 链接失效，需要刷新二维码；**已配对设备的 Cookie 不受影响**。

## cloudflared 启动参数（relay 开启时）

```
cloudflared.exe tunnel --url http://127.0.0.1:<端口> --no-autoupdate --protocol http2 \
  --http-host-header <id>.dsh-market.com
```
`--http-host-header` 把源站看到的 Host 固定成中继域名；关闭 relay 时这个参数消失，源站看到的是临时隧道域名，于是触发第 7 条坑。

## 隧道/中继状态字段（`/api/pair/status` 回环视图）

- `tunnel.state`: `running` / `failed` / `starting`
- `relay.state`: `running` / `idle` / 其它
- `publicUrl`: 当前二维码使用的公网基址
- `lanAvailable` / `lanAddresses`
- `deviceCount` / `onlineCount`
- `phase`: `connected` / `waiting` / `disconnected` / `lan-required`
