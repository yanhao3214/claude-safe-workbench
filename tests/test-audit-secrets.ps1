param([string]$Shell = (Get-Process -Id $PID).Path)
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\audit-secrets.ps1'
$tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixture = Join-Path $tempBase ('workbench-audit-' + [guid]::NewGuid().ToString('N'))
$termsFile = $fixture + '-terms.json'
$utf8 = New-Object Text.UTF8Encoding($true)
$passed = 0
function Write-Fixture([string]$Relative, [string]$Content) {
    [IO.File]::WriteAllText((Join-Path $fixture $Relative), $Content, $utf8)
}
function Assert-Audit([int]$Expected, [string]$Label, [string[]]$Extra = @()) {
    $output = @(& $Shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixture 'scripts\audit-secrets.ps1') @Extra 2>&1)
    if ($LASTEXITCODE -ne $Expected) { throw "Audit case failed: $Label (expected $Expected, actual $LASTEXITCODE)." }
    $script:passed++
}
try {
    New-Item -ItemType Directory -Path (Join-Path $fixture 'scripts') -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination (Join-Path $fixture 'scripts\audit-secrets.ps1')
    & git -C $fixture init --quiet
    if ($LASTEXITCODE) { throw 'Fixture git init failed.' }
    Write-Fixture 'example.txt' '203.0.113.10 example@example.com 2001:db8::1 %USERPROFILE%\.claude-isolated'
    & git -C $fixture add -- .
    if ($LASTEXITCODE) { throw 'Fixture git add failed.' }
    Assert-Audit 0 'placeholders and auditor itself'

    # Synthetic fixtures are assembled so the test source remains publishable.
    $publicIp = @(23, 45, 67, 89) -join '.'
    Write-Fixture 'example.txt' $publicIp
    & git -C $fixture add -- example.txt
    if ($LASTEXITCODE) { throw 'Fixture staging failed.' }
    Write-Fixture 'example.txt' '203.0.113.10'
    Assert-Audit 1 'secret exists only in index'
    & git -C $fixture add -- example.txt
    Assert-Audit 0 'restaged placeholder'

    foreach ($address in @((@(128, 0, 0, 10) -join '.'), (@(126, 255, 255, 10) -join '.'))) {
        Write-Fixture 'example.txt' $address
        Assert-Audit 1 'nearby addresses are not firewall boundary placeholders'
    }
    Write-Fixture 'example.txt' ('version ' + (@(23, 0, 123, 45) -join '.'))
    Assert-Audit 1 'version text must not hide a public address'

    Write-Fixture 'example.txt' ('C:' + '\\Users\\' + 'PrivateFixture' + '\\notes')
    Assert-Audit 1 'JSON escaped home path'
    Write-Fixture 'example.txt' ('2001:' + '4860:' + 'abcd:' + ':1234')
    Assert-Audit 1 'public IPv6'
    Write-Fixture 'example.txt' ('::ffff:' + $publicIp)
    Assert-Audit 1 'IPv4 mapped public IPv6'
    Write-Fixture 'example.txt' ('{"public_key":"' + ('Q' * 43) + '"}')
    Assert-Audit 1 'non-placeholder key'
    Write-Fixture 'example.txt' 'private.fixture.invalid'
    Assert-Audit 1 'private terms' @('-ExtraTerms', 'private.fixture.invalid')
    [IO.File]::WriteAllText($termsFile, '["private.fixture.invalid"]', $utf8)
    Assert-Audit 1 'single-element private terms file' @('-PrivateTermsFile', $termsFile)
    [IO.File]::WriteAllText($termsFile, '["unused.fixture.invalid"]', $utf8)
    Assert-Audit 0 'single-element nonmatching terms file' @('-PrivateTermsFile', $termsFile)
    Write-Fixture 'example.txt' '203.0.113.10'
    Write-Fixture 'private.fixture.invalid_notes.txt' 'safe text'
    Assert-Audit 1 'sensitive filename' @('-ExtraTerms', 'private.fixture.invalid')
    Remove-Item -LiteralPath (Join-Path $fixture 'private.fixture.invalid_notes.txt')
    $savedUsername = $env:USERNAME
    try {
        $env:USERNAME = 'PrivateAuditUser'
        Write-Fixture 'example.txt' ($env:USERNAME + '_notes')
        Assert-Audit 1 'underscore-separated local identifier'
    } finally { $env:USERNAME = $savedUsername }
    Write-Fixture 'example.txt' '203.0.113.10'
    $auditPath = Join-Path $fixture 'scripts\audit-secrets.ps1'
    [IO.File]::AppendAllText($auditPath, "`n# $publicIp`n", $utf8)
    Assert-Audit 1 'auditor source is scanned'
    Write-Host "[PASS] Privacy audit: $passed offline cases."
} finally {
    $resolved = [IO.Path]::GetFullPath($fixture)
    if ($resolved.StartsWith($tempBase, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolved).StartsWith('workbench-audit-') -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
    if ((Test-Path -LiteralPath $termsFile) -and [IO.Path]::GetFullPath($termsFile).StartsWith($tempBase, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $termsFile -Force
    }
}
