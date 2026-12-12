$ErrorActionPreference = 'Stop'
$windowsDir = Split-Path $PSScriptRoot -Parent
. (Join-Path $windowsDir 'cli-guard.ps1')
$script:Checks = 0
function Assert-True { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw $Message }; $script:Checks++ }
function Assert-Throws { param([scriptblock]$Action,[string]$Message) $threw=$false; try { & $Action } catch { $threw=$true }; Assert-True $threw $Message }
function Assert-Arguments {
    param($Actual,[string[]]$Expected,[string]$Message)
    Assert-True ((@($Actual) | ConvertTo-Json -Compress) -ceq (@($Expected) | ConvertTo-Json -Compress)) $Message
}
foreach ($native in @('-p','-v','-c','-d','-r','--version','-Debug','-Verbose')) {
    $parsed = ConvertTo-IsolatedClaudeInvocation -Arguments @($native)
    Assert-Arguments $parsed.ClaudeArgs @($native) "Native argument must not bind to a wrapper: $native"
}
$nativeArgs = @('-p','a prompt with spaces','-v','-c','-d','-r','--version','-Debug')
$wrappedArgs = @('-VaultDir','C:\example\vault','-ProxyUrl','http://127.0.0.1:10890','-ExpectedIp','203.0.113.10','-ValidateOnly') + $nativeArgs
$parsed = ConvertTo-IsolatedClaudeInvocation -Arguments $wrappedArgs
Assert-Arguments $parsed.ClaudeArgs $nativeArgs 'Wrapper removal must preserve all native arguments and order.'
Assert-True ($parsed.VaultDir -eq 'C:\example\vault' -and $parsed.ProxyUrl -eq 'http://127.0.0.1:10890' -and $parsed.ExpectedIp -eq '203.0.113.10' -and $parsed.ValidateOnly) 'Exact wrapper names must be parsed.'
Assert-True (ConvertTo-IsolatedClaudeInvocation -Arguments @('-PromptWorkspace')).PromptWorkspace 'The batch-only workspace prompt flag must be parsed.'
Assert-Arguments (ConvertTo-IsolatedClaudeInvocation -Arguments @('-p','-VaultDir')).ClaudeArgs @('-p','-VaultDir') 'A native prompt value must not become a wrapper option.'
Assert-Arguments (ConvertTo-IsolatedClaudeInvocation -Arguments @('--','-VaultDir')).ClaudeArgs @('--','-VaultDir') 'Native argument separators must be preserved.'
Assert-Throws { ConvertTo-IsolatedClaudeInvocation -Arguments @('-VaultDir') } 'Missing wrapper values must fail.'
Assert-Throws { ConvertTo-IsolatedClaudeInvocation -Arguments @('-ProxyUrl','-p') } 'Native flags must not be swallowed as missing wrapper values.'
Assert-Throws { ConvertTo-IsolatedClaudeInvocation -Arguments @('-ValidateOnly','-ValidateOnly') } 'Duplicate wrapper options must fail.'
foreach ($argument in @('-w','-w=branch','-wbranch','--worktree')) {
    Assert-Throws { Assert-IsolatedClaudeArguments -ClaudeArgs @($argument) } 'Native worktree aliases must not bypass workspace checks.'
}

# Exercise the actual script and profile entry points against a local capture stub.
# The production gate is not invoked, and no local config, account or network is used.
$fixtureRoot = Join-Path $env:TEMP ('workbench-argument-tests-' + [Guid]::NewGuid().ToString('N'))
$fixtureWindows = Join-Path $fixtureRoot 'scripts\windows'
[IO.Directory]::CreateDirectory($fixtureWindows) | Out-Null
try {
    $mockLibrary = (Get-Content -LiteralPath (Join-Path $windowsDir 'cli-guard.ps1') -Raw -Encoding UTF8) + @'

function Invoke-IsolatedClaudeCli {
    param([string[]]$ClaudeArgs,[string]$VaultDir,[string]$ProxyUrl,[string]$ExpectedIp,[switch]$ValidateOnly)
    [pscustomobject]@{ClaudeArgs=@($ClaudeArgs);VaultDir=$VaultDir;ProxyUrl=$ProxyUrl;ExpectedIp=$ExpectedIp;ValidateOnly=[bool]$ValidateOnly} | ConvertTo-Json -Compress
    $global:LASTEXITCODE=0
}
'@
    [IO.File]::WriteAllText((Join-Path $fixtureWindows 'tunnel-lib.ps1'),$mockLibrary,[Text.UTF8Encoding]::new($true))
    $fixtureLauncher = Join-Path $fixtureWindows 'start-claude-cli.ps1'
    Copy-Item -LiteralPath (Join-Path $windowsDir 'start-claude-cli.ps1') -Destination $fixtureLauncher
    $shellPath = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    foreach ($case in @(@{InputArgs=$nativeArgs;Wrapped=$false},@{InputArgs=$wrappedArgs;Wrapped=$true})) {
        $argumentList = $case.InputArgs
        $output = & $shellPath -NoLogo -NoProfile -ExecutionPolicy Bypass -File $fixtureLauncher @argumentList
        Assert-True ($LASTEXITCODE -eq 0) 'The actual launcher must accept native short arguments.'
        $captured = $output | ConvertFrom-Json
        Assert-Arguments $captured.ClaudeArgs $nativeArgs 'The actual launcher must forward native short arguments unchanged.'
        Assert-True ($captured.ValidateOnly -eq $case.Wrapped) 'The actual launcher must only consume the exact ValidateOnly flag.'
    }
    $profileText = (Get-Content -LiteralPath (Join-Path $windowsDir 'profile-snippet.ps1') -Raw -Encoding UTF8).Replace('REPO_ROOT_PATH',$fixtureRoot.Replace("'","''"))
    $profilePath = Join-Path $fixtureRoot 'profile.ps1'
    [IO.File]::WriteAllText($profilePath,$profileText,[Text.UTF8Encoding]::new($true))
    . $profilePath
    foreach ($case in @(@{InputArgs=$nativeArgs;Wrapped=$false},@{InputArgs=$wrappedArgs;Wrapped=$true})) {
        $argumentList = $case.InputArgs
        $captured = (claude @argumentList) | ConvertFrom-Json
        Assert-Arguments $captured.ClaudeArgs $nativeArgs 'The actual profile function must forward native short arguments unchanged.'
        Assert-True ($captured.ValidateOnly -eq $case.Wrapped) 'The profile must only consume the exact ValidateOnly flag.'
    }
} finally {
    $resolved = [IO.Path]::GetFullPath($fixtureRoot)
    $tempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($resolved) -notlike 'workbench-argument-tests-*') { throw 'Unsafe test cleanup path.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
Write-Host "PASS: $script:Checks CLI argument assertions (Simulated), including actual script/profile forwarding."
