$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\tunnel-lib.ps1')
$script:Checks = 0
function Assert-True { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw $Message }; $script:Checks++ }
function Assert-Throws { param([scriptblock]$Action,[string]$Message) $threw=$false; try { & $Action } catch { $threw=$true }; Assert-True $threw $Message }

# Pure NetSecurity mocks: no firewall, process, adapter or UAC mutation is performed.
$script:Cfg = [pscustomobject]@{FirewallRuleGroup='TestWorkbench'; ClaudeExePath=''; ClaudeVaultDir=(Join-Path $env:TEMP 'workbench-test-vault'); TunnelProxyUrl='http://127.0.0.1:10890'; LocalProxyHost='127.0.0.1'; LocalProxyPort=10890; ExpectedExitIp='203.0.113.10'; TargetTimezone='America/Los_Angeles'; TunnelDir=(Join-Path $env:TEMP 'workbench-test-tunnel'); SingBoxExePath=(Join-Path $env:TEMP 'sing-box.exe'); SingBoxConfigPath=''; BlockedParentProcessRegex=''; BlockedParentEnvPrefix=''}
$script:Targets = @([pscustomobject]@{Tag='ClaudeCLI';Category='ClaudeCLI';Path='C:\example\claude.exe'})
function Reset-FirewallFixture {
    $script:ProfileEnabled = $true
    $script:Rules = @()
    foreach ($generation in @('old','new')) {
        foreach ($family in @('v4','v6')) {
            $script:Rules += [pscustomobject]@{Name="$generation-$family";Group='TestWorkbench';Enabled='True';Action='Block';Direction='Outbound';Profile='Any';Program='C:\example\claude.exe';Protocol='Any';LocalPort='Any';RemotePort='Any';LocalAddress='Any';RemoteAddress=$(if ($family -eq 'v4') {$script:ExpectedIPv4NonLoopback} else {$script:ExpectedIPv6NonLoopback});InterfaceAlias='Any';InterfaceType='Any';Service='Any'}
        }
    }
}
function Get-NetFirewallProfile { param($PolicyStore) foreach ($name in @('Domain','Private','Public')) { [pscustomobject]@{Name=$name;Enabled=$script:ProfileEnabled} } }
function Get-WorkbenchFirewallRules { param($RuleGroup,$PolicyStore) $script:Rules }
function Get-NetFirewallApplicationFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Get-NetFirewallAddressFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Get-NetFirewallPortFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Get-NetFirewallInterfaceFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Get-NetFirewallInterfaceTypeFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Get-NetFirewallServiceFilter { param([Parameter(ValueFromPipeline=$true)]$InputObject) process { $InputObject } }
function Test-NewGeneration { Test-IsolatedFirewallProtection -Cfg $script:Cfg -IncludeSunBrowser:$false -Targets $script:Targets -RuleNames @('new-v4','new-v6') }
Reset-FirewallFixture
Assert-True (Test-NewGeneration).Passed 'Valid new rules should pass.'
foreach ($profile in @('Domain, Private, Public','7','0')) {
    $script:Rules | Where-Object Name -like 'new-*' | ForEach-Object { $_.Profile=$profile }
    Assert-True (Test-NewGeneration).Passed "All-profile representation should pass: $profile"
}
foreach ($mutation in @(@('Profile','Domain'),@('Protocol','TCP'),@('LocalPort','443'),@('RemotePort','443'),@('InterfaceAlias','Ethernet'),@('InterfaceType','Wired'),@('LocalAddress','127.0.0.1'),@('Service','ExampleService'),@('Enabled','False'),@('Action','Allow'),@('Direction','Inbound'),@('Program','C:\example\other.exe'))) {
    Reset-FirewallFixture
    ($script:Rules | Where-Object Name -eq 'new-v4').($mutation[0]) = $mutation[1]
    Assert-True (-not (Test-NewGeneration).Passed) "Narrowed new rule must fail despite healthy old rules: $($mutation[0])"
}
Reset-FirewallFixture
$script:Rules = @($script:Rules | Where-Object Name -ne 'new-v6')
Assert-True (-not (Test-NewGeneration).Passed) 'Missing new IPv6 rule must not be masked by old rules.'
Reset-FirewallFixture
$script:ProfileEnabled=$false
Assert-True (-not (Test-NewGeneration).Passed) 'Disabled firewall profiles must fail.'
Reset-FirewallFixture
Assert-True (-not (Test-IsolatedFirewallProtection -Cfg $script:Cfg -Targets $script:Targets -IncludeSunBrowser:$true).Passed) 'Browser scope with no browser target must fail.'
Assert-True (-not (Test-IsolatedFirewallProtection -Cfg $script:Cfg -Targets @() -IncludeSunBrowser:$false).Passed) 'Empty targets must fail.'

