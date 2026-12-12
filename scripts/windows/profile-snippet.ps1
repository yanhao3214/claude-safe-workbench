# Append to both Windows PowerShell and PowerShell 7 profiles.
# Replace REPO_ROOT_PATH with the local clone path; do not publish the edited profile.
# Wrapper options use their complete names and precede native CLI options.
# >>> Claude Safe Workbench Guard >>>
function claude {
    # No param block: preserve native short options and avoid common-parameter binding.
    $library = 'REPO_ROOT_PATH\scripts\windows\tunnel-lib.ps1'
    try {
        if (-not (Test-Path -LiteralPath $library -PathType Leaf)) { throw 'Guard library is missing.' }
        . $library
        $invocation = ConvertTo-IsolatedClaudeInvocation -Arguments $args
        if ($invocation.PromptWorkspace) {
            $workspace = Read-Host 'Enter the full path of the dedicated project directory'
            if ([string]::IsNullOrWhiteSpace($workspace)) { throw 'No workspace selected.' }
            Set-Location -LiteralPath $workspace -ErrorAction Stop
        }
        Invoke-IsolatedClaudeCli -ClaudeArgs $invocation.ClaudeArgs -VaultDir $invocation.VaultDir -ProxyUrl $invocation.ProxyUrl -ExpectedIp $invocation.ExpectedIp -ValidateOnly:$invocation.ValidateOnly
    } catch {
        [Console]::Error.WriteLine("[ClaudeGuard] REFUSED: $($_.Exception.Message)")
        $global:LASTEXITCODE = 1
    }
}
# A profile alone cannot cover CMD, Git Bash or -NoProfile.
# Put scripts\windows\shims first on PATH and configure claudeExePath in env.local.json.
# <<< Claude Safe Workbench Guard <<<
