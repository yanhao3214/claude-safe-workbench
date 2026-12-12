param(
    [string]$CallerUserProfile = "",
    [string]$RuleGroup = ""
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

$ruleGroup = if ($PSBoundParameters.ContainsKey("RuleGroup")) {
    Resolve-WorkbenchFirewallGroup -RuleGroup $RuleGroup
} else {
    Resolve-WorkbenchFirewallGroup
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ClaudeGuard] 正在请求 Windows 管理员权限以撤销防火墙熔断规则..." -ForegroundColor Yellow
    $elevatedExitCode = Start-ElevatedWorkbenchScript -ScriptPath $PSCommandPath -Parameters @{ RuleGroup = $ruleGroup }
    exit $elevatedExitCode
}

Write-Host "=== 撤销 Claude Safe Workbench 防火墙物理熔断规则 ===" -ForegroundColor Cyan
$rules = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore PersistentStore)
if ($rules.Count -eq 0) {
    Write-Host "[INFO] 规则组 '$ruleGroup' 中没有本地持久化规则，无需回退。" -ForegroundColor Yellow
    exit 0
}

Write-Host "即将移除规则组 '$ruleGroup' 中的 $($rules.Count) 条规则：" -ForegroundColor White
$rules | ForEach-Object { Write-Host "  - $($_.DisplayName)" -ForegroundColor Gray }
$rules | Remove-NetFirewallRule

$leftoverP = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore PersistentStore)
$leftoverA = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore ActiveStore)
if ($leftoverP.Count -eq 0 -and $leftoverA.Count -eq 0) {
    Write-Host "[OK] 已移除规则组 '$ruleGroup' 的全部规则。" -ForegroundColor Green
    exit 0
} else {
    Write-Host "[WARN] 仍有残留规则，请手动检查 Windows 防火墙高级设置。" -ForegroundColor Red
    exit 1
}
