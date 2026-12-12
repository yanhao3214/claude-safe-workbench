# Windows policy templates target Claude Code 2.1.295+ (onFailure: block).
# https://code.claude.com/docs/en/hooks#block-the-action-when-a-hook-fails
$script:PolicyRepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

function Get-IsolatedClaudePolicy {
    param(
        [ValidateSet('notes', 'code')][string]$Mode,
        [Parameter(Mandatory = $true)][string]$VaultDir,
        [Parameter(Mandatory = $true)][string]$ProxyUrl,
        [Parameter(Mandatory = $true)][string]$Timezone
    )
    $uri = $null
    if ($ProxyUrl -notmatch '^http://127\.0\.0\.1:\d{1,5}/?$' -or -not [Uri]::TryCreate($ProxyUrl, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1' -or $uri.Port -lt 1 -or
        $uri.UserInfo -or $uri.AbsolutePath -ne '/' -or $uri.Query -or $uri.Fragment) {
        throw 'ProxyUrl must be an HTTP proxy on 127.0.0.1 with an explicit valid port.'
    }
    if ([string]::IsNullOrWhiteSpace($Timezone)) { throw 'Timezone must not be empty.' }
    $settings = Get-Content -LiteralPath (Join-Path $script:PolicyRepoRoot "config\claude-vault.$Mode.settings.example.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')) { $settings.env.$key = $ProxyUrl.TrimEnd('/') }
    $settings.env.TZ = $Timezone
    $quote = [System.Management.Automation.Language.CodeGeneration]
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $hookPath = Join-Path $VaultDir 'hooks\guard-command.ps1'
    $settings.hooks.PreToolUse[0].hooks[0].command = "& '" + $quote::EscapeSingleQuotedStringContent($psExe) + "' -NoProfile -NonInteractive -ExecutionPolicy Bypass -File '" + $quote::EscapeSingleQuotedStringContent($hookPath) + "' -Mode '$Mode' -VaultDir '" + $quote::EscapeSingleQuotedStringContent($VaultDir) + "'"
    foreach ($path in @($VaultDir, $script:PolicyRepoRoot)) {
        $normalized = [IO.Path]::GetFullPath($path).Replace('\', '/')
        if ($normalized -match '^([A-Za-z]):/') { $normalized = '/' + $matches[1].ToLowerInvariant() + $normalized.Substring(2) }
        foreach ($tool in @('Read', 'Edit')) { $settings.permissions.deny += "$tool(/$($normalized.TrimEnd('/'))/**)" }
    }
    return $settings
}

function Assert-IsolatedClaudePolicy {
    param([Parameter(Mandatory = $true)]$Cfg)
    $state = Get-Content -LiteralPath (Join-Path $Cfg.ClaudeVaultDir 'guard-mode.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($state.Mode -notin @('notes', 'code')) { throw 'Missing or invalid guard mode. Run switch-claude-mode.ps1.' }
    $settings = Get-Content -LiteralPath (Join-Path $Cfg.ClaudeVaultDir 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $expected = Get-IsolatedClaudePolicy -Mode $state.Mode -VaultDir $Cfg.ClaudeVaultDir -ProxyUrl $Cfg.TunnelProxyUrl -Timezone $Cfg.TargetTimezone
    # The switcher owns this small policy file; user additions require deliberate review.
    if (($settings | ConvertTo-Json -Depth 30 -Compress) -cne ($expected | ConvertTo-Json -Depth 30 -Compress)) {
        throw 'Vault settings differ from the selected policy or configured proxy/timezone. Run switch-claude-mode.ps1 after review.'
    }
    $source = Join-Path $script:PolicyRepoRoot 'scripts\windows\hooks\guard-command.ps1'
    $installed = Join-Path $Cfg.ClaudeVaultDir 'hooks\guard-command.ps1'
    if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne (Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash) {
        throw 'The installed command hook differs from the reviewed repository copy.'
    }
    return $settings
}