# UAC result propagation is tested with a fake Process object.
function Start-Process { param($FilePath,$ArgumentList,[switch]$Wait,[switch]$PassThru,$Verb) Assert-True ($Wait -and $PassThru -and $Verb -eq 'RunAs') 'Elevation must wait and return a Process.'; [pscustomobject]@{ExitCode=23} }
Assert-True ((Start-ElevatedWorkbenchScript -ScriptPath 'C:\example\installer.ps1' -Parameters @{Scope='CliOnly'}) -eq 23) 'Child failure exit code must be preserved.'

foreach ($argument in @('--dangerously-skip-permissions','--settings=untrusted.json','--setting-sources','--mcp-config','--allowedTools','--chrome','remote-control','update')) {
    Assert-Throws { Assert-IsolatedClaudeArguments -ClaudeArgs @($argument) } "Unsafe argument accepted: $argument"
}
Assert-IsolatedClaudeArguments -ClaudeArgs @('--resume','--verbose')
$script:Checks++
$copy = Resolve-IsolatedProfile -Cfg $script:Cfg -VaultDir (Join-Path $env:TEMP 'second-vault') -ProxyUrl 'http://127.0.0.1:10890/' -ExpectedIp '203.0.113.10'
Assert-True ($copy.TunnelProxyUrl -eq 'http://127.0.0.1:10890' -and $copy.ClaudeVaultDir -ne $script:Cfg.ClaudeVaultDir) 'Profile parameters must be isolated from the source config.'
Assert-Throws { Resolve-IsolatedProfile -Cfg $script:Cfg -ProxyUrl 'http://203.0.113.10:10890' } 'Nonloopback proxy must fail.'
Assert-Throws { Resolve-IsolatedProfile -Cfg $script:Cfg -ProxyUrl 'http://127.0.0.1' } 'Implicit proxy ports must fail.'

