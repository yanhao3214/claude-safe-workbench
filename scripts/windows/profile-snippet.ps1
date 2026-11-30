# 将以下片段追加到你的 PowerShell Profile 中：
#   PowerShell 7: $HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1
#   Windows PowerShell 5.1: $HOME\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1
# 请将下方的 REPO_ROOT_PATH 替换为你本地克隆 claude-safe-workbench 的实际目录。

# >>> Claude Safe Workbench Guard >>>
function claude {
    $claudeArgs = $args
    $tunnelLib = "REPO_ROOT_PATH\scripts\windows\tunnel-lib.ps1"
    if (-not (Test-Path $tunnelLib)) {
        Write-Host "[ClaudeGuard] 未找到 $tunnelLib，已拦截执行以防裸连！" -ForegroundColor Red
        return
    }
    . $tunnelLib
    try {
        $cfg = Get-WorkbenchConfig
    } catch {
        Write-Host "[ClaudeGuard] $($_.Exception.Message)" -ForegroundColor Red
        return
    }
    $info = Test-IsolatedTunnel -Cfg $cfg
    if (-not $info) {
        return
    }
    $claudeBin = Get-Command claude.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
    if (-not $claudeBin) {
        Write-Host "[ClaudeGuard] 未找到 claude.cmd" -ForegroundColor Red
        return
    }
    Write-Host "[ClaudeGuard] 已锁死隔离通道 ($($info.ip))" -ForegroundColor DarkGreen
    Invoke-WithIsolatedClaudeEnv -Cfg $cfg -Action {
        & $claudeBin @claudeArgs
    }
}
# <<< Claude Safe Workbench Guard <<<
