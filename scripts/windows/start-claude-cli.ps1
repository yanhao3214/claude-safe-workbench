# Deliberately no param block: native -p/-v/-c/-d/-r must never bind to PowerShell parameters.
$ErrorActionPreference = 'Stop'
try {
    . (Join-Path $PSScriptRoot 'tunnel-lib.ps1')
    $invocation = ConvertTo-IsolatedClaudeInvocation -Arguments $args
    if ($invocation.PromptWorkspace) {
        $workspace = Read-Host 'Enter the full path of the dedicated project directory'
        if ([string]::IsNullOrWhiteSpace($workspace)) { throw 'No workspace selected.' }
        Set-Location -LiteralPath $workspace -ErrorAction Stop
    }
    Invoke-IsolatedClaudeCli -ClaudeArgs $invocation.ClaudeArgs -VaultDir $invocation.VaultDir -ProxyUrl $invocation.ProxyUrl -ExpectedIp $invocation.ExpectedIp -ValidateOnly:$invocation.ValidateOnly
    exit $global:LASTEXITCODE
} catch {
    [Console]::Error.WriteLine("[ClaudeGuard] REFUSED: $($_.Exception.Message)")
    exit 1
}
