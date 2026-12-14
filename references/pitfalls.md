# 手机远程 DSH：踩坑记录

每条按 **症状 → 根因 → 修法** 记录，均来自一次真实环境（Windows + DSH 0.3.0-rc.1 + `@linxin666/dsh-remote-web-ui` 0.4.22）。

---

## 1. pnpm 11 拦下 cloudflared 构建脚本

- 症状：安装 `@linxin666/dsh-remote-web-ui` 失败，报 `ERR_PNPM_IGNORED_BUILDS: cloudflared@0.7.3`。
- 根因：pnpm 11 默认不执行依赖的 postinstall。cloudflared 需要它在首次使用时下载本地二进制。
- 修法：在 profile 的 `pnpm-workspace.yaml` 写 `allowBuilds: { cloudflared@0.7.3: true }`，或让插件页代写。放行后再装一次。
- 备注：构建脚本跑完后 cloudflared 二进制还在后台从 GitHub 慢慢下载（实测约 50MB、几十分钟），期间隧道会启动失败，属正常。局域网方案不受影响。

---

## 2. 手机打不开任何地址：二维码铸不出来

- 症状：面板显示需要局域网绑定或公网地址；`POST /api/pair/issue` 返回 409 `lan-required`。
- 根因：宿主只绑定 `127.0.0.1`，没有手机可达地址，插件拒绝铸码。
- 修法：设置卡片打开“局域网访问”，或配置里 `lanBind: true`；或者开启 `autoTunnel: true`。

---

## 3. 桌面端打开 `http://127.0.0.1:<端口>` 显示 forbidden

两个不同的原因，别混：

- **从聊天/别的页面点链接**：浏览器带 `Sec-Fetch-Site: cross-site`，被宿主跨站校验 403，正文只有 9 个字节 `forbidden`。→ 地址栏直接输入，或用已打开的 DSH 窗口。
- **浏览器新开、从未登录**：看到的是 DSH 自带“连接到此 Host”登录页（401），不是插件面板。→ 用已登录 DSH 的那个窗口刷新。

验证方式：

```powershell
# 模拟地址栏（Sec-Fetch-Site: none）→ 401 登录页
Invoke-WebRequest http://127.0.0.1:<端口>/ -Headers @{'Host'='127.0.0.1:<端口>';'Sec-Fetch-Site'='none';'Sec-Fetch-Mode'='navigate';'Sec-Fetch-Dest'='document'} -SkipHttpErrorCheck
# 模拟跨站点链接 → 403 forbidden
Invoke-WebRequest http://127.0.0.1:<端口>/ -Headers @{'Host'='127.0.0.1:<端口>';'Sec-Fetch-Site'='cross-site';'Sec-Fetch-Mode'='navigate';'Sec-Fetch-Dest'='document'} -SkipHttpErrorCheck
```

---

## 4. 手机通过局域网 IP 访问报 403

- 症状：本机自测通，手机（同 WiFi）打开链接 403。
- 根因：插件转发器把请求以局域网 authority 送到回环上游，DSH 宿主的 `connection` Host 围栏只信任回环和 `trustedHosts`，于是直接拒绝。
- 修法：`connection.trustedHosts` 加上局域网 IP：

```yaml
- id: connection
  name: "@deepseek-ai/dsh-client-connection"
  config:
    trustedHosts:
      - 192.168.1.23
```

- 建议不带端口：无端口条目匹配任意端口，DSH 重启换端口也不用改。

---

## 5. 手机显示“此登录令牌无效或已过期”

- 根因：用户把插件的配对链接（`?pair=<32位>`）填进了 DSH 自带的登录框（只认 `?token=<43位>`）。两者不是一套令牌。
- 修法：完全跳过那个登录页。把二维码下方的完整链接粘到手机浏览器**地址栏**直接回车，或系统相机扫码。
- 如果配对成功后停到登录页，说明浏览器没保留配对 Cookie 或访问了 `/`。直接访问 `https://<id>.dsh-market.com/pair-app`。

---

## 6. 配对成功但黑屏 / 一直加载（固定中继）