$fixtureRoot = Join-Path $env:TEMP ('workbench-gate-tests-' + [Guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($fixtureRoot) | Out-Null
try {
    $script:Cfg.SingBoxConfigPath = Join-Path $fixtureRoot 'client.json'
    [IO.File]::WriteAllText($script:Cfg.SingBoxConfigPath,'{"inbounds":[{"type":"mixed","listen":"127.0.0.1","listen_port":10890}],"outbounds":[{"type":"vless","server":"203.0.113.10","server_port":8443,"bind_interface":"Ethernet"}]}')
    $script:OwnerMatches=$true; $script:ConnectionPresent=$true; $script:PhysicalSource=$true
    function Get-NetTCPConnection {
        param($State)
        if ($State -eq 'Listen') { [pscustomobject]@{LocalAddress='127.0.0.1';LocalPort=10890;OwningProcess=42} }
        elseif ($script:ConnectionPresent) { [pscustomobject]@{OwningProcess=42;RemoteAddress='203.0.113.10';RemotePort=8443;LocalAddress=$(if ($script:PhysicalSource) {'192.168.1.2'} else {'198.18.0.2'})} }
    }
    function Get-CimInstance { param($ClassName,$Filter) [pscustomobject]@{ExecutablePath=$(if ($script:OwnerMatches) {$script:Cfg.SingBoxExePath} else {'C:\example\other.exe'});CommandLine=('"'+$script:Cfg.SingBoxExePath+'" run -c "'+$script:Cfg.SingBoxConfigPath+'"')} }
    function Get-NetAdapter { param([switch]$Physical) [pscustomobject]@{Name='Ethernet';Status='Up';HardwareInterface=$true;ifIndex=1} }
    function Get-NetIPAddress { param($InterfaceIndex) [pscustomobject]@{IPAddress='192.168.1.2'} }
    Assert-True (Test-IsolatedTunnelIdentity -Cfg $script:Cfg -RequirePhysicalConnection).Passed 'Matching listener and physical connection should pass.'
    $script:OwnerMatches=$false
    Assert-True (-not (Test-IsolatedTunnelIdentity -Cfg $script:Cfg).Passed) 'Wrong listener owner must fail.'
    $script:OwnerMatches=$true; $script:ConnectionPresent=$false
    Assert-True (-not (Test-IsolatedTunnelIdentity -Cfg $script:Cfg -RequirePhysicalConnection).Passed) 'Missing outer connection after probe must fail.'
    $script:ConnectionPresent=$true; $script:PhysicalSource=$false
    Assert-True (-not (Test-IsolatedTunnelIdentity -Cfg $script:Cfg -RequirePhysicalConnection).Passed) 'Virtual-adapter source must fail.'

    $workspace = Join-Path $fixtureRoot 'project'
    [IO.Directory]::CreateDirectory($workspace) | Out-Null
    Push-Location $workspace
    $savedLocal = $env:LOCALAPPDATA; $savedRoaming = $env:APPDATA
    try {
        # Isolate the fixture from the host's AppData location and ancestor configuration.
        $env:LOCALAPPDATA='C:\example\LocalAppData'; $env:APPDATA='C:\example\RoamingAppData'
        function Get-Item {
            param($LiteralPath,[switch]$Force)
            if ($LiteralPath -eq $workspace) { return [pscustomobject]@{FullName=$workspace;Attributes=[IO.FileAttributes]::Directory;Parent=$null} }
            Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath -Force:$Force
        }
        Assert-True ((Assert-IsolatedClaudeWorkspace -Cfg $script:Cfg) -eq $workspace) 'Clean workspace should pass.'
        [IO.Directory]::CreateDirectory((Join-Path $workspace '.claude')) | Out-Null
        $settingsPath = Join-Path $workspace '.claude\settings.local.json'
        [IO.File]::WriteAllText($settingsPath,'{"env":{"NO_PROXY":"*"}}')
        Assert-Throws { Assert-IsolatedClaudeWorkspace -Cfg $script:Cfg } 'Project proxy override must fail.'
        [IO.File]::WriteAllText($settingsPath,'{"permissions":{"allow":["Bash"]}}')
        Assert-Throws { Assert-IsolatedClaudeWorkspace -Cfg $script:Cfg } 'Project permission override must fail.'
        [IO.File]::WriteAllText($settingsPath,'{}')
        [IO.Directory]::CreateDirectory((Join-Path $workspace 'nested\.claude\skills')) | Out-Null
        Assert-Throws { Assert-IsolatedClaudeWorkspace -Cfg $script:Cfg } 'Nested dynamically discovered skills must fail.'
    } finally { $env:LOCALAPPDATA=$savedLocal; $env:APPDATA=$savedRoaming; Pop-Location }
} finally {
    $resolved = [IO.Path]::GetFullPath($fixtureRoot)
    $tempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($resolved) -notlike 'workbench-gate-tests-*') { throw 'Unsafe test cleanup path.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
$settings = [pscustomobject]@{'update.mode'='none';'http.proxySupport'='override';'http.proxy'=$script:Cfg.TunnelProxyUrl;'http.proxyStrictSSL'=$true;'update.enableWindowsBackgroundUpdates'=$false;'extensions.autoUpdate'=$false;'extensions.autoCheckUpdates'=$false;'git.autofetch'=$false;'claudeCode.environmentVariables'=@([pscustomobject]@{name='CLAUDE_CONFIG_DIR';value=$script:Cfg.ClaudeVaultDir},[pscustomobject]@{name='HTTP_PROXY';value=$script:Cfg.TunnelProxyUrl})}
$expectedEnv = [pscustomobject]@{HTTP_PROXY=$script:Cfg.TunnelProxyUrl}
Assert-IsolatedVSCodeSettings -Cfg $script:Cfg -Settings $settings -ExpectedEnv $expectedEnv
$script:Checks++
$settings.'claudeCode.environmentVariables' += [pscustomobject]@{name='ANTHROPIC_BASE_URL';value='https://example.com'}
Assert-Throws { Assert-IsolatedVSCodeSettings -Cfg $script:Cfg -Settings $settings -ExpectedEnv $expectedEnv } 'Extra extension environment entries must fail.'
$settings.'claudeCode.environmentVariables' = @($settings.'claudeCode.environmentVariables' | Where-Object name -ne 'ANTHROPIC_BASE_URL')
$settings | Add-Member -NotePropertyName 'claudeCode.allowDangerouslySkipPermissions' -NotePropertyValue $true
Assert-Throws { Assert-IsolatedVSCodeSettings -Cfg $script:Cfg -Settings $settings -ExpectedEnv $expectedEnv } 'Unreviewed extension policy settings must fail.'
$script:Version = '2.1.295.0'
function Get-Item { param($LiteralPath) [pscustomobject]@{VersionInfo=[pscustomobject]@{ProductVersion=$script:Version}} }
Assert-IsolatedClaudeVersion -Path 'C:\example\claude.exe'
$script:Checks++
foreach ($version in @('2.1.294.0','2.2.0','invalid')) {
    $script:Version=$version
    Assert-Throws { Assert-IsolatedClaudeVersion -Path 'C:\example\claude.exe' } 'Unreviewed hook-schema versions must fail.'
}

# Verify the shared launcher has no shortcut that bypasses readiness, even in ValidateOnly mode.
function Get-WorkbenchConfig { $script:Cfg }
$script:ReadyCalls=0; $script:ReadyAllowed=$true
function Assert-IsolatedClaudeReady { param($Cfg) $script:ReadyCalls++; if (-not $script:ReadyAllowed) { throw 'Simulated gate refusal.' }; 'C:\example\claude.exe' }
Invoke-IsolatedClaudeCli -ValidateOnly
Assert-True ($global:LASTEXITCODE -eq 0 -and $script:ReadyCalls -eq 1) 'Validation must enter readiness once.'
$script:ReadyAllowed=$false
Invoke-IsolatedClaudeCli -ValidateOnly
Assert-True ($global:LASTEXITCODE -eq 1 -and $script:ReadyCalls -eq 2) 'Readiness failure must propagate to the launcher.'
Invoke-IsolatedClaudeCli -ClaudeArgs @('--dangerously-skip-permissions') -ValidateOnly
Assert-True ($global:LASTEXITCODE -eq 1 -and $script:ReadyCalls -eq 2) 'Unsafe options must be refused before readiness or launch.'
$savedEndpoint=[Environment]::GetEnvironmentVariable('ANTHROPIC_BASE_URL','Process')
function Ensure-ClaudeVaultInitialized { param($Cfg) [pscustomobject]@{env=[pscustomobject]@{HTTP_PROXY=$Cfg.TunnelProxyUrl;HTTPS_PROXY=$Cfg.TunnelProxyUrl;ALL_PROXY=$Cfg.TunnelProxyUrl;NO_PROXY='localhost,127.0.0.1,::1';TZ=$Cfg.TargetTimezone}} }
try {
    $env:ANTHROPIC_BASE_URL='https://example.com'
    Assert-Throws {
        Invoke-WithIsolatedClaudeEnv -Cfg $script:Cfg -Action {
            Assert-True (-not $env:ANTHROPIC_BASE_URL) 'Parent endpoint override must not enter the child environment.'
            Assert-True ($env:CLAUDE_CONFIG_DIR -eq $script:Cfg.ClaudeVaultDir -and $env:HTTP_PROXY -eq $script:Cfg.TunnelProxyUrl) 'Controlled child environment must use the selected vault and proxy.'
            throw 'Simulated native failure.'
        }
    } 'Action failure must not be swallowed.'
    Assert-True ($env:ANTHROPIC_BASE_URL -eq 'https://example.com') 'Parent environment must be restored after failure.'
} finally { [Environment]::SetEnvironmentVariable('ANTHROPIC_BASE_URL',$savedEndpoint,'Process') }
Write-Host "PASS: $script:Checks offline launcher/firewall assertions (Simulated). No live firewall or UAC changes."
