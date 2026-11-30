param(
    [string[]]$ExtraTerms = @(),
    [switch]$AllowLocalArtifacts
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path $PSScriptRoot -Parent

Write-Host "=== Pre-Push Privacy & Secret Audit ===" -ForegroundColor Cyan
Write-Host "Scanning: $repoRoot" -ForegroundColor Gray

$findings = New-Object System.Collections.Generic.List[string]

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
    if ($a -eq 126 -and $b -eq 255 -and $c -eq 255) { return $true } # firewall loopback upper bound
    if ($a -eq 128 -and $b -eq 0 -and $c -eq 0) { return $true }     # firewall loopback lower bound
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

$skipDirsRegex = '\\(\.git|backups|bin)(\\|$)'
$skipFilesRegex = '(\.png|\.jpg|\.jpeg|\.exe|\.tar\.gz|\.zip|\.log|\.flag|\.local\.json)$'

$allFiles = Get-ChildItem $repoRoot -Recurse -File -Force | Where-Object {
    $rel = $_.FullName.Substring($repoRoot.Length)
    $rel -notmatch $skipDirsRegex -and
    $_.FullName -ne $PSCommandPath -and
    $_.Name -notmatch $skipFilesRegex
}

foreach ($f in $allFiles) {
    $relPath = $f.FullName.Substring($repoRoot.Length + 1)
    $lines = Get-Content $f.FullName -Encoding UTF8 -ErrorAction SilentlyContinue
    if (-not $lines) { continue }

    $lineNo = 0
    foreach ($line in $lines) {
        $lineNo++

        # 1. Check non-placeholder public IPv4 (skip version strings like v1.14.5 or 1.2.3.4 in semver-like contexts)
        $ipMatches = [regex]::Matches($line, '(?<![\d.])((?:\d{1,3}\.){3}\d{1,3})(?![\d.])')
        foreach ($m in $ipMatches) {
            $ip = $m.Groups[1].Value
            # Skip known Chromium/software 4-part version strings near Chrome/Edge/Version
            if ($line -match '(Chrome|SunBrowser|Edge|version|v\d+\.)' -and $ip -match '^\d{2,3}\.0\.\d{3,4}\.\d+') { continue }
            if (-not (Test-AllowedIp $ip)) {
                $findings.Add("${relPath}:${lineNo} [PublicIP] $ip")
            }
        }

        # 2. Check non-zero UUIDs
        $uuidMatches = [regex]::Matches($line, '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b')
        foreach ($m in $uuidMatches) {
            if ($m.Value -ne "00000000-0000-0000-0000-000000000000") {
                $findings.Add("${relPath}:${lineNo} [UUID] $($m.Value)")
            }
        }

        # 3. Check hardcoded user home paths (Windows & POSIX)
        $winHomeMatches = [regex]::Matches($line, '[A-Za-z]:\\Users\\([A-Za-z0-9._-]+)')
        foreach ($m in $winHomeMatches) {
            $u = $m.Groups[1].Value
            if ($u -notin @("YourName", "YourUser", "example", "user", "USERNAME")) {
                $findings.Add("${relPath}:${lineNo} [WinHomePath] $($m.Value)")
            }
        }

        # 4. Check real email addresses
        $emailMatches = [regex]::Matches($line, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')
        foreach ($m in $emailMatches) {
            $em = $m.Value.ToLowerInvariant()
            if ($em -notmatch '@example\.(com|org|net)$' -and $em -notmatch 'users\.noreply\.github\.com$') {
                $findings.Add("${relPath}:${lineNo} [Email] $($m.Value)")
            }
        }

        # 5. Check private keys
        if ($line -match 'BEGIN (OPENSSH|RSA|EC|PRIVATE) KEY') {
            $findings.Add("${relPath}:${lineNo} [PrivateKeyHeader]")
        }

        # 6. Check extra custom blocklist terms
        foreach ($term in $ExtraTerms) {
            if (-not [string]::IsNullOrWhiteSpace($term) -and $line.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $findings.Add("${relPath}:${lineNo} [CustomTerm:$term]")
            }
        }
    }
}

# Warn if untracked/local runtime artifacts exist inside repo tree
if (-not $AllowLocalArtifacts) {
    $localHits = @(Get-ChildItem $repoRoot -Recurse -File -Force | Where-Object {
        $_.Name -match '(\.local\.json|\.log|\.flag|\.key|\.pem)$' -or $_.Name -eq 'sing-box.exe'
    })
    if ($localHits.Count -gt 0) {
        Write-Host "[INFO] 检测到本地运行时文件（已被 .gitignore 忽略，提交前可用 git status 再次确认）：" -ForegroundColor Yellow
        $localHits | ForEach-Object { Write-Host "       - $($_.FullName)" -ForegroundColor Yellow }
    }
}

if ($findings.Count -gt 0) {
    Write-Host "[FAIL] 发现 $($findings.Count) 处疑似敏感信息或未脱敏内容：" -ForegroundColor Red
    $findings | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}

Write-Host "[OK] 脱敏审计通过！扫描 $($allFiles.Count) 个仓库文件，0 敏感信息泄露。" -ForegroundColor Green
exit 0
