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
    $command += "`nexit `$LASTEXITCODE"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $process = Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" -Verb RunAs -Wait -PassThru
    return $process.ExitCode
}

function Get-TrustedCurlPath {
    $sysCurl = Join-Path $env:SystemRoot "System32\curl.exe"
    if (Test-Path $sysCurl) { return $sysCurl }
    return "curl.exe"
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
            for ($i = 0; $i -lt 8 -and $curPid -gt 0; $i++) {
                $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $curPid" -ErrorAction Stop
                if (-not $proc) { break }
                if ($proc.Name -match $Cfg.BlockedParentProcessRegex) { return $true }
                $curPid = [int]$proc.ParentProcessId
            }
        } catch {}
    }

    return $false
}

function Ensure-ClaudeVaultInitialized {
    param([Parameter(Mandatory = $true)]$Cfg)

    if (-not (Test-Path $Cfg.ClaudeVaultDir)) {
        New-Item -ItemType Directory -Force -Path $Cfg.ClaudeVaultDir | Out-Null
    }
    $vaultSettings = Join-Path $Cfg.ClaudeVaultDir "settings.json"
    if (-not (Test-Path $vaultSettings)) {
        $settingsObj = [ordered]@{
            env = [ordered]@{
                HTTP_PROXY                              = $Cfg.TunnelProxyUrl
                HTTPS_PROXY                             = $Cfg.TunnelProxyUrl
                ALL_PROXY                               = $Cfg.TunnelProxyUrl
                NO_PROXY                                = "localhost,127.0.0.1,::1"
                TZ                                      = $Cfg.TargetTimezone
                DISABLE_TELEMETRY                       = "1"
                DISABLE_ERROR_REPORTING                 = "1"
                CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1"
                DO_NOT_TRACK                            = "1"
            }
        }
        $jsonText = $settingsObj | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($vaultSettings, $jsonText, [System.Text.UTF8Encoding]::new($false))
    }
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
                Start-Process -FilePath (Join-Path $env:SystemRoot "System32\wscript.exe") -ArgumentList "`"$vbsPath`"" | Out-Null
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

    Ensure-ClaudeVaultInitialized -Cfg $Cfg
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
    $vars = @(
        "CLAUDE_CONFIG_DIR",
        "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
        "TZ", "DISABLE_TELEMETRY", "DISABLE_ERROR_REPORTING",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "DO_NOT_TRACK"
    )
    $saved = @{}
    foreach ($v in $vars) {
        $saved[$v] = [Environment]::GetEnvironmentVariable($v, "Process")
    }
    try {
        Set-IsolatedClaudeEnv -Cfg $Cfg
        & $Action
    } finally {
        foreach ($v in $vars) {
            [Environment]::SetEnvironmentVariable($v, $saved[$v], "Process")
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

    # 1. Resolve global Claude CLI binary from claude.cmd / PATH (or npm global fallback)
    $cliCandidates = New-Object System.Collections.Generic.List[string]
    $claudeCmdObj = Get-Command claude.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($claudeCmdObj -and $claudeCmdObj.Source) {
        $cmdDir = Split-Path $claudeCmdObj.Source -Parent
        $fromCmd = Join-Path $cmdDir "node_modules\@anthropic-ai\claude-code\bin\claude.exe"
        if (Test-Path $fromCmd) { $cliCandidates.Add($fromCmd) }
    }
    $npm = Get-Command npm -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($npm) {
        $npmPrefix = & $npm.Source prefix -g 2>$null
        if ($LASTEXITCODE -eq 0 -and $npmPrefix) {
            $fromNpm = Join-Path ($npmPrefix.Trim()) "node_modules\@anthropic-ai\claude-code\bin\claude.exe"
            if ((Test-Path $fromNpm) -and ($cliCandidates -notcontains $fromNpm)) {
                $cliCandidates.Add($fromNpm)
            }
        }
    }
    foreach ($c in $cliCandidates) {
        & $addResolved "ClaudeCLI" $c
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

function Test-FirewallProtection {
    param(
        [Parameter(Mandatory = $true)]$Cfg,
        [bool]$IncludeSunBrowser = $true,
        [string]$PolicyStore = "ActiveStore"
    )
    $issues = New-Object System.Collections.Generic.List[string]

    $profiles = Get-NetFirewallProfile -PolicyStore $PolicyStore -ErrorAction SilentlyContinue
    foreach ($prof in $profiles) {
        if ("$($prof.Enabled)" -ne "True") {
            $issues.Add("Windows 防火墙配置文件 $($prof.Name) 未启用 (Enabled=$($prof.Enabled))")
        }
    }

    try {
        $ruleGroup = Resolve-WorkbenchFirewallGroup -RuleGroup $Cfg.FirewallRuleGroup
        $targets = Get-ExpectedFirewallTargets -Cfg $Cfg -IncludeSunBrowser:$IncludeSunBrowser -Strict
    } catch {
        $issues.Add("目标路径解析异常: $($_.Exception.Message)")
        return [pscustomobject]@{ Passed = $false; TargetCount = 0; ActiveRuleCount = 0; Targets = @(); Issues = $issues.ToArray() }
    }

    if ($targets.Count -eq 0) {
        $issues.Add("未发现任何需要保护的目标程序路径 (请确认已安装 claude CLI 或 AdsPower)")
        return [pscustomobject]@{ Passed = $false; TargetCount = 0; ActiveRuleCount = 0; Targets = @(); Issues = $issues.ToArray() }
    }

    $activeRules = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore $PolicyStore |
        Where-Object { "$($_.Enabled)" -eq "True" -and "$($_.Action)" -eq "Block" -and "$($_.Direction)" -eq "Outbound" })

    $ruleDetails = foreach ($r in $activeRules) {
        $app = ($r | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue).Program
        $addrs = @((($r | Get-NetFirewallAddressFilter -ErrorAction SilentlyContinue).RemoteAddress))
        $proto = ($r | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue).Protocol
        [pscustomobject]@{
            Name    = $r.Name
            Program = $app
            Addrs   = $addrs
            Proto   = "$proto"
        }
    }

    foreach ($t in $targets) {
        $matching = @($ruleDetails | Where-Object {
            $_.Program -and ([string]::Equals($_.Program, $t.Path, [System.StringComparison]::OrdinalIgnoreCase)) -and ($_.Proto -eq "Any")
        })

        $hasV4 = @($matching | Where-Object {
            ($_.Addrs -contains "0.0.0.0-126.255.255.255") -and ($_.Addrs -contains "128.0.0.0-255.255.255.255")
        }).Count -gt 0

        $hasV6 = @($matching | Where-Object {
            (($_.Addrs -contains "::") -or ($_.Addrs -contains "::/128")) -and ($_.Addrs -contains "::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff")
        }).Count -gt 0

        if (-not $hasV4) { $issues.Add("缺少 IPv4 非回环阻断规则: [$($t.Tag)] $($t.Path)") }
        if (-not $hasV6) { $issues.Add("缺少 IPv6 非回环阻断规则: [$($t.Tag)] $($t.Path)") }
    }

    return [pscustomobject]@{
        Passed          = ($issues.Count -eq 0)
        TargetCount     = $targets.Count
        ActiveRuleCount = $activeRules.Count
        Targets         = $targets
        Issues          = $issues.ToArray()
    }
}
