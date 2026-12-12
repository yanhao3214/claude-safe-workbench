param([string]$PowerShellExe = '')
$ErrorActionPreference = 'Stop'
if (-not $PowerShellExe) { $PowerShellExe = (Get-Process -Id $PID).Path }
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('WorkbenchGuardTests-' + [guid]::NewGuid().ToString('N'))
$vault = Join-Path $tempRoot 'vault with spaces'
$workspace = Join-Path $tempRoot 'workspace'
$null = New-Item -ItemType Directory -Path $workspace -Force
$hook = Join-Path $repo 'scripts\windows\hooks\guard-command.ps1'
$switcher = Join-Path $repo 'scripts\windows\switch-claude-mode.ps1'
$script:Checks = 0

function Assert-Test([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Checks++
}

function Invoke-TestProcess([string]$Script, [string]$Arguments, [string]$InputJson = '') {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $PowerShellExe
    $start.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $Script + '" ' + $Arguments
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    # Fixture policy files contain rendered paths and must stay outside the repository.
    # A synthetic home lets this offline fixture run beneath the host temp directory.
    $start.EnvironmentVariables['USERPROFILE'] = Join-Path $tempRoot 'profile'
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    try {
        $null = $process.Start()
        $process.StandardInput.Write($InputJson)
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout; Error = $stderr }
    } finally { $process.Dispose() }
}

function Invoke-TestHook([string]$Mode, [string]$Tool, [hashtable]$ToolInput) {
    $json = @{ hook_event_name = 'PreToolUse'; cwd = $workspace; tool_name = $Tool; tool_input = $ToolInput } | ConvertTo-Json -Depth 8 -Compress
    return Invoke-TestProcess $hook ('-Mode ' + $Mode + ' -VaultDir "' + $vault + '"') $json
}

