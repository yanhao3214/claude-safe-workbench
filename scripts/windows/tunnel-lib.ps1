$script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$script:EnvConfigPath = Join-Path $script:RepoRoot "config\env.local.json"
$script:EnvExamplePath = Join-Path $script:RepoRoot "config\env.example.json"

function Expand-WorkbenchPath {
    param(
        [string]$RawPath,
        [string]$CallerUserProfile = ""
    )
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return "" }
    $p = $RawPath.Trim()
    if (-not [string]::IsNullOrWhiteSpace($CallerUserProfile)) {
        $p = $p -replace '%USERPROFILE%', $CallerUserProfile
    }
    $expanded = [Environment]::ExpandEnvironmentVariables($p)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path $script:RepoRoot $expanded
    }
    return $expanded
}

function Get-WorkbenchConfig {
    param([string]$CallerUserProfile = "")

    if (-not (Test-Path $script:EnvConfigPath)) {
        throw "未找到本机配置文件 '$($script:EnvConfigPath)'！请先将 config\env.example.json 复制为 config\env.local.json 并填入你的专属参数。"
    }

    $cfg = Get-Content $script:EnvConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

    if ([string]::IsNullOrWhiteSpace($cfg.expectedExitIp) -or $cfg.expectedExitIp -eq "203.0.113.10") {
        Write-Host "[WARN] 检测到 expectedExitIp 仍为文档示例 IP ($($cfg.expectedExitIp))，请在 config\env.local.json 中填入你的真实出口 IP。" -ForegroundColor Yellow
    }

    $proxyHost = if ($cfg.localProxyHost) { "$($cfg.localProxyHost)" } else { "127.0.0.1" }
    $proxyPort = if ($cfg.localProxyPort) { [int]$cfg.localProxyPort } else { 10890 }

    $tunnelDir = if ([string]::IsNullOrWhiteSpace($cfg.tunnelDir)) {
        $script:RepoRoot
    } else {
        Expand-WorkbenchPath -RawPath $cfg.tunnelDir -CallerUserProfile $CallerUserProfile
    }

    $singBoxExe = if (-not [string]::IsNullOrWhiteSpace($cfg.singBoxExePath)) {
        Expand-WorkbenchPath -RawPath $cfg.singBoxExePath -CallerUserProfile $CallerUserProfile
    } else {
        $binCandidate = Join-Path $tunnelDir "bin\sing-box.exe"
        if (Test-Path $binCandidate) { $binCandidate } else { Join-Path $tunnelDir "sing-box.exe" }
    }

    $singBoxCfg = if (-not [string]::IsNullOrWhiteSpace($cfg.singBoxConfigPath)) {
        Expand-WorkbenchPath -RawPath $cfg.singBoxConfigPath -CallerUserProfile $CallerUserProfile
    } else {
        $localClientCfg = Join-Path $script:RepoRoot "config\sing-box.client.local.json"
        if (Test-Path $localClientCfg) { $localClientCfg } else { Join-Path $tunnelDir "config.json" }
    }

    $vaultDir = Expand-WorkbenchPath -RawPath $cfg.claudeVaultDir -CallerUserProfile $CallerUserProfile
    $vscodeDataDir = Expand-WorkbenchPath -RawPath $cfg.vscodeDataDir -CallerUserProfile $CallerUserProfile
    $vscodeExtDir = Join-Path $vscodeDataDir "extensions"
    $vscodeExe = Expand-WorkbenchPath -RawPath $cfg.vscodeExePath -CallerUserProfile $CallerUserProfile
    $adspowerRoot = Expand-WorkbenchPath -RawPath $cfg.adspowerKernelRoot -CallerUserProfile $CallerUserProfile

    return [pscustomobject]@{
        RepoRoot                  = $script:RepoRoot
        TunnelDir                 = $tunnelDir
        SingBoxExePath            = $singBoxExe
        SingBoxConfigPath         = $singBoxCfg
        ExpectedExitIp            = "$($cfg.expectedExitIp)".Trim()
        ExpectedCity              = "$($cfg.expectedCity)".Trim()
        ExpectedCountry           = "$($cfg.expectedCountry)".Trim()
        ExpectedOrg               = "$($cfg.expectedOrg)".Trim()
        TargetTimezone            = if ($cfg.targetTimezone) { "$($cfg.targetTimezone)".Trim() } else { "UTC" }
        LocalProxyHost            = $proxyHost
        LocalProxyPort            = $proxyPort
        TunnelProxyUrl            = "http://${proxyHost}:${proxyPort}"
        ClaudeVaultDir            = $vaultDir
        ClaudeExePath             = Expand-WorkbenchPath -RawPath $cfg.claudeExePath -CallerUserProfile $CallerUserProfile
        VSCodeDataDir             = $vscodeDataDir
        VSCodeExtDir              = $vscodeExtDir
        VSCodeExePath             = $vscodeExe
        AdsPowerKernelRoot        = $adspowerRoot
        ScheduledTaskName         = if ($cfg.scheduledTaskName) { "$($cfg.scheduledTaskName)" } else { "ClaudeSafeTunnel" }
        FirewallRuleGroup         = $cfg.firewallRuleGroup
        BlockedParentProcessRegex = "$($cfg.blockedParentProcessRegex)"
        BlockedParentEnvPrefix    = "$($cfg.blockedParentEnvPrefix)"
    }
}

