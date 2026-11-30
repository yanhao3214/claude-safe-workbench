param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ClaudeArgs
)

. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

try {
    $cfg = Get-WorkbenchConfig
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if (-not $ClaudeArgs) { Read-Host "按回车键退出" }
    exit 1
}

$info = Test-IsolatedTunnel -Cfg $cfg
if (-not $info) {
    if (-not $ClaudeArgs) { Read-Host "按回车键退出" }
    exit 1
}

$claudeCmd = (Get-Command claude.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
if (-not $claudeCmd) {
    Write-Host "[ERROR] 未找到 claude.cmd，请确认已全局安装 @anthropic-ai/claude-code" -ForegroundColor Red
    if (-not $ClaudeArgs) { Read-Host "按回车键退出" }
    exit 1
}

Write-Host "[ClaudeGuard] 已锁死专属出口: $($info.ip) ($($info.city), $($info.country)) | TZ=$($cfg.TargetTimezone)" -ForegroundColor Green

if ($ClaudeArgs -and $ClaudeArgs.Count -gt 0) {
    Invoke-WithIsolatedClaudeEnv -Cfg $cfg -Action {
        & $claudeCmd @ClaudeArgs
    }
} else {
    Set-IsolatedClaudeEnv -Cfg $cfg
    Write-Host "现在可以直接输入 claude 启动 Claude Code（当前窗口流量已隔离至 $($cfg.TunnelProxyUrl)）。" -ForegroundColor Cyan
    $shellExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { "pwsh" } else { "powershell" }
    & $shellExe -NoExit -Command "Write-Host '[ClaudeGuard] 本终端已锁定隔离通道 $($cfg.TunnelProxyUrl)' -ForegroundColor Green"
}