try {
    $result = Invoke-TestProcess $switcher ('-Mode notes -VaultDir "' + $vault + '" -ProxyUrl http://127.0.0.1:10890 -Timezone America/Los_Angeles')
    Assert-Test ($result.ExitCode -eq 0) ('Initial notes switch failed: ' + $result.Error)
    . (Join-Path $repo 'scripts\windows\claude-policy.ps1')
    $cfg = [pscustomobject]@{ ClaudeVaultDir = $vault; TunnelProxyUrl = 'http://127.0.0.1:10890'; TargetTimezone = 'America/Los_Angeles' }
    $settings = Assert-IsolatedClaudePolicy -Cfg $cfg
    Assert-Test ($settings.permissions.defaultMode -ceq 'acceptEdits') 'Notes mode did not use acceptEdits.'
    Assert-Test (($settings.permissions.deny -contains 'Bash') -and ($settings.permissions.deny -contains 'PowerShell')) 'Notes shell deny rules missing.'
    Assert-Test ($settings.hooks.PreToolUse[0].hooks[0].onFailure -ceq 'block') 'Hook errors must block.'
    Assert-Test ($settings.hooks.PreToolUse[0].hooks[0].command -notmatch 'VAULT_DIR_PATH|POWERSHELL_EXE_PATH') 'Hook placeholders were not rendered.'
    $result = Invoke-TestHook 'notes' 'Read' @{ file_path = 'notes.md' }
    Assert-Test ($result.ExitCode -eq 0 -and -not $result.Output) ('Notes read should defer to ordinary permissions. Exit: ' + $result.ExitCode + '; stderr: ' + $result.Error)
    $result = Invoke-TestHook 'notes' 'Write' @{ file_path = 'new-note.md'; content = 'example' }
    Assert-Test ($result.ExitCode -eq 0) 'Notes write should be admitted inside workspace.'
    $result = Invoke-TestHook 'notes' 'Glob' @{ pattern = '**/*.md' }
    Assert-Test ($result.ExitCode -eq 0) 'Relative Glob inside the workspace should be admitted.'
    $result = Invoke-TestHook 'notes' 'Grep' @{ path = '.'; pattern = 'example' }
    Assert-Test ($result.ExitCode -eq 0) 'A current-directory Grep should be admitted.'
    foreach ($pattern in @('../**/*', '/c/**', 'C:/**', '{../outside,local}/**', '~/**')) {
        $result = Invoke-TestHook 'notes' 'Glob' @{ pattern = $pattern }
        Assert-Test ($result.ExitCode -eq 2) 'Glob traversal must fail closed.'
    }
    $result = Invoke-TestHook 'notes' 'Bash' @{ command = 'npm test' }
    Assert-Test ($result.ExitCode -eq 2) 'Notes Bash must be denied.'
    $result = Invoke-TestHook 'notes' 'PowerShell' @{ command = 'Get-ChildItem' }
    Assert-Test ($result.ExitCode -eq 2) 'Notes PowerShell must be denied.'
    foreach ($path in @('..\outside.txt', '~/.ssh/id_example', '.claude/settings.json', '.env', '\\example.invalid\share\file', 'note.md:stream', 'folder.\note.md')) {
        $result = Invoke-TestHook 'notes' 'Read' @{ file_path = $path }
        Assert-Test ($result.ExitCode -eq 2) 'Sensitive or ambiguous file path was admitted.'
    }
    $result = Invoke-TestProcess $hook ('-Mode notes -VaultDir "' + $vault + '"') '{invalid'
    Assert-Test ($result.ExitCode -eq 2) 'Malformed JSON must fail closed.'
    $result = Invoke-TestProcess $hook ('-Mode invalid -VaultDir "' + $vault + '"') '{}'
    Assert-Test ($result.ExitCode -eq 2) 'Invalid hook mode must fail closed.'
    $result = Invoke-TestProcess $hook ('-Mode notes -VaultDir "' + $vault + '"') '{"hook_event_name":"PostToolUse","tool_name":"Read","tool_input":{}}'
    Assert-Test ($result.ExitCode -eq 2) 'Unexpected event must fail closed.'
    $result = Invoke-TestHook 'notes' 'Read' @{}
    Assert-Test ($result.ExitCode -eq 2) 'Missing file_path must fail closed.'
    $result = Invoke-TestHook 'notes' 'mcp__example__tool' @{}
    Assert-Test ($result.ExitCode -eq 2) 'MCP tools must be denied.'
    $result = Invoke-TestHook 'notes' 'UnreviewedTool' @{}
    Assert-Test ($result.ExitCode -eq 2) 'Unknown tools must fail closed.'
    $result = Invoke-TestProcess $switcher ('-Mode code -VaultDir "' + $vault + '"')
    Assert-Test ($result.ExitCode -eq 0) ('Code switch failed: ' + $result.Error)
    $settings = Assert-IsolatedClaudePolicy -Cfg $cfg
    Assert-Test ($settings.env.HTTP_PROXY -ceq $cfg.TunnelProxyUrl -and $settings.env.TZ -ceq $cfg.TargetTimezone) 'Switch changed existing network fields.'
    Assert-Test (@($settings.permissions.allow).Count -eq 0) 'No global command execution allow rules are permitted.'
    foreach ($command in @('npm test', 'pytest', 'npx example', 'Get-ChildItem')) {
        $result = Invoke-TestHook 'code' 'PowerShell' @{ command = $command }
        $output = $result.Output | ConvertFrom-Json
        Assert-Test ($result.ExitCode -eq 0 -and $output.hookSpecificOutput.hookEventName -ceq 'PreToolUse' -and $output.hookSpecificOutput.permissionDecision -ceq 'ask') 'Code execution must request review using the PreToolUse schema.'
    }
    foreach ($command in @('git -C . fetch origin', 'ssh example.invalid', 'wsl echo example', 'docker version', 'curl https://example.com', 'iwr https://example.com', 'ipconfig', 'netsh interface show interface', "echo safe`ncurl https://example.com")) {
        $result = Invoke-TestHook 'code' 'Bash' @{ command = $command }
        Assert-Test ($result.ExitCode -eq 2) 'Restricted shell command was admitted.'
    }
    $settingsPath = Join-Path $vault 'settings.json'
    $before = (Get-FileHash -LiteralPath $settingsPath).Hash
    $originalSettings = [IO.File]::ReadAllBytes($settingsPath)
    $settings.permissions.allow = @('Bash(npm test)')
    [IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 30))
    $denied = $false
    try { $null = Assert-IsolatedClaudePolicy -Cfg $cfg } catch { $denied = $true }
    Assert-Test $denied 'Unexpected policy allow rule was not detected.'
    [IO.File]::WriteAllBytes($settingsPath, $originalSettings)
    $installedHook = Join-Path $vault 'hooks\guard-command.ps1'
    $originalHook = [IO.File]::ReadAllBytes($installedHook)
    [IO.File]::AppendAllText($installedHook, "`n# altered")
    $denied = $false
    try { $null = Assert-IsolatedClaudePolicy -Cfg $cfg } catch { $denied = $true }
    Assert-Test $denied 'Changed hook was not detected.'
    [IO.File]::WriteAllBytes($installedHook, $originalHook)
    Assert-Test (@(Get-ChildItem -LiteralPath (Join-Path $vault 'backups') -Recurse -Filter 'settings.json').Count -ge 1) 'Previous policy was not backed up.'
    $result = Invoke-TestProcess $switcher ('-Mode invalid -VaultDir "' + $vault + '"')
    Assert-Test ($result.ExitCode -ne 0 -and (Get-FileHash -LiteralPath $settingsPath).Hash -eq $before) 'Invalid switch mode modified policy.'
    $result = Invoke-TestProcess $switcher ('-Mode notes -VaultDir "' + $vault + '" -ProxyUrl http://203.0.113.10:10890')
    Assert-Test ($result.ExitCode -ne 0 -and (Get-FileHash -LiteralPath $settingsPath).Hash -eq $before) 'Invalid proxy modified policy.'
    [IO.File]::WriteAllText($settingsPath, '{invalid')
    $result = Invoke-TestProcess $switcher ('-Mode notes -VaultDir "' + $vault + '"')
    Assert-Test ($result.ExitCode -ne 0 -and [IO.File]::ReadAllText($settingsPath) -eq '{invalid') 'Malformed existing settings were overwritten.'
    Write-Output "[OK] $script:Checks offline mode/hook checks passed."
} finally {
    $resolved = [IO.Path]::GetFullPath($tempRoot)
    $parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if ($resolved.StartsWith($parent, [StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($resolved) -like 'WorkbenchGuardTests-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
