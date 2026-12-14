param(
  [int]$Port = 0,
  [string]$Profile = 'desktop'
)

# DSH 手机远程配对只读诊断脚本
# 用法：
#   pwsh -File diagnose.ps1
#   pwsh -File diagnose.ps1 -Port 57646 -Profile desktop

$ErrorActionPreference = 'Stop'
$dshHome = Join-Path $env:USERPROFILE '.dsh'
$profileDir = Join-Path $dshHome "profiles\$Profile"
$patchFile = Join-Path $profileDir 'cordis.patch.yml'

function Section($t) { Write-Host "`n=== $t ===" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "  [OK]   $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [WARN] $m" -ForegroundColor Yellow }
function Bad($m)  { Write-Host "  [BAD]  $m" -ForegroundColor Red }
function Info($m) { Write-Host "         $m" }

# ---------- 1. profile 与配置 ----------
Section '1. Profile 配置'
if (-not (Test-Path $patchFile)) {
  Bad "找不到 $patchFile"
  exit 1
}
$patch = Get-Content $patchFile -Raw
if ($patch -match 'id:\s*remote-web-ui') { Ok 'cordis.patch.yml 含有 remote-web-ui 配置块' } else { Warn '未找到 remote-web-ui 配置块（可能在 bundle 层）' }

$m = [regex]::Match($patch, '(?ms)^- id:\s*remote-web-ui\r?\n.*?(?=^- id:|\z)')
if ($m.Success) {
  $block = $m.Value
  if ($block -match 'lanBind:\s*true') { Ok 'lanBind: true' } else { Warn 'lanBind 未开启' }
  if ($block -match 'relay:\s*false') { Warn 'relay: false —— 会用临时隧道域名，重启后域名变化，容易 403' } else { Ok 'relay 为 true 或默认' }
  if ($block -match 'autoTunnel:\s*true') { Ok 'autoTunnel: true（公网可用）' } else { Info 'autoTunnel 未开启（仅局域网）' }
}

$cm = [regex]::Match($patch, '(?ms)^- id:\s*connection\r?\n.*?(?=^- id:|\z)')
if ($cm.Success -and $cm.Value -match 'trustedHosts') {
  Ok 'connection.trustedHosts 已配置'
  $hosts = [regex]::Matches($cm.Value, '(?m)^\s*-\s+([A-Za-z0-9][A-Za-z0-9.\-:\[\]]*)\s*$') | ForEach-Object { $_.Groups[1].Value }
  $hosts | ForEach-Object { Info "trustedHost: $_" }
  if ($hosts | Where-Object { $_ -match '\*' }) { Warn 'trustedHosts 不支持通配符，*.xxx 不会生效' }
} else {
  Warn 'connection.trustedHosts 未配置 —— 手机经局域网/公网域名访问会 403'
}

if ($patch -match 'id:\s*dsh-connect-workbuddy') {
  $wm = [regex]::Match($patch, '(?ms)^- id:\s*dsh-connect-workbuddy\r?\n.*?(?=^- id:|\z)')
  if ($wm.Success -and $wm.Value -match 'trustedHosts') { Ok 'dsh-connect-workbuddy 有独立 trustedHosts' }
  else { Warn 'dsh-connect-workbuddy 未配置自己的 trustedHosts —— 手机端 WorkBuddy 卡片会 403' }
}

# ---------- 2. 找监听端口 ----------
Section '2. 查找 DSH 端口'
if ($Port -le 0) {
  $ports = @(57529, 57646, 3080, 5760, 5761, 5762, 5763, 5764, 5765, 5767)
  $found = @()
  foreach ($p in $ports) {
    try {
      $r = Invoke-WebRequest -Uri "http://127.0.0.1:$p/api/pair/status" -TimeoutSec 2 -UseBasicParsing -SkipHttpErrorCheck
      if ($r.StatusCode -eq 200) { $found += $p }
    } catch {}
  }
  if ($found.Count -gt 0) { $Port = $found[0] } else {
    # 从监听套接字里找处于监听状态的端口，再按 /api/pair/status 探一遍
    $candidates = netstat -ano | Select-String 'LISTENING' | ForEach-Object {
      if ($_ -match '127\.0\.0\.1:(\d+)\s') { [int]$Matches[1] }
    } | Sort-Object -Unique
    foreach ($p in $candidates) {
      try {
        $r = Invoke-WebRequest -Uri "http://127.0.0.1:$p/api/pair/status" -TimeoutSec 1 -UseBasicParsing -SkipHttpErrorCheck
        if ($r.StatusCode -eq 200) { $Port = $p; break }
      } catch {}
    }
  }
}
if ($Port -le 0) { Bad '未找到提供 /api/pair/status 的 DSH 端口，请用 -Port 指定'; exit 1 }
Ok "使用端口 $Port"
$base = "http://127.0.0.1:$Port"

