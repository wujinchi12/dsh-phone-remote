# 手机远程用 DSH（dsh-phone-remote）

一份踩过坑的实战手册：**把手机或另一台电脑接到本机 DeepSeek Harness 的 Web GUI 上**，包括安装、局域网、Cloudflare 公网隧道、固定域名中继，以及那一长串 `forbidden`、白屏、令牌无效、卡片 403 的根因和修法。

2026 年 12 月的一个晚上，为了在手机上用 DSH，扫码配对了七八次：先是安装被 pnpm 拦、然后局域网地址 403、公网链接 forbidden、填进登录框报令牌无效、配对成功却一直黑屏、修好了主界面又发现 WorkBuddy 卡片 403。全部跑通后，把那晚的经验整理成了这份技能。

---

## 三条最贵的教训（先看这个）

**1. 手机上看到的报错，大多不是配对码坏了。**
`forbidden` 是宿主的跨站/Host 校验，不是链接失效；一直黑屏是中继加载十几 MB 前端太慢，不是配对失败；停在登录页是走错了入口，不是没配对。先认错层，再动手。

**2. Host 校验是多层的，每层各管各的。**
宿主 `connection.trustedHosts`、插件自己的 `trustedHosts`、第三方插件（如 `dsh-connect-workbuddy`）自己的 `trustedHosts`，互相不继承。主界面能打开不代表卡片也能用；发现哪个插件报 403，就去那个插件的配置段里加同一个 authority。

**3. 别关固定中继。**
`relay: true` 时二维码固定指向 `<id>.dsh-market.com`，重启不变；关掉后是 `xxx.trycloudflare.com`，每次重启换域名，而 `trustedHosts` 是精确匹配不支持通配符，手机立刻 403。临时隧道域名虽然偶尔快一点，但不值得。

---

## 里面有什么

| 文件 | 内容 |
|---|---|
| `SKILL.md` | 技能本体：架构 → 同 WiFi 最短路径 → 公网方案 → 插件级 trustedHosts → 手机端操作与排错表 → 验证清单 → 关机重启后能否免扫码 |
| `references/pitfalls.md` | **12 条真实踩坑**：症状 → 根因 → 修法（pnpm 拦脚本、lan-required、403 的两种来源、登录令牌 vs 配对令牌、中继慢致白屏、relay 关掉后全站 403、隧道重启、WorkBuddy 403、测试设备占名额、自启脚本失效…） |
| `references/architecture.md` | 路由表、两套令牌对比、四层 Host 校验、trustedHosts 匹配规则、转发器与持久化文件 |
| `references/config.md` | 可直接复制的 `cordis.patch.yml` 片段、字段说明、校验命令、清理测试设备 |
| `scripts/diagnose.ps1` | 只读诊断脚本：查 profile 配置、找端口、看隧道/中继状态、局域网转发、设备数、启动项 |

---

## 怎么装

### 方式一：DSH（一行 PowerShell，推荐）

把技能放进当前项目的技能目录，新开会话就能用：

```powershell
$d="$PWD\.agents\skills\dsh-phone-remote"
New-Item -ItemType Directory -Force $d | Out-Null
Invoke-WebRequest "https://codeload.github.com/wujinchi12/dsh-phone-remote/zip/main" -OutFile "$env:TEMP\dp.zip"
Expand-Archive "$env:TEMP\dp.zip" "$env:TEMP\dp" -Force
Copy-Item "$env:TEMP\dp\dsh-phone-remote-main\*" $d -Recurse -Force
Remove-Item "$env:TEMP\dp","$env:TEMP\dp.zip" -Recurse -Force
```

装到全局（所有项目都能用）：把 `$d` 换成 `"$env:USERPROFILE\.dsh\skills\dsh-phone-remote"`。

### 方式二：git / gh

```bash
git clone --depth 1 https://github.com/wujinchi12/dsh-phone-remote.git
# 或者
gh repo clone wujinchi12/dsh-phone-remote
```

### 方式三：只要文件，不装

```powershell
Invoke-WebRequest "https://raw.githubusercontent.com/wujinchi12/dsh-phone-remote/main/SKILL.md" -OutFile "SKILL.md"
```

### 方式四：给别的 AI 用

`SKILL.md` 就是个带 YAML 头的 Markdown。支持 skill 约定的工具放对应目录；不支持的，当普通文档喂给它就行。

| 工具 | 放哪里 |
|---|---|
| **DeepSeek Harness** | `<项目>\.agents\skills\dsh-phone-remote\SKILL.md` |
| **Claude Code** | `%USERPROFILE%\.claude\skills\dsh-phone-remote\SKILL.md` 或项目内 `.claude\skills\` |
| **Cursor / Windsurf** | 对应 rules 目录，头部补 `description` |
| **网页版聊天** | 开新对话，把 `SKILL.md` 全文贴进第一条消息 |

---

## 环境与版本

- Windows 11 + DSH `0.3.0-rc.1`（桌面版）
- 插件 `@linxin666/dsh-remote-web-ui@0.4.22`
- pnpm 11.28.5

不同版本的界面文字与字段名可能略有出入，但“多层 Host 校验 + 固定中继域名 + 配对与登录是两套令牌”这三条不变。

---

## 这个仓库不包含

- 任何凭证、密钥、设备 ID、真实域名实例 ID（全部用占位符）
- 可自动改你 profile 的一键脚本——诊断脚本是只读的，配置改动按 `references/config.md` 手动粘贴

随便用，怎么改都行。