$script:ExpectedIPv4NonLoopback = @("0.0.0.0-126.255.255.255", "128.0.0.0-255.255.255.255")
$script:ExpectedIPv6NonLoopback = @("::/128", "::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff")

function Resolve-WorkbenchFirewallGroup {
    param($RuleGroup)

    if (-not $PSBoundParameters.ContainsKey("RuleGroup")) {
        try {
            $localConfig = Get-Content -LiteralPath $script:EnvConfigPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "无法读取规则组配置 '$script:EnvConfigPath'。撤销时可用 -RuleGroup 显式指定本实例组名。$($_.Exception.Message)"
        }
        $RuleGroup = $localConfig.firewallRuleGroup
    }
    if ($RuleGroup -isnot [string] -or [string]::IsNullOrWhiteSpace($RuleGroup) -or $RuleGroup.IndexOfAny([char[]]"*?[]") -ge 0) {
        throw "请在 firewallRuleGroup 中填写本实例完整组名，或在撤销时用 -RuleGroup 指定。组名须为非空字符串，且不能含通配符 * ? [ ]。"
    }
    return $RuleGroup
}

function Get-WorkbenchFirewallRules {
    param([string]$RuleGroup, [string]$PolicyStore)

    try {
        Get-NetFirewallRule -Group $RuleGroup -PolicyStore $PolicyStore -ErrorAction Stop |
            Where-Object { [string]::Equals($_.Group, $RuleGroup, [System.StringComparison]::OrdinalIgnoreCase) }
    } catch {
        # NetSecurity reports an empty group as a cmdletization query miss.
        if ($_.FullyQualifiedErrorId -notlike "CmdletizationQuery_NotFound*") { throw }
    }
}

function Start-ElevatedWorkbenchScript {
    param([string]$ScriptPath, [hashtable]$Parameters)

    # Serialize each value as a PowerShell string literal, including paths and groups containing quotes.
    $codeGen = [System.Management.Automation.Language.CodeGeneration]
    $command = '$ErrorActionPreference = "Stop"' + "`n& '" + $codeGen::EscapeSingleQuotedStringContent($ScriptPath) + "'"
    foreach ($key in $Parameters.Keys) {
        $value = $codeGen::EscapeSingleQuotedStringContent($Parameters[$key])
        $command += " -$key '$value'"
    }
    $command = "try {`n" + $command + "`nexit `$LASTEXITCODE`n} catch { [Console]::Error.WriteLine(`$_.Exception.Message); exit 1 }"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $process = Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" -Verb RunAs -Wait -PassThru
    if ($null -eq $process.ExitCode) { throw "Elevated process did not return an exit code." }
    return [int]$process.ExitCode
}

function Get-TrustedCurlPath {
    $sysCurl = Join-Path $env:SystemRoot "System32\curl.exe"
    if (-not (Test-Path -LiteralPath $sysCurl -PathType Leaf)) { throw "Windows curl.exe is missing." }
    return $sysCurl
}