- 症状：地址栏显示 `...dsh-market.com`，页面纯黑，进度条走不完。
- 实测数据 | 资源 | 经固定中继 | 经临时隧道 |
|---|---|---:|---:|
| 主 JS（459KB 未压缩 / 116KB gzip） | 慢时 20~27s | ~5s |
| 插件批包 1（6.8MB / 1.6MB gzip） | ~10s | ~8s |
| 插件批包 2（9.7MB / 2.2MB gzip） | 慢时 120s 超时 | — |
- 根因：中继经额外一跳 Worker，带宽受限，且首屏要拉约 16MB 的前端 JS。DSH 把 107 个插件的客户端打成 3 个批包一起加载，一个慢全部慢。
- 处理：
  - 配对后**至少等 30 秒**，别中途刷新；
  - 第二次打开有缓存会明显变快；
  - 同 WiFi 时改用局域网地址；
  - 不要为了“快”就关掉固定中继换成临时隧道——临时隧道域名每次重启都变，且无法通配加入 `trustedHosts`，会直接 403。

---

## 7. `relay: false` 之后全站 403

- 症状：改成直连临时隧道后，连 `/api/pair/status` 都返回 403。
- 根因：临时隧道域名为 `xxx.trycloudflare.com`，不在 `connection.trustedHosts`；DSH 重启后域名还会再次变化。`trustedHosts` 是精确匹配，不支持通配符（源码里每一项都经 `assertTrustedAuthority` 规范化后逐字比对）。
- 修法：恢复 `relay: true`，二维码与校验都固定回 `https://<id>.dsh-market.com`。改回后需要刷新二维码。

---

## 8. 改配置导致“突然重新连接”

- 根因：`autoTunnel` / `relay` 是隧道身份的一部分，变更会让 cloudflared 重启并重建到中继的连接；DSH 进程自身重启也会换端口（实测 57529 → 57646）并清空旧的临时令牌。
- 处理：改完等几秒，回到面板点“刷新二维码”重新扫。之后不要再频繁切换。

---

## 9. WorkBuddy 卡片 403：每个插件有自己的 trustedHosts

- 症状：手机界面能用，但一调用 WorkBuddy 卡片就提示“宿主拒绝了这张卡片的请求（HTTP 403）……请把它加进本插件的 trustedHosts”。
- 根因：`dsh-connect-workbuddy` 用自己的 `requireLoopback` 校验 `Host`/`Origin`，**不读取** `connection.trustedHosts`。
- 修法：在该插件自己的配置下加同一个 authority：

```yaml
- id: dsh-connect-workbuddy
  name: dsh-connect-workbuddy
  config:
    trustedHosts:
      - <id>.dsh-market.com
      - 192.168.1.23
```

- 验证：带配对 Cookie 请求 `/plugins/dsh-connect-workbuddy/usage?region=cn`，返回 200 且 `status: signed-in`。

---

## 10. 测试设备占满名额 / 误撤真机

- 根因：同一枚二维码可被多台设备使用，每配对一次就多一条设备记录（默认上限 4 台）。用 curl 自测会留下 `curl/` UA 的设备。
- 修法：用完调 `POST /api/pair/revoke {deviceId}` 撤销测试设备；手机真机 UA 不要动。也可以点面板里的“停止”一次撤销全部。

---

## 11. 开机自启脚本指向旧路径

- 症状：重启后手机打不开，以为要重新扫码。
- 根因：启动文件夹里的 `start-dsh-hidden.vbs` 启动的是旧的 `bin.js` 路径，该文件已不存在，DSH 根本没起来。
- 处理：要么手动打开 DSH 桌面程序，要么把脚本/快捷方式的目标改到当前安装路径。判断方式：

```powershell
$vbs = "$env:USERPROFILE\.dsh\start-dsh-hidden.vbs"
Get-Content $vbs -Raw
# 取出里面的 bin.js 路径，Test-Path 一下
```

---

## 12. 配对会不会多花 token？

不会。手机只是远程前端，模型请求与工具调用由电脑上的 DSH 宿主发起。手机首屏下载的是前端静态资源，消耗的是流量不是 token。会话标题生成、Auto review、子代理等后台行为与用哪台设备无关。
