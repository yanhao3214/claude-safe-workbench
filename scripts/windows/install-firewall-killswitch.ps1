param(
    [ValidateSet("Prompt", "All", "CliOnly")]
    [string]$Scope = "Prompt",
    [string]$CallerUserProfile = ""
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

if ([string]::IsNullOrWhiteSpace($CallerUserProfile)) {
    $CallerUserProfile = $env:USERPROFILE
}

# Auto-elevate via standard Windows UAC prompt if not running as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ClaudeGuard] 正在请求 Windows 管理员权限以配置防火墙物理熔断规则..." -ForegroundColor Yellow
    exit (Start-ElevatedWorkbenchScript -ScriptPath $PSCommandPath -Parameters @{ Scope = $Scope; CallerUserProfile = $CallerUserProfile })
}

$cfg = Get-WorkbenchConfig -CallerUserProfile $CallerUserProfile
$ruleGroup = Resolve-WorkbenchFirewallGroup -RuleGroup $cfg.FirewallRuleGroup

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  Claude Safe Workbench - Windows 防火墙物理熔断配置器" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "原子升级特性（零保护空窗）：" -ForegroundColor Gray
Write-Host "  1. 先创建新一代规则并逐条核验 ActiveStore 生效，全部通过后才清理旧代规则" -ForegroundColor Gray
Write-Host "  2. 任一目标解析或创建失败自动回滚新代、保留旧代保护，绝不出现裸奔窗口" -ForegroundColor Gray
Write-Host "  3. 自动展开 nvm/软链接与 NTFS 硬链接，彻底消除路径不匹配漏杀" -ForegroundColor Gray
Write-Host ""

$includeSunBrowser = $false
if ($Scope -eq "All") {
    $includeSunBrowser = $true
} elseif ($Scope -eq "CliOnly") {
    $includeSunBrowser = $false
} else {
    Write-Host "请选择要加防火墙物理熔断的目标：" -ForegroundColor White
    Write-Host "  [1] 锁死 claude.exe（含全部硬链接与 VS Code 扩展内置版）+ AdsPower SunBrowser.exe（推荐，Web + CLI 双端全锁）" -ForegroundColor Green
    Write-Host "  [2] 仅锁死 claude.exe（缩小保护范围，将移除已有 SunBrowser 规则）" -ForegroundColor Yellow
    $choice = Read-Host "请输入 1 或 2（直接回车默认选 1）"
    if ([string]::IsNullOrWhiteSpace($choice) -or $choice.Trim() -eq "1") {
        $includeSunBrowser = $true
    } elseif ($choice.Trim() -eq "2") {
        $includeSunBrowser = $false
    } else {
        Write-Host "[取消] 未识别的选项，已退出且未做任何修改。" -ForegroundColor Red
        exit 1
    }
}

