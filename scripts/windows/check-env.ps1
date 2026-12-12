param(
    [ValidateSet('Manifest','All','CliOnly')][string]$Scope = 'Manifest',
    [string]$VaultDir,
    [string]$ProxyUrl,
    [string]$ExpectedIp
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tunnel-lib.ps1')
Write-Host '=== Claude Safe Workbench environment checks ===' -ForegroundColor Cyan
$failed = $false
try {
    $cfg = Resolve-IsolatedProfile -Cfg (Get-WorkbenchConfig) -VaultDir $VaultDir -ProxyUrl $ProxyUrl -ExpectedIp $ExpectedIp
    $includeBrowser = $Scope -ne 'CliOnly'
    if ($Scope -eq 'Manifest') {
        $manifestPath = Join-Path $cfg.TunnelDir 'backups\firewall-rules-manifest.json'
        if (Test-Path -LiteralPath $manifestPath) {
            $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($manifest.IncludeSunBrowser -isnot [bool] -or $manifest.RuleGroup -ne $cfg.FirewallRuleGroup) { throw 'Invalid firewall manifest or mismatched rule group.' }
            $includeBrowser = $manifest.IncludeSunBrowser
        }
    }
    $firewall = Test-IsolatedFirewallProtection -Cfg $cfg -IncludeSunBrowser:$includeBrowser
    if (-not $firewall.Passed) { throw ($firewall.Issues -join '; ') }
    Write-Host "[Config-Only] ActiveStore covers $($firewall.TargetCount) current executable paths; all profiles, ports and interfaces checked." -ForegroundColor Green
} catch {
    Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
try {
    $null = Ensure-ClaudeVaultInitialized -Cfg $cfg
    Write-Host '[Config-Only] Vault mode, policy, proxy fields and approved command hook match the templates.' -ForegroundColor Green
} catch { $failed=$true; Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red }
try {
    $info = Test-IsolatedTunnel -Cfg $cfg
    if (-not $info) { throw 'Proxy exit verification failed.' }
    Write-Host '[Verified] This proxy probe used the expected exit; listener PID and physical outer connection matched.' -ForegroundColor Green
} catch { $failed=$true; Write-Host "[FAIL] $($_.Exception.Message)" -ForegroundColor Red }
$decoyCredential = Join-Path $env:USERPROFILE '.claude\.credentials.json'
$defaultState = Join-Path $env:USERPROFILE '.claude.json'
if ((Test-Path -LiteralPath $decoyCredential) -or (Test-Path -LiteralPath $defaultState)) {
    $failed=$true
    Write-Host '[FAIL] Default Claude credential/state files exist. Review and migrate them explicitly.' -ForegroundColor Red
}
Write-Host '[Untested] Live blocking still requires a controlled endpoint and correlated WFP 5157 evidence; a timeout alone is insufficient.' -ForegroundColor Yellow
if ($failed) { exit 1 }
exit 0
