---
name: dsh-phone-remote
description: 让手机或另一台电脑远程使用本机 DeepSeek Harness（DSH）的完整实战手册：安装 @linxin666/dsh-remote-web-ui、放行 pnpm 构建脚本、配置局域网与 Cloudflare 公网隧道、固定中继域名、补全宿主与各插件的 trustedHosts、排查 forbidden / 空白页 / 令牌无效 / 卡片 403，并验证配对状态。当用户说“手机连 DSH”“手机扫码配对”“远程访问 Web GUI”“电脑关机后手机还能用吗”“workbuddy 卡片 403”时使用。Triggers: dsh remote web ui, phone pairing, qr code, cloudflared, trustedHosts, forbidden, 手机远程 DSH, 扫码配对。
metadata:
  author: "wujinchi12"
  version: "1.0.0"
---

# 手机远程用 DSH：从安装到稳定可用

这份 skill 来自一次真实的排障：手机上扫码配对了七八次，界面一直在“加载—白屏—forbidden—令牌无效”之间打转。最终跑通的不是某一条命令，而是**四个独立的门**都被正确配置了。

先记住一句话：**手机上看到的所有报错，99% 不是配对码坏了，而是某一层的 Host 校验或连接方式没配对。**

---

## 一、架构：你连的到底是谁

```
手机浏览器
   │  https://<id>.dsh-market.com   （固定中继，默认）
   │       或 https://xxx.trycloudflare.com  （临时隧道）
   ▼
Cloudflare 边缘
   │
   ▼
cloudflared（插件自动拉起）─────► 127.0.0.1:<端口>  ──►  DSH 宿主（Web GUI + API）
                                         │
   插件 @linxin666/dsh-remote-web-ui ─────┘
     · 自己是 web 路由：/pair-accept /pair-app /pair-app.sw.js /api/pair/*
     · 自己是 API 通道：/remote/*
     · 自己的 Host 白名单：trustedHosts
```

三个关键事实：

1. **配对不等于登录。** 插件的配对令牌（32 位，`?pair=...`）和 DSH 自带的登录令牌（43 位，`?token=...`）是两套东西，在“连接到此 Host”输入框里填配对链接永远报“令牌无效”。
2. **Host 校验是多层的。** 宿主 `connection.trustedHosts`、插件 `remote-web-ui.trustedHosts`、以及**每个第三方插件自己的 `trustedHosts`**（例如 `dsh-connect-workbuddy`）互相不读取、互不继承。
3. **端口和临时域名会变。** DSH 重启后监听端口可能换（如 57529 → 57646）；Cloudflare 临时隧道域名每次重启都重新生成，trustedHosts 是精确匹配、不支持通配符。

---

## 二、最短可用路径（同一 WiFi）

目标是手机和电脑在同一个局域网，不碰公网。

### 1. 安装插件

```powershell
dsh plugin --profile desktop add @linxin666/dsh-remote-web-ui@latest
```

pnpm 11 会拦下 `cloudflared@0.7.3` 的构建脚本。让它写入 `pnpm-workspace.yaml`：

```yaml
allowBuilds:
  cloudflared@0.7.3: true
```

点插件页的“允许构建脚本并重试”，或者直接改完重跑安装。装好后确认插件条目是 `active`。

### 2. 打开局域网绑定

在 profile 的 `cordis.patch.yml` 里追加（路径：`C:\Users\<你>\.dsh\profiles\desktop\cordis.patch.yml`）：

```yaml
- id: remote-web-ui
  name: "@linxin666/dsh-remote-web-ui"
  config:
    lanBind: true
```

热加载，不用重启。验证：

```powershell
Invoke-WebRequest http://127.0.0.1:<端口>/api/pair/lan-bind
# forward.listening 应为 true，lanUrls 里有你的局域网 IP
```

### 3. 让宿主信任局域网 authority

```yaml
- id: connection
  name: "@deepseek-ai/dsh-client-connection"
  config:
    trustedHosts:
      - 192.168.1.23          # 建议不带端口：端口无关，重启换端口不用改
```

不写这一条，手机通过局域网 IP 访问会直接拿到 403 `forbidden`（实测：`10.102.197.211:57529` 返回 403，而 `127.0.0.1` 正常）。

### 4. 出二维码并配对

回到 DSH 窗口 → 设置 → Web 插件 → 远程访问 → 扫码（或地址栏粘贴链接）。面板每次生成一次性令牌，默认 10 分钟有效。

---

## 三、不在同一 WiFi：公网方案

在 `remote-web-ui.config` 里加：

```yaml
    autoTunnel: true
    relay: true        # 默认开；指向固定域名，重启不变
```

- `relay: true`（推荐）：二维码固定指向 `https://<id>.dsh-market.com`，重启后书签与 Cookie 继续有效。
- `relay: false`：走 `https://xxx.trycloudflare.com` 临时隧道。**不推荐**，除非你已经把这次的新域名加进了 `connection.trustedHosts`；下次重启域名会变，手机立刻 403。

