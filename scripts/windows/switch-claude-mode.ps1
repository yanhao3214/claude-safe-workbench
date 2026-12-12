param(
    [ValidateSet('notes', 'code')][string]$Mode = 'notes',
    [string]$VaultDir = '',
    [string]$ProxyUrl = '',
    [string]$Timezone = ''
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\tunnel-lib.ps1"
. "$PSScriptRoot\claude-policy.ps1"

if (-not $VaultDir) { $VaultDir = (Get-WorkbenchConfig).ClaudeVaultDir }
$VaultDir = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($VaultDir)).TrimEnd('\')
$defaultVault = Join-Path $env:USERPROFILE '.claude'
if ($VaultDir -eq $defaultVault -or $VaultDir -eq $env:USERPROFILE -or $VaultDir -match '^[A-Za-z]:$' -or $VaultDir.StartsWith('\\')) {
    throw 'Choose a dedicated local vault, not the default Claude directory, home, network path or drive root.'
}
$cursor = $VaultDir
while ($cursor) {
    if (Test-Path -LiteralPath $cursor) {
        if (((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Vault paths must not contain reparse points.' }
    }
    $cursor = Split-Path -Path $cursor -Parent
}
$settingsPath = Join-Path $VaultDir 'settings.json'
if (Test-Path -LiteralPath $settingsPath) {
    $previous = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($previous -isnot [pscustomobject] -or $previous.env -isnot [pscustomobject]) { throw 'Existing settings must contain an env object.' }
    if (-not $ProxyUrl) {
        $ProxyUrl = [string]$previous.env.HTTP_PROXY
        if ($previous.env.HTTPS_PROXY -cne $ProxyUrl -or $previous.env.ALL_PROXY -cne $ProxyUrl) { throw 'Existing proxy fields disagree. Supply a reviewed -ProxyUrl explicitly.' }
    }
    if (-not $Timezone) { $Timezone = [string]$previous.env.TZ }
}
if (-not $ProxyUrl -or -not $Timezone) {
    $cfg = Get-WorkbenchConfig
    if (-not $ProxyUrl) { $ProxyUrl = $cfg.TunnelProxyUrl }
    if (-not $Timezone) { $Timezone = $cfg.TargetTimezone }
}
$settings = Get-IsolatedClaudePolicy -Mode $Mode -VaultDir $VaultDir -ProxyUrl $ProxyUrl -Timezone $Timezone
$hookDirectory = Join-Path $VaultDir 'hooks'
# Validate every target before making changes, including existing file links.
foreach ($path in @($hookDirectory, $settingsPath, (Join-Path $VaultDir 'guard-mode.json'), (Join-Path $hookDirectory 'guard-command.ps1'), (Join-Path $VaultDir 'backups'))) {
    if ((Test-Path -LiteralPath $path) -and (((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { throw 'Policy targets must not be reparse points.' }
}
$null = New-Item -ItemType Directory -Path $hookDirectory -Force
$batch = [guid]::NewGuid().ToString('N')
$backupDir = Join-Path $VaultDir "backups\mode-$batch"
$null = New-Item -ItemType Directory -Path $backupDir
$saved = @{}
$temporary = @()
$files = [ordered]@{
    'hooks\guard-command.ps1' = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'hooks\guard-command.ps1'))
    'settings.json' = [Text.Encoding]::UTF8.GetBytes(($settings | ConvertTo-Json -Depth 30) + [Environment]::NewLine)
    'guard-mode.json' = [Text.Encoding]::UTF8.GetBytes((@{ Mode = $Mode; MinimumClaudeVersion = '2.1.295' } | ConvertTo-Json) + [Environment]::NewLine)
}
try {
    foreach ($relative in $files.Keys) {
        $target = Join-Path $VaultDir $relative
        $saved[$target] = if (Test-Path -LiteralPath $target) { [IO.File]::ReadAllBytes($target) } else { $null }
        if ($null -ne $saved[$target]) { [IO.File]::WriteAllBytes((Join-Path $backupDir ([IO.Path]::GetFileName($target))), $saved[$target]) }
        $temp = "$target.$batch.tmp"
        $temporary += $temp
        [IO.File]::WriteAllBytes($temp, $files[$relative])
    }
    foreach ($relative in $files.Keys) {
        $target = Join-Path $VaultDir $relative
        $temp = "$target.$batch.tmp"
        if (Test-Path -LiteralPath $target) {
            $replaced = "$target.$batch.previous"
            $temporary += $replaced
            [IO.File]::Replace($temp, $target, $replaced)
        }
        else { [IO.File]::Move($temp, $target) }
    }
    $null = Assert-IsolatedClaudePolicy -Cfg ([pscustomobject]@{ ClaudeVaultDir = $VaultDir; TunnelProxyUrl = $ProxyUrl.TrimEnd('/'); TargetTimezone = $Timezone })
} catch {
    foreach ($target in $saved.Keys) {
        if ($null -ne $saved[$target]) { [IO.File]::WriteAllBytes($target, $saved[$target]) }
        elseif (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }
    }
    throw
} finally {
    foreach ($temp in $temporary) { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}
Write-Host "[OK] Selected $Mode mode. Start a new guarded CLI session. Previous policy files were backed up inside the vault."
