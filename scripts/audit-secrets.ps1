param(
    [string[]]$ExtraTerms = @(),
    [string]$PrivateTermsFile = "",
    [switch]$AllowLocalArtifacts
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path $PSScriptRoot -Parent

Write-Host "=== Pre-Push Privacy & Secret Audit ===" -ForegroundColor Cyan
Write-Host "Scanning: repository workspace and Git index" -ForegroundColor Gray

$findings = New-Object System.Collections.Generic.List[string]
$privateTerms = @($ExtraTerms)
if ($PrivateTermsFile) {
    # Keep this JSON string array outside the checkout. Never echo its contents.
    $rawTerms = Get-Content -LiteralPath $PrivateTermsFile -Raw -Encoding UTF8
    if (-not $rawTerms.TrimStart().StartsWith('[')) { throw 'PrivateTermsFile must contain a JSON array of strings.' }
    $parsedTerms = $rawTerms | ConvertFrom-Json
    $terms = @($parsedTerms)
    if (@($terms | Where-Object { $_ -isnot [string] }).Count) {
        throw 'PrivateTermsFile must contain a JSON array of strings.'
    }
    $privateTerms += $terms
}
$localIdentifiers = @($env:USERNAME, $env:COMPUTERNAME) | Where-Object {
    $_ -and $_.Length -ge 3 -and $_ -notin @('user', 'username', 'admin', 'administrator', 'example', 'localhost', 'runner')
}

function Test-AllowedIp {
    param([string]$Ip)
    $parts = $Ip -split '\.'
    if ($parts.Count -ne 4) { return $true }
    $nums = @()
    foreach ($p in $parts) {
        $n = 0
        if (-not [int]::TryParse($p, [ref]$n)) { return $true }
        if ($n -lt 0 -or $n -gt 255) { return $true }
        $nums += $n
    }
    $a = $nums[0]; $b = $nums[1]; $c = $nums[2]
    # Loopback, private, link-local, zero, broadcast, benchmark (198.18/15), RFC 5737 doc ranges
    if ($a -eq 0 -or $a -eq 10 -or $a -eq 127 -or $a -eq 255) { return $true }
    if ($Ip -eq '126.255.255.255') { return $true } # firewall loopback upper bound
    if ($Ip -eq '128.0.0.0') { return $true }       # firewall loopback lower bound
    if ($a -eq 169 -and $b -eq 254) { return $true }
    if ($a -eq 172 -and $b -ge 16 -and $b -le 31) { return $true }
    if ($a -eq 192 -and $b -eq 168) { return $true }
    if ($a -eq 198 -and ($b -eq 18 -or $b -eq 19)) { return $true }
    if ($a -eq 192 -and $b -eq 0 -and $c -eq 2) { return $true }     # TEST-NET-1
    if ($a -eq 198 -and $b -eq 51 -and $c -eq 100) { return $true }  # TEST-NET-2
    if ($a -eq 203 -and $b -eq 0 -and $c -eq 113) { return $true }   # TEST-NET-3
    # Common public DNS resolvers used in doc examples
    if ($Ip -in @("1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9")) { return $true }
    return $false
}

function Find-SensitiveContent {
    param([string]$RelPath, [string[]]$Lines)
    $lineNo = 0
    foreach ($line in $lines) {
        $lineNo++

        # 1. Check non-placeholder public IPv4.
        $ipMatches = [regex]::Matches($line, '(?<![\d.])((?:\d{1,3}\.){3}\d{1,3})(?![\d.])')
        foreach ($m in $ipMatches) {
            $ip = $m.Groups[1].Value
            if (-not (Test-AllowedIp $ip)) {
                $findings.Add("${relPath}:${lineNo} [PublicIP]")
            }
        }

        # 2. Check non-zero UUIDs
        $uuidMatches = [regex]::Matches($line, '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b')
        foreach ($m in $uuidMatches) {
            if ($m.Value -ne "00000000-0000-0000-0000-000000000000") {
                $findings.Add("${relPath}:${lineNo} [UUID]")
            }
        }

        # 3. Check hardcoded user home paths.
        $winHomeMatches = [regex]::Matches($line, '(?i)[A-Za-z]:[/\\]+Users[/\\]+([^/\\\s"<>]+)')
        foreach ($m in $winHomeMatches) {
            $u = $m.Groups[1].Value
            if ($u -notin @("YourName", "YourUser", "example", "user", "USERNAME")) {
                $findings.Add("${relPath}:${lineNo} [WinHomePath]")
            }
        }
        foreach ($m in [regex]::Matches($line, '/(?:Users|home)/([\p{L}\p{N}_.-]+)')) {
            if ($m.Groups[1].Value -notin @('YourName', 'YourUser', 'example', 'user', 'USERNAME')) {
                $findings.Add("${relPath}:${lineNo} [HomePath]")
            }
        }

        # 4. Check real email addresses
        $emailMatches = [regex]::Matches($line, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')
        foreach ($m in $emailMatches) {
            $em = $m.Value.ToLowerInvariant()
            if ($em -notmatch '@example\.(com|org|net)$') {
                $findings.Add("${relPath}:${lineNo} [Email]")
            }
        }

        # 5. Check private keys
        if ($line -match '-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----') {
            $findings.Add("${relPath}:${lineNo} [PrivateKeyHeader]")
        }

        # 6. Catch public IPv6, including compressed addresses; documentation is allowed.
        foreach ($m in [regex]::Matches($line, '(?<![\w:])(?:[0-9a-fA-F]{0,4}:){2,}[0-9a-fA-F:.]*(?![\w:])')) {
            $ip6 = $null
            if ([System.Net.IPAddress]::TryParse($m.Value, [ref]$ip6) -and
                $ip6.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
                $bytes = $ip6.GetAddressBytes()
                $allowed = $m.Value -in @('::', '::1', '::2', 'ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff') -or
                    $m.Value -match '^(?i)2001:db8:' -or $ip6.IsIPv6LinkLocal -or $ip6.IsIPv6Multicast -or
                    (($bytes[0] -band 0xfe) -eq 0xfc)
                if ($ip6.IsIPv4MappedToIPv6) { $allowed = Test-AllowedIp ($ip6.MapToIPv4().ToString()) }
                if (-not $allowed) { $findings.Add("${relPath}:${lineNo} [PublicIPv6]") }
            }
        }

        # 7. Credential material, without copying matched values into reports.
        if ($line -match '(?i)(?:sk-ant-[a-z0-9_-]{16,}|gh[pousr]_[a-z0-9]{20,})' -or
            $line -match '(?i)"(?:public_key|private_key|short_id|api_key|access_token|refresh_token)"\s*:\s*"(?!YOUR_|REPLACE_|EXAMPLE_|<|0+"|0123456789abcdef"|"|\$)[a-z0-9_+/=-]{8,}"') {
            $findings.Add("${relPath}:${lineNo} [Credential]")
        }

        # 8. Local identifiers are discovered at runtime, never embedded in this file.
        foreach ($identifier in $localIdentifiers) {
            if ($line -match ('(?i)(?<![\p{L}\p{N}])' + [regex]::Escape($identifier) + '(?![\p{L}\p{N}])')) {
                $findings.Add("${relPath}:${lineNo} [LocalIdentifier]")
            }
        }
        foreach ($term in $privateTerms) {
            if (-not [string]::IsNullOrWhiteSpace($term) -and $line.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $findings.Add("${relPath}:${lineNo} [CustomTerm]")
            }
        }
    }
}

function Test-PrivateStagedPath {
    param([string]$Path)
    $name = [System.IO.Path]::GetFileName($Path)
    return (
        $name -match '\.(local\.json|key|pem|log|flag)$' -or
        $name -match '^(sing-box\.exe|\.credentials\.json|\.env(\..*)?|id_(ed25519|rsa).*|node-uri.*\.txt)$' -or
        $Path -match '(^|/)(bin|backups)/' -or
        $Path -match '^config/[^/]*\.local\.[^/]*$' -or
        $Path -eq 'config.json'
    )
}

function Get-AuditPathLabel {
    param([string]$Scope, [string]$Path)
    $before = $findings.Count
    Find-SensitiveContent -RelPath "$Scope [sensitive filename withheld]" -Lines @($Path)
    if ($findings.Count -gt $before) { return "$Scope [sensitive filename withheld]" }
    return "$Scope $Path"
}

$skipDirsRegex = '[/\\](\.git|backups|bin)([/\\]|$)'
$skipFilesRegex = '(\.png|\.jpg|\.jpeg|\.exe|\.tar\.gz|\.zip|\.log|\.flag|\.local\.json)$'
$allFiles = @(Get-ChildItem $repoRoot -Recurse -File -Force | Where-Object {
    $rel = $_.FullName.Substring($repoRoot.Length)
    $rel -notmatch $skipDirsRegex -and
    $_.Name -notmatch $skipFilesRegex
})
foreach ($f in $allFiles) {
    $path = $f.FullName.Substring($repoRoot.Length + 1)
    $label = Get-AuditPathLabel -Scope '[workspace]' -Path $path
    $lines = Get-Content -LiteralPath $f.FullName -Encoding UTF8
    Find-SensitiveContent -RelPath $label -Lines $lines
}

# A worktree can have a .git directory or a .git file.
$workTree = Get-Item -LiteralPath $repoRoot
while ($workTree -and -not (Test-Path -LiteralPath (Join-Path $workTree.FullName '.git'))) {
    $workTree = $workTree.Parent
}
$stagedCount = 0
$indexCount = 0
if ($workTree) {
    # Git writes UTF-8. Windows PowerShell decodes native stdout using the console encoding.
    $savedEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $gitRoot = $workTree.FullName
        $records = @(& git -C $gitRoot diff --cached --name-only --no-relative --diff-filter=d -z --) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw "Git could not enumerate staged changes (exit $LASTEXITCODE)." }
        $stagedCount = @($records.Split([char[]]@([char]0), [System.StringSplitOptions]::RemoveEmptyEntries)).Count
        $indexRecords = @(& git -C $gitRoot ls-files -z --) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw 'Git could not enumerate the index.' }
        foreach ($path in $indexRecords.Split([char[]]@([char]0), [System.StringSplitOptions]::RemoveEmptyEntries)) {
            $indexCount++
            $label = Get-AuditPathLabel -Scope '[index]' -Path $path
            if (Test-PrivateStagedPath $path) {
                $findings.Add("$label [PrivatePath]")
                continue
            }
            if ($path -match '\.(png|jpg|jpeg|gif|webp|ico)$') { continue }
            $lines = @(& git -C $gitRoot --no-pager show --no-ext-diff --no-textconv ":$path")
            if ($LASTEXITCODE -ne 0) { throw "Git could not read staged file '$path' (exit $LASTEXITCODE)." }
            Find-SensitiveContent -RelPath $label -Lines $lines
        }
    } finally {
        [Console]::OutputEncoding = $savedEncoding
    }
}

# Warn if untracked/local runtime artifacts exist inside repo tree
if (-not $AllowLocalArtifacts) {
    $localHits = @(Get-ChildItem $repoRoot -Recurse -File -Force | Where-Object {
        $_.Name -match '(\.local\.json|\.log|\.flag|\.key|\.pem)$' -or $_.Name -eq 'sing-box.exe'
    })
    if ($localHits.Count -gt 0) {
        Write-Host "[INFO] 检测到本地运行时文件，可用 git status 检查跟踪状态：" -ForegroundColor Yellow
        Write-Host "       Local artifact count: $($localHits.Count) (contents and paths withheld)" -ForegroundColor Yellow
    }
}

if ($findings.Count -gt 0) {
    Write-Host "[FAIL] 发现 $($findings.Count) 处疑似敏感信息或未脱敏内容：" -ForegroundColor Red
    $findings | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}

Write-Host "[OK] 已扫描 $($allFiles.Count) 个工作区文件、$indexCount 个索引路径（$stagedCount 个暂存变更）；0 告警。" -ForegroundColor Green
exit 0
