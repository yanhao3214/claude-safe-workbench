function Assert-IsolatedClaudeWorkspace {
    param([Parameter(Mandatory = $true)]$Cfg)
    $location = Get-Location
    if ($location.Provider.Name -ne 'FileSystem') { throw 'Use a local filesystem working directory.' }
    $cwd = [IO.Path]::GetFullPath($location.Path).TrimEnd('\')
    if ($cwd.StartsWith('\\') -or $cwd -match '^[A-Za-z]:$' -or $cwd -eq $env:USERPROFILE.TrimEnd('\')) {
        throw 'Choose a dedicated local workspace, not your home, a drive root or a UNC share.'
    }
    $blocked = @($Cfg.TunnelDir,$Cfg.ClaudeVaultDir,$env:APPDATA,$env:LOCALAPPDATA,$env:SystemRoot,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData)
    foreach ($name in @('.ssh','.aws','.azure','.kube','.gnupg','.claude')) { $blocked += Join-Path $env:USERPROFILE $name }
    foreach ($path in $blocked) {
        if ($path -and ($cwd -eq $path.TrimEnd('\') -or $cwd.StartsWith($path.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase))) {
            throw 'Working directory is inside a protected settings, credential or system directory.'
        }
    }
    $cursor = Get-Item -LiteralPath $cwd -Force -ErrorAction Stop
    while ($cursor) {
        if (($cursor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse-point working directories are not admitted.' }
        $mcp = Join-Path $cursor.FullName '.mcp.json'
        if (Test-Path -LiteralPath $mcp) { throw 'Project MCP configuration requires an isolated VM or explicit review outside this launcher.' }
        $claudeDir = Join-Path $cursor.FullName '.claude'
        if (Test-Path -LiteralPath $claudeDir) {
            if (((Get-Item -LiteralPath $claudeDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Project .claude cannot be a reparse point.' }
            foreach ($extension in @('skills','commands','agents','plugins')) {
                if (Test-Path -LiteralPath (Join-Path $claudeDir $extension)) { throw "Unreviewed project extension directory: $extension" }
            }
            $files = @(Get-ChildItem -LiteralPath $claudeDir -Filter 'settings*.json' -File -Force -ErrorAction Stop)
            $extra = Join-Path $claudeDir 'settings'
            if (Test-Path -LiteralPath $extra) { throw 'Additional project settings directories are not admitted.' }
            foreach ($file in $files) {
                if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Project settings cannot be a reparse point.' }
                $object = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                if ($null -eq $object -or $object -isnot [pscustomobject]) { throw 'Invalid project settings object.' }
                # Project settings are excluded at invocation as well; reject dangerous overrides before startup.
                foreach ($property in $object.PSObject.Properties) {
                    if ($property.Name -match '^(env|hooks|permissions|disableAllHooks|mcpServers|allowedMcpServers|enabledMcpjsonServers|enableAllProjectMcpServers|apiKeyHelper|awsAuthRefresh|awsCredentialExport|enabledPlugins|extraKnownMarketplaces|lspServers|statusLine|sandbox)$') {
                        throw "Project settings override protected policy: $($property.Name)"
                    }
                }
            }
        }
        $cursor = $cursor.Parent
    }
    foreach ($extension in @('skills','commands','agents','plugins')) {
        if (Test-Path -LiteralPath (Join-Path $Cfg.ClaudeVaultDir $extension)) { throw "Unreviewed vault extension directory: $extension" }
    }
    # Skills and commands can be discovered lazily; --setting-sources user does not disable them.
    $pending = New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($cwd)
    while ($pending.Count -gt 0) {
        foreach ($directory in @(Get-ChildItem -LiteralPath $pending.Dequeue() -Directory -Force -ErrorAction Stop)) {
            $linked = ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
            if ($directory.Name -eq '.claude') {
                if ($linked) { throw 'Nested project .claude cannot be a reparse point.' }
                foreach ($extension in @('skills','commands','agents','plugins')) {
                    if (Test-Path -LiteralPath (Join-Path $directory.FullName $extension)) { throw "Unreviewed nested project extension directory: $extension" }
                }
            }
            if ($directory.Name -ne '.git' -and -not $linked) { $pending.Enqueue($directory.FullName) }
        }
    }
    return $cwd
}

function ConvertTo-IsolatedClaudeInvocation {
    param([object[]]$Arguments = @())
    $parsed = [ordered]@{ VaultDir=''; ProxyUrl=''; ExpectedIp=''; ValidateOnly=$false; PromptWorkspace=$false; ClaudeArgs=@() }
    $seen = @{}
    $index = 0
    # Wrapper options must precede native CLI arguments. Never abbreviate names or
    # consume a native option's value, including a prompt that resembles a wrapper option.
    while ($index -lt $Arguments.Count) {
        $token = [string]$Arguments[$index]
        if ($token -notin @('-VaultDir','-ProxyUrl','-ExpectedIp','-ValidateOnly','-PromptWorkspace')) { break }
        $key = $token.Substring(1)
        if ($seen.ContainsKey($key)) { throw "Duplicate wrapper option: $token" }
        $seen[$key] = $true
        if ($key -in @('ValidateOnly','PromptWorkspace')) {
            $parsed[$key] = $true
        } else {
            $index++
            if ($index -ge $Arguments.Count -or [string]::IsNullOrWhiteSpace([string]$Arguments[$index]) -or ([string]$Arguments[$index]).StartsWith('-')) {
                throw "Wrapper option $token requires a value. Put wrapper options before native CLI arguments."
            }
            $parsed[$key] = [string]$Arguments[$index]
        }
        $index++
    }
    if ($index -lt $Arguments.Count) { $parsed.ClaudeArgs = [string[]]$Arguments[$index..($Arguments.Count - 1)] }
    return [pscustomobject]$parsed
}

function Assert-IsolatedClaudeArguments {
    param([string[]]$ClaudeArgs)
    foreach ($arg in $ClaudeArgs) {
        if ($arg -match '^(--(dangerously-skip-permissions|allow-dangerously-skip-permissions|permission-mode|settings|setting-sources|add-dir|mcp-config|plugin-dir|allowedTools|disallowedTools|allowed-tools|disallowed-tools|tools|bare|chrome|ide|agent|agents|worktree|tmux|cloud|disable-slash-commands))(=|$)' -or
            $arg -match '^-w' -or $arg -match '^(daemon|remote-control|mcp|plugin|update|install)$') {
            throw "CLI option or subcommand not admitted by this launcher: $arg"
        }
    }
}

function Assert-IsolatedVSCodeSettings {
    param([Parameter(Mandatory = $true)]$Cfg, [Parameter(Mandatory = $true)]$Settings, [Parameter(Mandatory = $true)]$ExpectedEnv)
    foreach ($key in @('update.enableWindowsBackgroundUpdates','extensions.autoUpdate','extensions.autoCheckUpdates','git.autofetch')) {
        if ($Settings.$key -isnot [bool] -or $Settings.$key) { throw "VS Code setting $key must be false." }
    }
    if ($Settings.'update.mode' -ne 'none' -or $Settings.'http.proxySupport' -ne 'override' -or $Settings.'http.proxy' -ne $Cfg.TunnelProxyUrl -or $Settings.'http.proxyStrictSSL' -isnot [bool] -or -not $Settings.'http.proxyStrictSSL') {
        throw 'VS Code update, proxy or TLS settings differ from the isolated template.'
    }
    foreach ($property in $Settings.PSObject.Properties) {
        if ($property.Name -like 'claudeCode.*' -and $property.Name -ne 'claudeCode.environmentVariables') { throw "Unreviewed Claude extension setting: $($property.Name)" }
    }
    $expected = @{'CLAUDE_CONFIG_DIR'=$Cfg.ClaudeVaultDir}
    foreach ($property in $ExpectedEnv.PSObject.Properties) { $expected[$property.Name]=$property.Value }
    $entries = @($Settings.'claudeCode.environmentVariables')
    if ($entries.Count -ne $expected.Count) { throw 'VS Code extension environment has missing, duplicate or unknown entries.' }
    foreach ($key in $expected.Keys) {
        $matching = @($entries | Where-Object { $_.name -ceq $key })
        if ($matching.Count -ne 1 -or $matching[0].value -cne $expected[$key]) { throw "VS Code extension environment differs from the selected vault: $key" }
    }
}

function Assert-IsolatedClaudeVersion {
    param([Parameter(Mandatory = $true)][string]$Path)
    $rawVersion = (Get-Item -LiteralPath $Path -ErrorAction Stop).VersionInfo.ProductVersion
    if ($rawVersion -notmatch '^(2\.1\.\d+)(?:\.|$)' -or [version]$Matches[1] -lt [version]'2.1.295') {
        throw 'This policy requires an audited Claude Code v2.1.x build at or above 2.1.295. Review a different release before use.'
    }
}

function Assert-IsolatedClaudeReady {
    param([Parameter(Mandatory = $true)]$Cfg, [switch]$ForVSCode)
    if (Test-BlockedParentHost -Cfg $Cfg) { throw 'Claude cannot run inside the configured restricted parent host.' }
    $null = Assert-IsolatedClaudeWorkspace -Cfg $Cfg
    $exe = Get-IsolatedClaudeExecutable -Cfg $Cfg
    Assert-IsolatedClaudeVersion -Path $exe
    $targets = @(Get-ExpectedFirewallTargets -Cfg $Cfg -IncludeSunBrowser:$false -Strict)
    if ($ForVSCode) { foreach ($target in $targets) { Assert-IsolatedClaudeVersion -Path $target.Path } }
    if ($ForVSCode -and @($targets | Where-Object Category -like 'VSCodeClaude*').Count -eq 0) { throw 'Install the reviewed extension, refresh its firewall rules, then launch VS Code.' }
    $firewall = Test-IsolatedFirewallProtection -Cfg $Cfg -IncludeSunBrowser:$false -Targets $targets
    if (-not $firewall.Passed) { throw ($firewall.Issues -join '; ') }
    $null = Ensure-ClaudeVaultInitialized -Cfg $Cfg
    $info = Test-IsolatedTunnel -Cfg $Cfg
    if (-not $info) { throw 'Proxy exit could not be verified.' }
    return $exe
}

function Invoke-IsolatedClaudeCli {
    param(
        [string[]]$ClaudeArgs = @(),
        [string]$VaultDir,
        [string]$ProxyUrl,
        [string]$ExpectedIp,
        [switch]$ValidateOnly
    )
    try {
        $cfg = Resolve-IsolatedProfile -Cfg (Get-WorkbenchConfig) -VaultDir $VaultDir -ProxyUrl $ProxyUrl -ExpectedIp $ExpectedIp
        Assert-IsolatedClaudeArguments -ClaudeArgs $ClaudeArgs
        $exe = Assert-IsolatedClaudeReady -Cfg $cfg
        Write-Host '[ClaudeGuard] ActiveStore, vault policy, listener ownership and physical uplink verified. This is not an OS sandbox.' -ForegroundColor Green
        Write-Host '[ClaudeGuard] Complete OAuth in the designated isolated browser; do not open its link in the default browser.' -ForegroundColor Yellow
        if ($ValidateOnly) { $global:LASTEXITCODE = 0; return }
        Invoke-WithIsolatedClaudeEnv -Cfg $cfg -Action {
            & $exe --setting-sources user @ClaudeArgs
            $script:ClaudeNativeExitCode = $LASTEXITCODE
        }
        $global:LASTEXITCODE = $script:ClaudeNativeExitCode
    } catch {
        [Console]::Error.WriteLine("[ClaudeGuard] REFUSED: $($_.Exception.Message)")
        $global:LASTEXITCODE = 1
    }
}
