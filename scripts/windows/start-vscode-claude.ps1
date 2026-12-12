param(
    [switch]$PromptWorkspace,
    [string]$VaultDir,
    [string]$ProxyUrl,
    [string]$ExpectedIp,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CodeArgs
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tunnel-lib.ps1')

try {
    if ($PromptWorkspace) {
        $workspace = Read-Host 'Enter the full path of the dedicated project directory'
        if ([string]::IsNullOrWhiteSpace($workspace)) { throw 'No workspace selected.' }
        Set-Location -LiteralPath $workspace -ErrorAction Stop
    }
    $cfg = Resolve-IsolatedProfile -Cfg (Get-WorkbenchConfig) -VaultDir $VaultDir -ProxyUrl $ProxyUrl -ExpectedIp $ExpectedIp
    foreach ($arg in $CodeArgs) {
        if ($arg -notmatch '^--(new-window|wait|reuse-window)$') {
            throw 'Open a reviewed project as the current directory; only --new-window, --wait and --reuse-window are accepted.'
        }
    }
    $null = Assert-IsolatedClaudeReady -Cfg $cfg -ForVSCode
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red

    exit 1
}

$codeCmd = $cfg.VSCodeExePath
if ([string]::IsNullOrWhiteSpace($codeCmd) -or -not (Test-Path $codeCmd)) {
    $found = Get-Command code.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
    if ($found) { $codeCmd = $found }
}
if ([string]::IsNullOrWhiteSpace($codeCmd) -or -not (Test-Path $codeCmd)) {
    Write-Host "[ERROR] 未找到 VS Code (code.cmd)，请在 config\env.local.json 中配置正确的 vscodeExePath" -ForegroundColor Red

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
        'update.mode' = 'none'
        'update.enableWindowsBackgroundUpdates' = $false
        'extensions.autoUpdate' = $false
        'extensions.autoCheckUpdates' = $false
        'git.autofetch' = $false
        'http.proxySupport' = 'override'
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
            @{ name = "DISABLE_AUTOUPDATER"; value = "1" }
        )
    }
    [System.IO.File]::WriteAllText($userSettingsFile, ($vscCfg | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))
}

$vscSettings = Get-Content -LiteralPath $userSettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedEnv = (Ensure-ClaudeVaultInitialized -Cfg $cfg).env
Assert-IsolatedVSCodeSettings -Cfg $cfg -Settings $vscSettings -ExpectedEnv $expectedEnv
$projectEditorSettings = Join-Path (Get-Location).Path '.vscode\settings.json'
if (Test-Path -LiteralPath $projectEditorSettings) {
    $projectSettings = Get-Content -LiteralPath $projectEditorSettings -Raw -Encoding UTF8 | ConvertFrom-Json
    if (@($projectSettings.PSObject.Properties | Where-Object { $_.Name -match '^(claudeCode\.|http\.proxy|update\.|extensions\.auto)' }).Count -gt 0) { throw 'Project editor settings override the isolated extension or network configuration.' }
}
Write-Host '[ClaudeGuard] Firewall, policy and tunnel checks passed; starting the isolated editor.' -ForegroundColor Green
Invoke-WithIsolatedClaudeEnv -Cfg $cfg -Action {
    & $codeCmd --user-data-dir $cfg.VSCodeDataDir --extensions-dir $cfg.VSCodeExtDir --proxy-server="$($cfg.TunnelProxyUrl)" @CodeArgs .
    $script:CodeExitCode = $LASTEXITCODE
}
exit $script:CodeExitCode
