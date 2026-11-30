. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

Write-Host "=== Claude Safe Workbench 隔离环境体检 (严格版) ===" -ForegroundColor Cyan

try {
    $cfg = Get-WorkbenchConfig
} catch {
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$hasFail = $false

# 1. sing-box process + watchdog status + bind_interface check
$sbProc = @(Get-CimInstance Win32_Process -Filter "Name = 'sing-box.exe'" -ErrorAction SilentlyContinue | Where-Object {
    $_.ExecutablePath -and [string]::Equals($_.ExecutablePath, $cfg.SingBoxExePath, [System.StringComparison]::OrdinalIgnoreCase)
})
if ($sbProc.Count -gt 0) {
    $pids = ($sbProc | Select-Object -ExpandProperty ProcessId) -join ", "
    Write-Host "[OK] 本地通道进程 sing-box 正在运行 (PID: $pids)" -ForegroundColor Green
} else {
    Write-Host "[INFO] sing-box 未运行，尝试自动拉起..." -ForegroundColor Yellow
}

$watchdog = @(Get-CimInstance Win32_Process -Filter "Name = 'wscript.exe'" -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -match 'start-tunnel-silent\.vbs'
})
if ($watchdog.Count -gt 0) {
    $wdPids = ($watchdog | Select-Object -ExpandProperty ProcessId) -join ", "
    Write-Host "[OK] 崩溃自动拉起守护进程运行中 (Watchdog PID: $wdPids)" -ForegroundColor Green
} else {
    Write-Host "[WARN] 崩溃守护进程未运行（可运行 register-tunnel-task.ps1 或重启计划任务 '$($cfg.ScheduledTaskName)'）" -ForegroundColor Yellow
}

if (Test-Path $cfg.SingBoxConfigPath) {
    $sbCfgObj = Get-Content $cfg.SingBoxConfigPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue | ConvertFrom-Json
    $bindIf = $sbCfgObj.outbounds[0].bind_interface
    $hasDirect = @($sbCfgObj.outbounds | Where-Object { $_.type -eq "direct" }).Count -gt 0
    if ($hasDirect) {
        Write-Host "[FAIL] 客户端配置中发现 direct 出站！必须删除所有 direct 出站以防故障回落！" -ForegroundColor Red
        $hasFail = $true
    } elseif ($bindIf -and $bindIf -ne "YOUR_PHYSICAL_NIC_NAME_OR_REMOVE") {
        Write-Host "[OK] 外层隧道单出站且已绑定物理网卡: bind_interface = '$bindIf'" -ForegroundColor Green
    } else {
        Write-Host "[INFO] 外层隧道使用 auto_detect_interface（台式机建议在出站加上 bind_interface 指定物理网卡）" -ForegroundColor Yellow
    }
} else {
    Write-Host "[FAIL] 未找到 sing-box 客户端配置: $($cfg.SingBoxConfigPath)" -ForegroundColor Red
    $hasFail = $true
}

# 2. Tunnel exit IP check
$info = Test-IsolatedTunnel -Cfg $cfg
if ($info) {
    Write-Host "[OK] 代理端口 $($cfg.LocalProxyHost):$($cfg.LocalProxyPort) 正常 -> $($info.ip) ($($info.city), $($info.country) | $($info.org))" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 隔离通道校验失败，请检查本地网络或远程 VPS sing-box 服务" -ForegroundColor Red
    $hasFail = $true
}

# 3. Timezone check
$tz = Get-TimeZone
if ($tz.Id -eq "China Standard Time") {
    Write-Host "[WARN] 当前系统时区仍为 China Standard Time，建议关闭自动设置时区并调整为与目标环境不冲突的基线" -ForegroundColor Yellow
} else {
    Write-Host "[OK] 当前系统时区: $($tz.Id) ($($tz.DisplayName))" -ForegroundColor Green
}