**注意**：改 `autoTunnel` / `relay` 会让隧道整体重启，手机端表现成“重新连接”，这是正常现象。

### 固定域名也要进 trustedHosts

```yaml
    trustedHosts:
      - 192.168.1.23
      - <id>.dsh-market.com
```

---

## 四、最容易漏：每个插件的 trustedHosts 各管各的

手机能打开主界面，但点开某些插件卡片（例如 WorkBuddy）报：

> 宿主没有认出你打开这个页面所用的地址……请把它加进本插件的 trustedHosts 设置

原因是该插件有**独立的** Host 校验，只读自己的配置。修法是在该插件的配置段里单独加：

```yaml
- id: dsh-connect-workbuddy
  name: dsh-connect-workbuddy
  config:
    trustedHosts:
      - <id>.dsh-market.com
      - 192.168.1.23
```

判断是哪个插件：提示文字里一般点名插件；或看页面发出的请求路径（`/plugins/<插件名>/...`）。

---

## 五、手机端操作与常见报错

| 现象 | 真正原因 | 处理 |
|---|---|---|
| 点开链接显示 `forbidden` | 从微信/聊天窗口点链接带了跨站标记，被宿主 403 | **不要点链接**。用系统相机扫码，或把二维码下面那条链接复制到 Chrome/Safari **地址栏**粘贴 |
| 页面显示 “连接到此 Host” 输入框，填了报“登录令牌无效” | 你在填 DSH 自带登录令牌框，手里拿的是插件配对链接 | 别用那个框；直接地址栏访问 `https://<id>.dsh-market.com/pair-accept?pair=...` |
| `http://127.0.0.1:<端口>` 在手机打不开 | 手机上 127.0.0.1 是手机自己 | 用二维码里的地址 |
| 配对后长时间黑屏 / 一直转圈 | 经固定中继加载首屏约 16MB 前端资源，冷启动很慢 | 等 30 秒以上；不要中途刷新。第二次打开会快很多 |
| 刷新后掉回登录页 | 浏览器没有保留配对 Cookie，或访问了 `/` 而不是 `/pair-app` | 直接访问 `/pair-app`；仍失效就重新扫码 |
| `Host not trusted` / `403 forbidden` | 当前 authority 不在对应插件的 trustedHosts 里 | 按上面第二、四节补 |

**端口和密码类小贴士**

- `trustedHosts` 里**不带端口的条目匹配该主机任意端口**，带端口只匹配那一个。写局域网 IP 时建议不带端口。
- 插件面板里设备上限默认 4 台、会话空闲 30 天过期；测试用 curl 生成的设备会占名额，用完要在面板里撤销或调 `/api/pair/revoke`。
- `cordis.patch.yml` 每次改前备份：`Copy-Item cordis.patch.yml cordis.patch.yml.bak-<时间>`。

---

## 六、验证清单（配完照着跑）

```powershell
$base = "http://127.0.0.1:<端口>"
Invoke-WebRequest "$base/api/pair/status"          # 看 tunnel / relay / deviceCount / onlineCount
Invoke-WebRequest "$base/api/pair/lan-bind"        # 看 bindHost / forward.listening / firewall
Invoke-WebRequest "$base/api/pair/issue" -Method Post -Body '{}' -ContentType 'application/json'
```

更完整的诊断脚本见 `scripts/diagnose.ps1`。它只做只读检查并给出一条条修复建议。

---

## 七、电脑关机后还能用吗？

- 关机/休眠期间**不能**，手机连的是你电脑上的 DSH。
- 开机后：配对 Cookie 在手机浏览器里，设备会话持久化在 `remote-web-ui-devices.json`，固定域名与身份密钥持久化在 `remote-web-ui-registry/`。启动 DSH、隧道恢复后，**用原地址打开通常不用重新扫码**。
- 需要重新扫码的情况：清除了浏览器站点数据、面板里撤销过设备、空闲超过 30 天、点了“停止”。
- **开机自启要自己保证**。检查启动脚本/快捷方式实际指向的 `bin.js` 路径是否存在——实测有个 `start-dsh-hidden.vbs` 指向早已不存在的旧路径，需要改成当前安装位置，否则每次开机要手动开 DSH。

---

## 文件索引

| 文件 | 内容 |
|---|---|
| `README.md` | 仓库说明与安装方式 |
| `references/pitfalls.md` | 逐条踩坑记录：症状 → 根因 → 修法 |
| `references/architecture.md` | 路由、Host 校验、登录 vs 配对、trustedHosts 匹配规则 |
| `references/config.md` | 可直接复制的 profile 配置片段与字段说明 |
| `scripts/diagnose.ps1` | 只读诊断脚本 |
