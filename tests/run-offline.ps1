$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$shell = (Get-Process -Id $PID).Path
$scripts = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'scripts'), $PSScriptRoot -Filter '*.ps1' -Recurse -File)
foreach ($script in $scripts) {
    $tokens = $null
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "PowerShell parse failed: $($script.Name): $($errors.Message -join '; ')" }
}
Write-Host "[PASS] PowerShell $($PSVersionTable.PSVersion): parsed $($scripts.Count) scripts."
$testRoots = @($PSScriptRoot, (Join-Path $repoRoot 'scripts\windows\tests'))
foreach ($test in @(Get-ChildItem -LiteralPath $testRoots -Filter 'test-*.ps1' -Recurse -File | Sort-Object FullName)) {
    & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $test.FullName
    if ($LASTEXITCODE -ne 0) { throw "Offline test failed: $($test.Name) (exit $LASTEXITCODE)." }
}
& python (Join-Path $PSScriptRoot 'test-nftables-template.py')
if ($LASTEXITCODE -ne 0) { throw 'Gateway ordering regression failed.' }
Write-Host '[PASS] Offline suite complete. Live firewall and VM network acceptance are separate.'
