param(
    [string]$CallerUserProfile = ""
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($CallerUserProfile)) {
    $CallerUserProfile = $env:USERPROFILE
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ClaudeGuard] 正在请求 Windows 管理员权限以撤销防火墙熔断规则..." -ForegroundColor Yellow
    Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-CallerUserProfile", "`"$CallerUserProfile`"") -Verb RunAs -Wait
    exit $LASTEXITCODE
}

$ruleGroup = "ClaudeSafeWorkbenchKillSwitch"
try {
    . (Join-Path $PSScriptRoot "tunnel-lib.ps1")
    if (Test-Path (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) "config\env.local.json")) {
        $cfg = Get-WorkbenchConfig -CallerUserProfile $CallerUserProfile
        $ruleGroup = $cfg.FirewallRuleGroup
    }
} catch {}

Write-Host "=== 撤销 Claude Safe Workbench 防火墙物理熔断规则 ===" -ForegroundColor Cyan
$rules = @(Get-NetFirewallRule -Group $ruleGroup -ErrorAction SilentlyContinue)
if ($rules.Count -eq 0) {
    $rules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "ClaudeGuard-Block-*" })
}

if ($rules.Count -eq 0) {
    Write-Host "[INFO] 当前系统中没有组 '$ruleGroup' 或 'ClaudeGuard-Block-*' 防火墙规则，无需回退。" -ForegroundColor Yellow
    exit 0
}

Write-Host "即将仅删除以下 $($rules.Count) 条 ClaudeGuard 规则（不影响系统其他防火墙配置）：" -ForegroundColor White
$rules | ForEach-Object { Write-Host "  - $($_.DisplayName)" -ForegroundColor Gray }
$rules | Remove-NetFirewallRule

$leftoverP = @(Get-NetFirewallRule -Group $ruleGroup -PolicyStore PersistentStore -ErrorAction SilentlyContinue)
$leftoverA = @(Get-NetFirewallRule -Group $ruleGroup -PolicyStore ActiveStore -ErrorAction SilentlyContinue)
if ($leftoverP.Count -eq 0 -and $leftoverA.Count -eq 0) {
    Write-Host "[OK] 已彻底清除全部 ClaudeGuard 防火墙规则，已回退到原始状态。" -ForegroundColor Green
} else {
    Write-Host "[WARN] 仍有残留规则，请手动检查 Windows 防火墙高级设置。" -ForegroundColor Red
    exit 1
}