# 4. Claude CLI & VS Code isolation flags check
$claudeBin = Get-Command claude.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($claudeBin) {
    Write-Host "[OK] Claude Code CLI 已安装: $($claudeBin.Source)" -ForegroundColor Green
} else {
    Write-Host "[WARN] 未检测到 claude.cmd（若仅使用网页端可忽略）" -ForegroundColor Yellow
}

$vscLauncher = Get-Content (Join-Path $PSScriptRoot "start-vscode-claude.ps1") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
if ($vscLauncher -and ($vscLauncher -match '--user-data-dir') -and ($vscLauncher -match '--extensions-dir')) {
    Write-Host "[OK] 隔离版 VS Code 启动器已同时隔离数据目录与扩展目录 (--user-data-dir + --extensions-dir)" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 隔离版 VS Code 启动器缺少 --user-data-dir 或 --extensions-dir！" -ForegroundColor Red
    $hasFail = $true
}

# 5. Vault settings & proxy fallback check
$vaultSettings = Join-Path $cfg.ClaudeVaultDir "settings.json"
if (Test-Path $vaultSettings) {
    $vaultRaw = Get-Content $vaultSettings -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($vaultRaw -match "hooks") {
        Write-Host "[FAIL] 警告：专属隔离金库 $vaultSettings 发现未知 hooks 注入，请立即排查！" -ForegroundColor Red
        $hasFail = $true
    } elseif ($vaultRaw -match [regex]::Escape("$($cfg.LocalProxyHost):$($cfg.LocalProxyPort)")) {
        Write-Host "[OK] Claude 专属隔离金库正常、纯净且已内置代理兜底: $($cfg.ClaudeVaultDir)" -ForegroundColor Green
    } else {
        Write-Host "[WARN] 专属隔离金库纯净，但未内置 HTTP_PROXY/HTTPS_PROXY 兜底字段" -ForegroundColor Yellow
    }
} else {
    Write-Host "[WARN] 专属隔离金库 $vaultSettings 尚未初始化（首次经启动器启动 CLI 后自动生成）" -ForegroundColor Yellow
}

# 6. Decoy directory cleanliness check
$decoyCred = Join-Path $env:USERPROFILE ".claude\.credentials.json"
$rootState = Join-Path $env:USERPROFILE ".claude.json"
if ((Test-Path $decoyCred) -or (Test-Path $rootState)) {
    Write-Host "[FAIL] 风险警告：默认目录发现 Claude 凭证或状态残留 ($decoyCred 或 $rootState)，第三方软件可能读取！" -ForegroundColor Red
    $hasFail = $true
} else {
    Write-Host "[OK] 默认目录 $env:USERPROFILE\.claude 零凭证残留（隔离有效）" -ForegroundColor Green
}

# 7. Strict Windows Firewall ActiveStore coverage audit
$includeSun = $true
$manifestPath = Join-Path $cfg.TunnelDir "backups\firewall-rules-manifest.json"
if (Test-Path $manifestPath) {
    try {
        $mf = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $mf.IncludeSunBrowser) { $includeSun = [bool]$mf.IncludeSunBrowser }
    } catch {}
}

$fwAudit = Test-FirewallProtection -Cfg $cfg -IncludeSunBrowser:$includeSun -PolicyStore "ActiveStore"
if ($fwAudit.Passed) {
    Write-Host "[OK] Windows 防火墙物理熔断严格核验通过：ActiveStore 已完整覆盖全部 $($fwAudit.TargetCount) 个真实路径（双栈共 $($fwAudit.ActiveRuleCount) 条规则）" -ForegroundColor Green
} else {
    Write-Host "[FAIL] Windows 防火墙物理熔断存在覆盖缺口（请以管理员身份运行 启用-防火墙物理熔断.bat 修复）：" -ForegroundColor Red
    foreach ($iss in $fwAudit.Issues) {
        Write-Host "       - $iss" -ForegroundColor Red
    }
    $hasFail = $true
}

if ($hasFail) {
    exit 1
}