# Step 1: Strictly resolve ALL targets BEFORE touching any existing firewall rules
$targets = Get-ExpectedFirewallTargets -Cfg $cfg -IncludeSunBrowser:$includeSunBrowser -Strict
if ($targets.Count -eq 0) {
    Write-Host "[ERROR] 未找到任何可加规则的目标可执行文件，已保留原有规则并退出。" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "已严格解析出以下 $($targets.Count) 个内核真实物理路径：" -ForegroundColor Cyan
$targets | ForEach-Object { Write-Host "  - [$($_.Tag)] $($_.Path)" -ForegroundColor White }
Write-Host ""

# Step 2: Snapshot existing rules (DO NOT delete yet — zero unprotected window)
$oldRules = @(Get-WorkbenchFirewallRules -RuleGroup $ruleGroup -PolicyStore PersistentStore)
$gen = (Get-Date).ToString("yyyyMMddHHmmssfff") + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
$newNames = New-Object System.Collections.Generic.List[string]

Write-Host "[INFO] 开始原子写入新一代规则 (Generation: $gen)，旧代规则 ($($oldRules.Count) 条) 在校验通过前继续生效..." -ForegroundColor DarkCyan

try {
    foreach ($t in $targets) {
        $nameV4 = "ClaudeGuard-Block-$($t.Tag)-IPv4-$gen"
        $nameV6 = "ClaudeGuard-Block-$($t.Tag)-IPv6-$gen"

        New-NetFirewallRule `
            -Name $nameV4 `
            -DisplayName $nameV4 `
            -Group $ruleGroup `
            -Description "Block all non-loopback IPv4 outbound for $($t.Tag) (gen $gen)." `
            -Direction Outbound `
            -Action Block `
            -Enabled True `
            -Profile Any `
            -Protocol Any `
            -InterfaceType Any `
            -Program $t.Path `
            -RemoteAddress $script:ExpectedIPv4NonLoopback | Out-Null
        $newNames.Add($nameV4)

        New-NetFirewallRule `
            -Name $nameV6 `
            -DisplayName $nameV6 `
            -Group $ruleGroup `
            -Description "Block all non-loopback IPv6 outbound for $($t.Tag) (gen $gen)." `
            -Direction Outbound `
            -Action Block `
            -Enabled True `
            -Profile Any `
            -Protocol Any `
            -InterfaceType Any `
            -Program $t.Path `
            -RemoteAddress $script:ExpectedIPv6NonLoopback | Out-Null
        $newNames.Add($nameV6)
    }

    # Step 3: Verify every new-generation rule in BOTH PersistentStore & ActiveStore
    Write-Host "=== 新一代规则逐条核验（PersistentStore & ActiveStore） ===" -ForegroundColor Cyan
    foreach ($rn in $newNames) {
        $pRule = Get-NetFirewallRule -Name $rn -PolicyStore PersistentStore -ErrorAction SilentlyContinue
        $aRule = Get-NetFirewallRule -Name $rn -PolicyStore ActiveStore -ErrorAction SilentlyContinue
        if (-not $pRule -or -not $aRule -or $pRule.Group -ne $ruleGroup -or $aRule.Group -ne $ruleGroup -or "$($pRule.Enabled)" -ne "True" -or "$($aRule.Enabled)" -ne "True" -or "$($aRule.Action)" -ne "Block" -or "$($aRule.Direction)" -ne "Outbound") {
            throw "新一代规则未完整生效: $rn"
        }
        $appFilter = $aRule | Get-NetFirewallApplicationFilter
        Write-Host "[OK] $rn -> $($appFilter.Program)" -ForegroundColor Green
    }

    foreach ($store in @('PersistentStore','ActiveStore')) {
        # Restrict coverage to this generation: healthy old rules must never mask a broken replacement.
        $audit = Test-IsolatedFirewallProtection -Cfg $cfg -IncludeSunBrowser:$includeSunBrowser -PolicyStore $store -RuleNames $newNames.ToArray() -Targets $targets
        if (-not $audit.Passed) {
            throw ("$store 新代独立覆盖率核验未通过: " + ($audit.Issues -join "; "))
        }
    }
} catch {
    Write-Host "[FAIL] 写入或核验新一代规则失败: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "[ROLLBACK] 正在仅清理本次失败的新代规则，完整保留原有旧代保护规则..." -ForegroundColor Yellow
    foreach ($rn in $newNames) {
        Get-NetFirewallRule -Name $rn -PolicyStore PersistentStore -ErrorAction SilentlyContinue |
            Where-Object { $_.Group -eq $ruleGroup } | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    }
    exit 1
}

# Step 4: ONLY AFTER 100% of new-generation rules are active & verified, retire old-generation rules
if ($oldRules.Count -gt 0) {
    Write-Host "[INFO] 新代规则已 100% 生效，正在安全清理旧代规则 ($($oldRules.Count) 条)..." -ForegroundColor DarkYellow
    $oldRules | Remove-NetFirewallRule
}

$finalAudit = Test-FirewallProtection -Cfg $cfg -IncludeSunBrowser:$includeSunBrowser -PolicyStore "ActiveStore"
if (-not $finalAudit.Passed) {
    Write-Host "[ERROR] 清理旧代后复核发现缺口: $($finalAudit.Issues -join '; ')" -ForegroundColor Red
    exit 1
}

$manifestPath = Join-Path $cfg.TunnelDir "backups\firewall-rules-manifest.json"
New-Item -ItemType Directory -Force -Path (Split-Path $manifestPath -Parent) | Out-Null
$manifestJson = [pscustomobject]@{
    Version           = 4
    Generation        = $gen
    CreatedAt         = (Get-Date).ToString("o")
    RuleGroup         = $ruleGroup
    IncludeSunBrowser = $includeSunBrowser
    Targets           = $targets
    Rules             = $newNames
} | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText($manifestPath, $manifestJson, [System.Text.UTF8Encoding]::new($false))

Write-Host ""
Write-Host "[SUCCESS] 原子切换完成！全部 $($newNames.Count) 条防火墙物理熔断规则已在 ActiveStore 实时生效（覆盖 $($targets.Count) 个真实路径）。" -ForegroundColor Green
Write-Host "如需随时撤销，双击同目录下的：撤销-防火墙物理熔断.bat" -ForegroundColor Gray
exit 0
