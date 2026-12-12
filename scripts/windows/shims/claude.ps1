# Every invocation enters the shared guard, including a shell started with -NoProfile.
& (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\start-claude-cli.ps1') @args
exit $LASTEXITCODE
