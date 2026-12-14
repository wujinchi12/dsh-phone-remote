# 可直接复制的 profile 配置

文件位置：`%USERPROFILE%\.dsh\profiles\<profile名>\cordis.patch.yml`
改动前先备份：`Copy-Item cordis.patch.yml cordis.patch.yml.bak-<时间>`

## 1. 远程访问插件（局域网 + 公网固定入口）

```yaml
- id: remote-web-ui
  name: "@linxin666/dsh-remote-web-ui"
  config:
    lanBind: true
    autoTunnel: true
    relay: true
```

字段说明：

| 字段 | 说明 |
|---|---|
| `lanBind` | 运行期局域网转发器开关；热生效 |
| `autoTunnel` | 插件自己跑 Cloudflare 快速隧道 |
| `relay` | 快速隧道前置固定域名中继；默认 `true`，关掉后二维码变临时域名 |
| `trustedHosts` | 插件自己路由额外接受的 authority（如手动公网地址） |
| `publicBaseUrl` | 手动公网地址；`autoTunnel` 开启时被忽略 |
| `tokenTtlMs` | 二维码令牌有效期，默认 600000（10 分钟） |
| `maxDevices` | 设备上限，默认 4 |
| `idleExpireMs` | 设备会话空闲过期，默认 30 天 |

## 2. 宿主 connection（手机可达的 authority）

```yaml
- id: connection
  name: "@deepseek-ai/dsh-client-connection"
  config:
    trustedHosts:
      - 192.168.1.23
      - <id>.dsh-market.com
```

- 局域网 IP 不带端口 → 重启换端口不用改。
- 公网用固定中继域名；该值可从 `/api/pair/status` 的 `publicUrl` 或 `remote-web-ui-registry/desktop.json` 取得。

## 3. 第三方插件：WorkBuddy（各自独立）

```yaml
- id: dsh-connect-workbuddy
  name: dsh-connect-workbuddy
  config:
    trustedHosts:
      - <id>.dsh-market.com
      - 192.168.1.23
```

注意：编辑原有 `dsh-connect-workbuddy` 配置段时，是在同一个 `config:` 下追加 `trustedHosts:`，不要新起一个同名 id 块（会覆盖原配置）。

## 4. 端口与 authority 变化后要同步的位置

DSH 重启后端口可能变化；临时隧道域名每次重启都变。需要同步检查：

1. `connection.trustedHosts` 中带端口的条目
2. 第三方插件 `trustedHosts` 中带端口的条目
3. `lanBind` 转发器状态（`/api/pair/lan-bind` 的 `lanUrls`）
4. 面板二维码（旧令牌重启后失效，需要刷新）

## 5. 常用校验命令

```powershell
$port = 57646   # 以实际为准
# 插件是否 active
dsh plugin --profile desktop list | Select-String remote-web-ui
# 状态
(Invoke-WebRequest "http://127.0.0.1:$port/api/pair/status").Content
# 铸码
(Invoke-WebRequest "http://127.0.0.1:$port/api/pair/issue" -Method Post -Body '{}' -ContentType 'application/json').Content
```

## 6. 清理测试设备

```powershell
$dev = "$env:USERPROFILE\.dsh\remote-web-ui-devices.json"
$j = Get-Content $dev -Raw | ConvertFrom-Json
foreach ($p in $j.PSObject.Properties) {
  if ($p.Value.userAgent -match 'curl/' -or $p.Value.userAgent -match 'DiagnosticTest') {
    Invoke-WebRequest "http://127.0.0.1:$port/api/pair/revoke" -Method Post `
      -Body (@{ deviceId = $p.Name } | ConvertTo-Json) -ContentType 'application/json'
  }
}
```

只会撤销 UA 为 curl/诊断标记的测试设备，保留手机真机。
