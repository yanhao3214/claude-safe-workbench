param([string]$Mode = '', [string]$VaultDir = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
# PreToolUse command hook: stdin JSON; exit 2 blocks. Never echo input or paths.
# onFailure:block in settings additionally covers a missing script or timeout.
trap {
    [Console]::Error.WriteLine('[ClaudeGuard] Denied: guard validation failed.')
    exit 2
}

function Deny-GuardAction([string]$Reason) {
    [Console]::Error.WriteLine('[ClaudeGuard] Denied: ' + $Reason)
    exit 2
}

function Resolve-GuardPath([string]$Path, [string]$WorkingDirectory) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Missing path.' }
    $expanded = $Path.Replace('/', '\')
    if ($expanded -match '^~(?:\\|$)') { $expanded = $env:USERPROFILE + $expanded.Substring(1) }
    elseif ($expanded -match '^\\([A-Za-z])\\') { $expanded = $matches[1] + ':' + $expanded.Substring(2) }
    if ($expanded.StartsWith('\\') -or $expanded -match '^\\[?.]') { throw 'Network or device path.' }
    if ($expanded -match '^[A-Za-z]:(?:[^\\]|$)' -or $expanded -match '~\d') { throw 'Ambiguous path.' }
    foreach ($segment in ($expanded -split '\\')) {
        if ($segment -notin @('.', '..') -and $segment -match '[ .]$') { throw 'Ambiguous trailing path characters.' }
    }
    if (-not [IO.Path]::IsPathRooted($expanded)) { $expanded = Join-Path $WorkingDirectory $expanded }
    $full = [IO.Path]::GetFullPath($expanded).TrimEnd('\')
    if ($full.Length -lt 3 -or $full.Substring(2).Contains(':')) { throw 'Drive root or alternate data stream.' }
    $cursor = $full
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            if (((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse-point path.' }
        }
        $cursor = Split-Path -Path $cursor -Parent
    }
    return $full
}

function Test-GuardChildPath([string]$Path, [string]$Root) {
    return $Path.Equals($Root, [StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

try {
    if ($Mode -notin @('notes', 'code') -or [string]::IsNullOrWhiteSpace($VaultDir)) { throw 'Invalid guard policy arguments.' }
    $raw = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'Empty input.' }
    $request = $raw | ConvertFrom-Json -ErrorAction Stop
    if ($request -isnot [pscustomobject] -or $request.hook_event_name -cne 'PreToolUse' -or
        $request.tool_name -isnot [string] -or $request.tool_input -isnot [pscustomobject]) { throw 'Invalid PreToolUse input.' }
    $tool = $request.tool_name
    if ($tool -like 'mcp__*' -or $tool -in @('WebFetch', 'WebSearch', 'Monitor', 'Skill', 'Agent', 'Cd')) {
        Deny-GuardAction 'Network, project extension, background and directory-switch tools are disabled.'
    }
    if ($tool -in @('Bash', 'PowerShell')) {
        if ($Mode -eq 'notes') { Deny-GuardAction 'Shell tools are disabled in notes mode.' }
        $command = $request.tool_input.command
        if ($command -isnot [string] -or [string]::IsNullOrWhiteSpace($command)) { throw 'Missing shell command.' }
        $command = $command -replace '[\\`]\r?\n', ' '
        # Deliberately a conservative accident guard, not a parser or network sandbox.
        $patterns = @(
            '(?is)\bgit(?:\.exe)?\b[^;|\r\n]*\b(push|pull|fetch|clone|remote)\b',
            '(?i)(?<![a-z0-9_])(ssh|scp|sftp|wsl|docker|curl|wget|Invoke-WebRequest|Invoke-RestMethod|iwr|irm|ipconfig|netsh|nslookup|Resolve-DnsName|Get-NetAdapter|Get-NetIPAddress|Get-NetRoute|route)(?:\.exe)?(?![a-z0-9_-])',
            '(?i)api\.anthropic\.com|\.claude[^\s/\\]*|\.ssh|\.aws|\.azure|\bAppData\b|(?:^|[/\\])\.env\b',
            '(?i)HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|NO_PROXY|ANTHROPIC_BASE_URL|CLAUDE_CONFIG_DIR',
            '(?i)\breg(?:\.exe)?\s+query\b|--ext-diff\b|(?<!no-)--textconv\b|--exec-path\b|\b(core\.pager|core\.sshCommand|diff\.[^\s=]+\.(command|textconv))\s*='
        )
        foreach ($pattern in $patterns) { if ($command -match $pattern) { Deny-GuardAction 'Restricted network, host inspection or policy command.' } }
        foreach ($path in @($VaultDir, (Split-Path $PSScriptRoot -Parent))) {
            if ($command.Replace('/', '\').IndexOf($path.Replace('/', '\'), [StringComparison]::OrdinalIgnoreCase) -ge 0) { Deny-GuardAction 'Policy directory access.' }
        }
        # Never approve executors (including npm test / pytest / npx) by regex.
        @{ hookSpecificOutput = @{
            hookEventName = 'PreToolUse'
            permissionDecision = 'ask'
            permissionDecisionReason = 'Review this command and the project code it executes; this guard does not sandbox child-process networking.'
        }} | ConvertTo-Json -Depth 4 -Compress
        exit 0
    }
    if ($tool -in @('AskUserQuestion', 'TodoWrite', 'TaskCreate', 'TaskUpdate', 'TaskList', 'TaskGet', 'EnterPlanMode', 'ExitPlanMode')) { exit 0 }
    if ($tool -notin @('Read', 'Edit', 'Write', 'MultiEdit', 'Glob', 'Grep', 'NotebookEdit')) { throw 'Unreviewed tool.' }
    if ($tool -eq 'Glob') {
        $pattern = $request.tool_input.pattern
        if ($pattern -isnot [string] -or [string]::IsNullOrWhiteSpace($pattern) -or $pattern -match '(?:^[/\\~]|:|(?:^|[/\\{},])\.\.(?:[/\\{},]|$))') {
            throw 'Glob patterns must remain relative to the reviewed search path.'
        }
    }
    if ($request.cwd -isnot [string] -or $request.cwd -notmatch '^(?:[A-Za-z]:[\\/]|/[A-Za-z]/)') { throw 'Invalid cwd.' }
    $working = Resolve-GuardPath -Path $request.cwd -WorkingDirectory $request.cwd
    $property = if ($tool -in @('Glob', 'Grep')) { 'path' } elseif ($tool -eq 'NotebookEdit') { 'notebook_path' } else { 'file_path' }
    $value = $request.tool_input.PSObject.Properties[$property]
    if ($null -eq $value -and $tool -in @('Glob', 'Grep')) { $requested = $working }
    elseif ($null -eq $value -or $value.Value -isnot [string]) { throw 'Missing tool path.' }
    else { $requested = $value.Value }
    $full = Resolve-GuardPath -Path $requested -WorkingDirectory $working
    if (-not (Test-GuardChildPath $full $working)) { Deny-GuardAction 'File access outside the current workspace.' }
    $vault = Resolve-GuardPath -Path $VaultDir -WorkingDirectory $working
    foreach ($root in @((Join-Path $env:USERPROFILE 'AppData'), $env:SystemRoot, $env:ProgramData)) {
        if ($root -and (Test-GuardChildPath $full $root)) { Deny-GuardAction 'Sensitive system directory.' }
    }
    if ((Test-GuardChildPath $full $vault) -or $full -match '(?i)(?:^|\\)(\.claude[^\\]*|\.ssh|\.aws|\.azure)(?:\\|$)|(?:^|\\)\.(mcp\.json|env(?:\.[^\\]*)?)$') {
        Deny-GuardAction 'Sensitive directory or project policy file.'
    }
    # No JSON allow verdict: ordinary Claude permissions remain in effect.
    exit 0
} catch {
    [Console]::Error.WriteLine('[ClaudeGuard] Denied: guard validation failed.')
    exit 2
}