# ---------- 3. 配对状态 ----------
Section '3. 配对/隧道状态'
try {
  $st = (Invoke-WebRequest -Uri "$base/api/pair/status" -TimeoutSec 5 -UseBasicParsing -SkipHttpErrorCheck).Content | ConvertFrom-Json
  Info "publicUrl   : $($st.publicUrl)"
  if ($st.publicUrl -match 'trycloudflare\.com') { Warn '当前公网地址是临时隧道域名 —— 重启后会变化，需同步 trustedHosts' }
  if ($st.tunnel) { Info "tunnel      : $($st.tunnel.state) $($st.tunnel.url)"; if ($st.tunnel.state -ne 'running') { Bad "隧道状态异常: $($st.tunnel.state) $($st.tunnel.error)" } }
  if ($st.relay) { Info "relay       : $($st.relay.state) $($st.relay.url)"; if ($st.relay.state -eq 'running') { Ok '固定中继运行中' } }
  Info "devices     : $($st.deviceCount) (online $($st.onlineCount))"
  Info "lanAvailable: $($st.lanAvailable)  lanAddresses: $($st.lanAddresses -join ', ')"
  if ($st.phase -eq 'lan-required') { Bad 'phase=lan-required —— 没有手机可达地址，打不开局域网或隧道' }
  if ($st.relay -and $st.publicUrl) {
    $publicHost = ([uri]$st.publicUrl).Host
    if ($cm.Success -and $cm.Value -notmatch [regex]::Escape($publicHost)) {
      Warn "connection.trustedHosts 里没有当前公网域名 $publicHost"
    }
  }
} catch {
  Bad "无法读取 /api/pair/status: $($_.Exception.Message)"
}

# ---------- 4. 局域网转发 ----------
Section '4. 局域网转发'
try {
  $lb = (Invoke-WebRequest -Uri "$base/api/pair/lan-bind" -TimeoutSec 5 -UseBasicParsing -SkipHttpErrorCheck).Content | ConvertFrom-Json
  Info "bindHost : $($lb.bindHost)  localBindHost : $($lb.localBindHost)  port : $($lb.port)"
  if ($lb.forward) {
    if ($lb.forward.listening) { Ok "转发器监听 $($lb.forward.host):$($lb.forward.port)" }
    else { Warn "转发器未监听: $($lb.forward.reason) $($lb.forward.error)" }
  }
  if ($lb.firewall -and -not $lb.firewall.ok) {
    Warn '插件未能写入防火墙规则（通常缺管理员权限）。若系统防火墙已关闭对应配置档则无影响；否则需管理员放行端口。'
  }
} catch { Warn "无法读取 /api/pair/lan-bind: $($_.Exception.Message)" }

# ---------- 5. 配对文件 ----------
Section '5. 配对设备文件'
$devFile = Join-Path $dshHome 'remote-web-ui-devices.json'
if (Test-Path $devFile) {
  $j = Get-Content $devFile -Raw | ConvertFrom-Json
  $items = @($j.PSObject.Properties)
  Info "设备数：$($items.Count)"
  foreach ($p in $items) {
    $ua = [string]$p.Value.userAgent
    $name = if ($ua -match 'curl/|DiagnosticTest') { '（测试设备，建议撤销）' } else { '' }
    Info "  $($p.Name.Substring(0,[Math]::Min(8,$p.Name.Length)))... $($ua.Substring(0,[Math]::Min(50,$ua.Length))) $name"
  }
  if ($items.Count -ge 4) { Warn '设备数已达默认上限 4，新配对会挤掉最旧设备' }
} else { Info '还没有配对设备文件' }

# ---------- 6. 启动项检查 ----------
Section '6. 开机自启'
$startup = [Environment]::GetFolderPath('Startup')
Get-ChildItem $startup -Filter '*.vbs' -ErrorAction SilentlyContinue | ForEach-Object {
  $content = Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue
  $bin = [regex]::Match($content, '([A-Za-z]:\\[^"\r\n]*bin\.js)').Groups[1].Value
  if ($bin) {
    if (Test-Path $bin) { Ok "$($_.Name) 指向存在的 $bin" }
    else { Warn "$($_.Name) 指向不存在的 $bin —— 开机不会自动启动 DSH" }
  } else { Info "$($_.Name) （未识别到 bin.js 路径）" }
}

Section '完成'
Write-Host '本脚本只读，不修改任何文件。修复项见 SKILL.md 第二~四节。'
