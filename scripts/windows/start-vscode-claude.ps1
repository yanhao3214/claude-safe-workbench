param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CodeArgs
)

. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

try {
    $cfg = Get-WorkbenchConfig
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Read-Host "按回车键退出"
    exit 1
}

$info = Test-IsolatedTunnel -Cfg $cfg
if (-not $info) {
    Read-Host "按回车键退出"
    exit 1
}

$codeCmd = $cfg.VSCodeExePath
if ([string]::IsNullOrWhiteSpace($codeCmd) -or -not (Test-Path $codeCmd)) {
    $found = Get-Command code.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
    if ($found) { $codeCmd = $found }
}
if ([string]::IsNullOrWhiteSpace($codeCmd) -or -not (Test-Path $codeCmd)) {
    Write-Host "[ERROR] 未找到 VS Code (code.cmd)，请在 config\env.local.json 中配置正确的 vscodeExePath" -ForegroundColor Red
    Read-Host "按回车键退出"
    exit 1
}

New-Item -ItemType Directory -Force -Path $cfg.VSCodeDataDir | Out-Null
New-Item -ItemType Directory -Force -Path $cfg.VSCodeExtDir | Out-Null

# Initialize isolated VS Code User\settings.json from template if missing
$userSettingsDir = Join-Path $cfg.VSCodeDataDir "User"
$userSettingsFile = Join-Path $userSettingsDir "settings.json"
if (-not (Test-Path $userSettingsFile)) {
    New-Item -ItemType Directory -Force -Path $userSettingsDir | Out-Null
    $vscCfg = [ordered]@{
        "http.proxy"                    = $cfg.TunnelProxyUrl
        "http.proxyStrictSSL"           = $true
        "telemetry.telemetryLevel"      = "off"
        "claudeCode.environmentVariables" = @(
            @{ name = "CLAUDE_CONFIG_DIR"; value = $cfg.ClaudeVaultDir },
            @{ name = "HTTP_PROXY"; value = $cfg.TunnelProxyUrl },
            @{ name = "HTTPS_PROXY"; value = $cfg.TunnelProxyUrl },
            @{ name = "ALL_PROXY"; value = $cfg.TunnelProxyUrl },
            @{ name = "NO_PROXY"; value = "localhost,127.0.0.1,::1" },
            @{ name = "TZ"; value = $cfg.TargetTimezone },
            @{ name = "DISABLE_TELEMETRY"; value = "1" },
            @{ name = "DISABLE_ERROR_REPORTING"; value = "1" },
            @{ name = "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"; value = "1" },
            @{ name = "DO_NOT_TRACK"; value = "1" }
        )
    }
    [System.IO.File]::WriteAllText($userSettingsFile, ($vscCfg | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
}

Write-Host "[ClaudeGuard] 校验通过 ($($info.ip))，正在启动独立隔离的 VS Code 实例（独立数据与扩展目录）..." -ForegroundColor Green
Invoke-WithIsolatedClaudeEnv -Cfg $cfg -Action {
    & $codeCmd --user-data-dir $cfg.VSCodeDataDir --extensions-dir $cfg.VSCodeExtDir --proxy-server="$($cfg.TunnelProxyUrl)" @CodeArgs
}