function Test-BlockedParentHost {
    param([Parameter(Mandatory = $true)]$Cfg)

    if (-not [string]::IsNullOrWhiteSpace($Cfg.BlockedParentEnvPrefix)) {
        $pattern = "$($Cfg.BlockedParentEnvPrefix)*"
        if (@(Get-ChildItem "Env:$pattern" -ErrorAction SilentlyContinue).Count -gt 0) {
            return $true
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Cfg.BlockedParentProcessRegex)) {
        try {
            $curPid = $PID
            for ($i = 0; $i -lt 32 -and $curPid -gt 0; $i++) {
                $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $curPid" -ErrorAction Stop
                if (-not $proc) { break }
                if ($proc.Name -match $Cfg.BlockedParentProcessRegex) { return $true }
                if ([int]$proc.ParentProcessId -eq $curPid) { throw 'Invalid process ancestry.' }
                $curPid = [int]$proc.ParentProcessId
            }
        } catch { throw "Cannot verify parent process ancestry: $($_.Exception.Message)" }
    }

    return $false
}

function Ensure-ClaudeVaultInitialized {
    param([Parameter(Mandatory = $true)]$Cfg)
    # Initialization is explicit: switch-claude-mode.ps1. Missing or changed policy fails closed.
    . (Join-Path $PSScriptRoot 'claude-policy.ps1')
    return (Assert-IsolatedClaudePolicy -Cfg $Cfg)
}
function Start-IsolatedTunnelIfNeeded {
    param([Parameter(Mandatory = $true)]$Cfg)

    $running = @(Get-CimInstance Win32_Process -Filter "Name = 'sing-box.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.ExecutablePath -and [string]::Equals($_.ExecutablePath, $Cfg.SingBoxExePath, [System.StringComparison]::OrdinalIgnoreCase)
    })

    if ($running.Count -eq 0) {
        Write-Host "[ClaudeGuard] 正在拉起本地独立通道 ($($Cfg.TunnelProxyUrl))..." -ForegroundColor Yellow
        $started = $false
        try {
            $task = Get-ScheduledTask -TaskName $Cfg.ScheduledTaskName -ErrorAction SilentlyContinue
            if ($task) {
                Start-ScheduledTask -TaskName $Cfg.ScheduledTaskName -ErrorAction Stop
                $started = $true
            }
        } catch {}

        if (-not $started) {
            $vbsPath = Join-Path $PSScriptRoot "start-tunnel-silent.vbs"
            if (Test-Path $vbsPath) {
                Start-Process -FilePath (Join-Path $env:SystemRoot "System32\wscript.exe") -ArgumentList "`"$vbsPath`"" -WindowStyle Hidden | Out-Null
            }
        }
        Start-Sleep -Seconds 2
    }
}

function Test-IsolatedTunnel {
    param([Parameter(Mandatory = $true)]$Cfg)

    if (Test-BlockedParentHost -Cfg $Cfg) {
        Write-Host "[ClaudeGuard] 安全拦截：检测到当前处于受限第三方宿主进程内部，严禁启动隔离版 Claude！请使用独立终端或隔离版 VS Code。" -ForegroundColor Red
        return $null
    }

    Start-IsolatedTunnelIfNeeded -Cfg $Cfg

    $identity = Test-IsolatedTunnelIdentity -Cfg $Cfg
    if (-not $identity.Passed) { throw ($identity.Issues -join '; ') }

    $curlExe = Get-TrustedCurlPath
    $savedNoProxyUpper = [Environment]::GetEnvironmentVariable("NO_PROXY", "Process")
    $savedNoProxyLower = [Environment]::GetEnvironmentVariable("no_proxy", "Process")

    try {
        # Clear NO_PROXY temporarily & pass -q first so parent NO_PROXY=* / .curlrc cannot bypass probe
        [Environment]::SetEnvironmentVariable("NO_PROXY", $null, "Process")
        [Environment]::SetEnvironmentVariable("no_proxy", $null, "Process")

        $raw = & $curlExe -q -fsS --max-time 6 --noproxy "localhost,127.0.0.1,::1" -x $Cfg.TunnelProxyUrl https://ipinfo.io/json 2>$null
        if ($LASTEXITCODE -eq 0 -and $raw) {
            try {
                $info = $raw | ConvertFrom-Json
                if ($info.ip) {
                    if ($info.ip -ne $Cfg.ExpectedExitIp) {
                        Write-Host "[ClaudeGuard] 拦截启动：当前出口 IP 为 '$($info.ip)'，不是预期专属 IP '$($Cfg.ExpectedExitIp)'！" -ForegroundColor Red
                        return $null
                    }
                    Assert-IsolatedTunnelProbeIdentity -Cfg $Cfg -OwningProcess $identity.OwningProcess
                    return $info
                }
            } catch {}
        }

        foreach ($fbUrl in @("https://api.ipify.org", "https://checkip.amazonaws.com")) {
            $fbRaw = (& $curlExe -q -fsS --max-time 6 --noproxy "localhost,127.0.0.1,::1" -x $Cfg.TunnelProxyUrl $fbUrl 2>$null)
            if ($LASTEXITCODE -eq 0 -and $fbRaw) {
                $fbIp = $fbRaw.Trim()
                if ($fbIp -match '^\d{1,3}(\.\d{1,3}){3}$') {
                    if ($fbIp -ne $Cfg.ExpectedExitIp) {
                        Write-Host "[ClaudeGuard] 拦截启动：备用检测出口 IP 为 '$fbIp'，不是预期专属 IP '$($Cfg.ExpectedExitIp)'！" -ForegroundColor Red
                        return $null
                    }
                    Assert-IsolatedTunnelProbeIdentity -Cfg $Cfg -OwningProcess $identity.OwningProcess
                    return [pscustomobject]@{
                        ip      = $Cfg.ExpectedExitIp
                        city    = $Cfg.ExpectedCity
                        country = $Cfg.ExpectedCountry
                        org     = $Cfg.ExpectedOrg
                    }
                }
            }
        }
    } finally {
        [Environment]::SetEnvironmentVariable("NO_PROXY", $savedNoProxyUpper, "Process")
        [Environment]::SetEnvironmentVariable("no_proxy", $savedNoProxyLower, "Process")
    }

    Write-Host "[ClaudeGuard] 拦截启动：无法通过 $($Cfg.TunnelProxyUrl) 确认出口 IP，已阻止执行以防泄露真实 IP！" -ForegroundColor Red
    return $null
}

function Set-IsolatedClaudeEnv {
    param([Parameter(Mandatory = $true)]$Cfg)

    $settings = Ensure-ClaudeVaultInitialized -Cfg $Cfg
    foreach ($property in $settings.env.PSObject.Properties) {
        [Environment]::SetEnvironmentVariable($property.Name, [string]$property.Value, 'Process')
    }
    $env:CLAUDE_CONFIG_DIR = $Cfg.ClaudeVaultDir
    $env:HTTP_PROXY = $Cfg.TunnelProxyUrl
    $env:HTTPS_PROXY = $Cfg.TunnelProxyUrl
    $env:ALL_PROXY = $Cfg.TunnelProxyUrl
    $env:NO_PROXY = "localhost,127.0.0.1,::1"
    $env:TZ = $Cfg.TargetTimezone
    $env:DISABLE_TELEMETRY = "1"
    $env:DISABLE_ERROR_REPORTING = "1"
    $env:CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1"
    $env:DO_NOT_TRACK = "1"
}

function Invoke-WithIsolatedClaudeEnv {
    param(
        [Parameter(Mandatory = $true)]$Cfg,
        [Parameter(Mandatory = $true)][scriptblock]$Action
    )
    $saved = @{}
    foreach ($entry in [Environment]::GetEnvironmentVariables('Process').GetEnumerator()) {
        $saved[$entry.Key] = $entry.Value
    }
    $keep = @('SystemRoot','WINDIR','SystemDrive','COMSPEC','PATH','PATHEXT','TEMP','TMP','USERPROFILE','APPDATA','LOCALAPPDATA','HOMEDRIVE','HOMEPATH','ProgramFiles','ProgramFiles(x86)','ProgramW6432','ProgramData','CommonProgramFiles','OS','PROCESSOR_ARCHITECTURE','NUMBER_OF_PROCESSORS','TERM','COLORTERM')
    try {
        foreach ($key in @($saved.Keys)) {
            if ($keep -notcontains $key) { [Environment]::SetEnvironmentVariable($key, $null, 'Process') }
        }
        Set-IsolatedClaudeEnv -Cfg $Cfg
        & $Action
    } finally {
        foreach ($key in @([Environment]::GetEnvironmentVariables('Process').Keys)) {
            [Environment]::SetEnvironmentVariable($key, $null, 'Process')
        }
        foreach ($key in $saved.Keys) {
            [Environment]::SetEnvironmentVariable($key, [string]$saved[$key], 'Process')
        }
    }
}

function Resolve-CanonicalHardlinks {
    param(
        [Parameter(Mandatory = $true)][string]$InputPath,
        [switch]$Strict
    )
    if (-not (Test-Path $InputPath)) {
        if ($Strict) { throw "目标可执行文件不存在: $InputPath" }
        return @()
    }
    # Use native PS hashtable (case-insensitive, PS 5.1 safe)
    $results = @{}
    $drive = [System.IO.Path]::GetPathRoot($InputPath).TrimEnd('\')
    $fsutilExe = Join-Path $env:SystemRoot "System32\fsutil.exe"
    $fsOut = & $fsutilExe hardlink list "$InputPath" 2>$null
    if ($LASTEXITCODE -eq 0 -and $fsOut) {
        foreach ($line in $fsOut) {
            $trimmed = $line.Trim()
            if ($trimmed -and $trimmed.StartsWith("\")) {
                $full = "$drive$trimmed"
                if (Test-Path $full) {
                    $results[$full] = $true
                }
            }
        }
    }
    if ($results.Count -eq 0) {
        if ($Strict) {
            throw "fsutil hardlink list 解析失败，拒绝使用未展开符号链接的路径: $InputPath"
        }
        return @()
    }
    return @($results.Keys | Sort-Object)
}

function Get-ExpectedFirewallTargets {
    param(
        [Parameter(Mandatory = $true)]$Cfg,
        [bool]$IncludeSunBrowser = $true,
        [switch]$Strict
    )
    $targets = New-Object System.Collections.Generic.List[object]
    $seenPaths = @{}

    $addResolved = {
        param([string]$BaseTag, [string]$RawPath)
        $realPaths = Resolve-CanonicalHardlinks -InputPath $RawPath -Strict:$Strict
        $idx = 1
        foreach ($rp in $realPaths) {
            if (-not $seenPaths.ContainsKey($rp)) {
                $seenPaths[$rp] = $true
                $tag = if ($realPaths.Count -gt 1) { "$BaseTag-HL$idx" } else { $BaseTag }
                $targets.Add([pscustomobject]@{ Tag = $tag; Path = $rp; Category = $BaseTag })
                $idx++
            }
        }
    }

    # Resolve the native binary directly; never invoke the PATH shim from this library.
    try {
        $nativeExe = Get-IsolatedClaudeExecutable -Cfg $Cfg
        & $addResolved 'ClaudeCLI' $nativeExe
    } catch {
        if ($Strict) { throw }
    }
    # 2. Resolve any bundled claude.exe under isolated VS Code extensions directory
    if (Test-Path $Cfg.VSCodeExtDir) {
        $extBins = Get-ChildItem $Cfg.VSCodeExtDir -Filter "claude.exe" -Recurse -ErrorAction SilentlyContinue
        $idx = 1
        foreach ($b in $extBins) {
            & $addResolved "VSCodeClaude$idx" $b.FullName
            $idx++
        }
    }

    # 3. Resolve AdsPower SunBrowser kernels (when enabled)
    if ($IncludeSunBrowser) {
        $root = $Cfg.AdsPowerKernelRoot
        $sunBins = @()
        if (-not [string]::IsNullOrWhiteSpace($root) -and (Test-Path -LiteralPath $root -PathType Container)) {
            $scanErrorAction = if ($Strict) { "Stop" } else { "SilentlyContinue" }
            $sunBins = @(Get-ChildItem -LiteralPath $root -Filter "SunBrowser.exe" -File -Recurse -ErrorAction $scanErrorAction)
        }
        if ($Strict -and $sunBins.Count -eq 0) {
            throw "在浏览器内核目录 '$root' 未找到 SunBrowser.exe。请修正 config/env.local.json 中 adspowerKernelRoot 或改用 -Scope CliOnly。"
        }
        foreach ($sb in $sunBins) {
            $verFolder = Split-Path (Split-Path $sb.FullName -Parent) -Leaf
            $safeTag = "SunBrowser-" + ($verFolder -replace '[^a-zA-Z0-9_-]', '_')
            & $addResolved $safeTag $sb.FullName
        }
    }

    return $targets.ToArray()
}

function Test-IsolatedFirewallProtection {
    param(
        [Parameter(Mandatory = $true)]$Cfg,
        [bool]$IncludeSunBrowser = $true,
        [string]$PolicyStore = 'ActiveStore',
        [string[]]$RuleNames,
        [object[]]$Targets
    )
    $issues = New-Object 'System.Collections.Generic.List[string]'
    $activeRules = @(); $resolved = @()
    try {
        $profiles = @(Get-NetFirewallProfile -PolicyStore $PolicyStore -ErrorAction Stop)
        foreach ($name in @('Domain','Private','Public')) {
            $profile = @($profiles | Where-Object { [string]$_.Name -eq $name })
            if ($profile.Count -ne 1 -or [string]$profile[0].Enabled -ne 'True') {
                $issues.Add("Firewall profile $name is missing or disabled.")
            }
        }
        $ruleGroup = Resolve-WorkbenchFirewallGroup -RuleGroup $Cfg.FirewallRuleGroup
        $resolved = if ($PSBoundParameters.ContainsKey('Targets')) { @($Targets) } else {
            @(Get-ExpectedFirewallTargets -Cfg $Cfg -IncludeSunBrowser:$IncludeSunBrowser -Strict)
        }
        if ($resolved.Count -eq 0) { throw 'No protected executable targets were resolved.' }
        if ($IncludeSunBrowser -and @($resolved | Where-Object { $_.Category -like 'SunBrowser*' }).Count -eq 0) {
            throw 'Browser protection requested but no browser target was resolved.'
        }
        $activeRules = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore $PolicyStore)
        if ($PSBoundParameters.ContainsKey('RuleNames')) {
            if (@($RuleNames).Count -eq 0) { throw 'New generation rule list is empty.' }
            $activeRules = @($activeRules | Where-Object { $RuleNames -contains $_.Name })
            foreach ($name in $RuleNames) {
                if (@($activeRules | Where-Object Name -eq $name).Count -ne 1) { $issues.Add("New rule missing or ambiguous: $name") }
            }
        }
        $details = foreach ($rule in $activeRules) {
            $app = $rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
            $address = $rule | Get-NetFirewallAddressFilter -ErrorAction Stop
            $port = $rule | Get-NetFirewallPortFilter -ErrorAction Stop
            $interface = $rule | Get-NetFirewallInterfaceFilter -ErrorAction Stop
            $interfaceType = $rule | Get-NetFirewallInterfaceTypeFilter -ErrorAction Stop
            $service = $rule | Get-NetFirewallServiceFilter -ErrorAction Stop
            $profileNames = @(([string]$rule.Profile -split ',') | ForEach-Object { $_.Trim() })
            $allProfiles = ([string]$rule.Profile -in @('Any','0','7')) -or
                (@($profileNames | Sort-Object -Unique).Count -eq 3 -and
                    @('Domain','Private','Public' | Where-Object { $profileNames -notcontains $_ }).Count -eq 0)
            $unrestricted = $allProfiles -and [string]$rule.Enabled -eq 'True' -and
                [string]$rule.Action -eq 'Block' -and [string]$rule.Direction -eq 'Outbound' -and
                [string]$port.Protocol -in @('Any','256') -and
                [string]$port.LocalPort -eq 'Any' -and [string]$port.RemotePort -eq 'Any' -and
                [string]$address.LocalAddress -eq 'Any' -and
                [string]$interface.InterfaceAlias -eq 'Any' -and [string]$interfaceType.InterfaceType -eq 'Any' -and
                [string]$service.Service -eq 'Any'
            [pscustomobject]@{ Program=$app.Program; Addresses=@($address.RemoteAddress); Unrestricted=$unrestricted }
            if ($PSBoundParameters.ContainsKey('RuleNames') -and -not $unrestricted) { $issues.Add("New rule has narrowed filters: $($rule.Name)") }
        }
        foreach ($target in $resolved) {
            $matching = @($details | Where-Object { $_.Unrestricted -and [string]::Equals($_.Program,$target.Path,[StringComparison]::OrdinalIgnoreCase) })
            $v4 = @($matching | Where-Object { $_.Addresses -contains $script:ExpectedIPv4NonLoopback[0] -and $_.Addresses -contains $script:ExpectedIPv4NonLoopback[1] }).Count -gt 0
            $v6 = @($matching | Where-Object { ($_.Addresses -contains '::' -or $_.Addresses -contains '::/128') -and $_.Addresses -contains $script:ExpectedIPv6NonLoopback[1] }).Count -gt 0
            if (-not $v4) { $issues.Add("Missing unrestricted IPv4 block: $($target.Tag)") }
            if (-not $v6) { $issues.Add("Missing unrestricted IPv6 block: $($target.Tag)") }
        }
    } catch { $issues.Add("Firewall verification failed: $($_.Exception.Message)") }
    [pscustomobject]@{ Passed=($issues.Count -eq 0); TargetCount=$resolved.Count; ActiveRuleCount=$activeRules.Count; Targets=$resolved; Issues=$issues.ToArray() }
}

function Test-FirewallProtection {
    param([Parameter(Mandatory = $true)]$Cfg, [bool]$IncludeSunBrowser = $true, [string]$PolicyStore = 'ActiveStore')
    Test-IsolatedFirewallProtection -Cfg $Cfg -IncludeSunBrowser:$IncludeSunBrowser -PolicyStore $PolicyStore
}

function Get-IsolatedClaudeExecutable {
    param([Parameter(Mandatory = $true)]$Cfg)
    if ($Cfg.ClaudeExePath) {
        if (-not (Test-Path -LiteralPath $Cfg.ClaudeExePath -PathType Leaf) -or [IO.Path]::GetFileName($Cfg.ClaudeExePath) -ne 'claude.exe') {
            throw 'claudeExePath must identify the installed native claude.exe.'
        }
        return [IO.Path]::GetFullPath($Cfg.ClaudeExePath)
    }
    foreach ($command in @(Get-Command claude.exe,claude.cmd -All -CommandType Application -ErrorAction SilentlyContinue)) {
        if ([IO.Path]::GetExtension($command.Source) -eq '.exe') { return $command.Source }
        $candidate = Join-Path (Split-Path $command.Source -Parent) 'node_modules\@anthropic-ai\claude-code\bin\claude.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    throw 'Native claude.exe was not found. Set claudeExePath in env.local.json; a shim is not a native executable.'
}

function Resolve-IsolatedProfile {
    param([Parameter(Mandatory = $true)]$Cfg, [string]$VaultDir, [string]$ProxyUrl, [string]$ExpectedIp)
    $copy = $Cfg | Select-Object *
    if ($VaultDir) { $copy.ClaudeVaultDir = Expand-WorkbenchPath -RawPath $VaultDir }
    if ($ProxyUrl) { $copy.TunnelProxyUrl = $ProxyUrl }
    if ($ExpectedIp) { $copy.ExpectedExitIp = $ExpectedIp }
    $uri = [uri]$copy.TunnelProxyUrl
    if ($copy.TunnelProxyUrl -notmatch '^http://127\.0\.0\.1:\d{1,5}/?$' -or -not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1' -or $uri.Port -lt 1 -or $uri.UserInfo -or $uri.AbsolutePath -ne '/' -or $uri.Query -or $uri.Fragment) {
        throw 'ProxyUrl must be an HTTP loopback endpoint at 127.0.0.1 with no credentials or path.'
    }
    $copy.TunnelProxyUrl = $copy.TunnelProxyUrl.TrimEnd('/')
    $copy.LocalProxyHost = $uri.Host; $copy.LocalProxyPort = $uri.Port
    $ip = $null
    if (-not [Net.IPAddress]::TryParse($copy.ExpectedExitIp,[ref]$ip) -or $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'ExpectedIp must be an IPv4 address.' }
    if (-not $copy.ClaudeVaultDir -or [IO.Path]::GetFullPath($copy.ClaudeVaultDir).TrimEnd('\') -eq (Join-Path $env:USERPROFILE '.claude')) { throw 'A dedicated non-default Claude vault is required.' }
    return $copy
}

function Test-IsolatedTunnelIdentity {
    param([Parameter(Mandatory = $true)]$Cfg, [switch]$RequirePhysicalConnection)
    $issues = New-Object 'System.Collections.Generic.List[string]'
    $owner = 0; $physical = $false
    try {
        $config = Get-Content -LiteralPath $Cfg.SingBoxConfigPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $outbounds = @($config.outbounds)
        if ($outbounds.Count -ne 1 -or $outbounds[0].type -ne 'vless') { throw 'Expected exactly one VLESS outbound and no direct fallback.' }
        $outbound = $outbounds[0]
        $remoteIp = $null
        if (-not [Net.IPAddress]::TryParse([string]$outbound.server,[ref]$remoteIp) -or $remoteIp.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or [int]$outbound.server_port -lt 1 -or [int]$outbound.server_port -gt 65535) { throw 'VLESS server must be an explicit IPv4 address and valid port.' }
        $inbounds = @($config.inbounds | Where-Object { $_.listen -eq $Cfg.LocalProxyHost -and [int]$_.listen_port -eq $Cfg.LocalProxyPort -and $_.type -in @('mixed','http') })
        if ($inbounds.Count -ne 1) { throw 'Configured proxy inbound does not match the selected profile.' }
        $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $_.LocalAddress -eq $Cfg.LocalProxyHost -and $_.LocalPort -eq $Cfg.LocalProxyPort })
        if ($listeners.Count -ne 1) { throw 'Expected exactly one loopback listener.' }
        $owner = [int]$listeners[0].OwningProcess
        $process = Get-CimInstance Win32_Process -Filter "ProcessId = $owner" -ErrorAction Stop
        if (-not $process -or -not [string]::Equals($process.ExecutablePath,$Cfg.SingBoxExePath,[StringComparison]::OrdinalIgnoreCase)) { throw 'Proxy listener does not belong to the configured sing-box executable.' }
        $launchPattern = '^\s*"?' + [regex]::Escape($Cfg.SingBoxExePath) + '"?\s+run\s+(?:-c|--config)(?:=|\s+)"?' + [regex]::Escape($Cfg.SingBoxConfigPath) + '"?\s*$'
        if ($process.CommandLine -notmatch $launchPattern) { throw 'Listener process must use the configured client file with a single run -c invocation.' }
        $adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { [string]$_.Status -eq 'Up' -and $_.HardwareInterface })
        if ($outbound.bind_interface) { $adapters = @($adapters | Where-Object { $_.Name -eq $outbound.bind_interface }) }
        if ($adapters.Count -eq 0) { throw 'No selected physical network adapter is up.' }
        $addresses = @($adapters | ForEach-Object { Get-NetIPAddress -InterfaceIndex $_.ifIndex -ErrorAction Stop } | ForEach-Object IPAddress)
        $connections = @(Get-NetTCPConnection -State Established -ErrorAction Stop | Where-Object { $_.OwningProcess -eq $owner -and $_.RemoteAddress -eq $outbound.server -and $_.RemotePort -eq $outbound.server_port })
        foreach ($connection in $connections) {
            if ($addresses -notcontains $connection.LocalAddress) { throw 'Outer tunnel connection uses a nonphysical or unexpected interface.' }
        }
        $physical = $connections.Count -gt 0
        if ($RequirePhysicalConnection -and -not $physical) { throw 'No established outer tunnel connection on the physical adapter was observed.' }
    } catch { $issues.Add("Tunnel identity verification failed: $($_.Exception.Message)") }
    [pscustomobject]@{Passed=($issues.Count -eq 0); OwningProcess=$owner; PhysicalConnection=$physical; Issues=$issues.ToArray()}
}

function Assert-IsolatedTunnelProbeIdentity {
    param([Parameter(Mandatory = $true)]$Cfg, [int]$OwningProcess)
    $after = Test-IsolatedTunnelIdentity -Cfg $Cfg -RequirePhysicalConnection
    if (-not $after.Passed -or $after.OwningProcess -ne $OwningProcess) { throw 'Tunnel listener or physical uplink changed during the exit probe.' }
}

. (Join-Path $PSScriptRoot 'cli-guard.ps1')
