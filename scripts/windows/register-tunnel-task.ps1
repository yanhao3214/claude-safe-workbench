$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "tunnel-lib.ps1")

$cfg = Get-WorkbenchConfig
$vbsPath = Join-Path $PSScriptRoot "start-tunnel-silent.vbs"
if (-not (Test-Path $vbsPath)) {
    throw "未找到守护脚本: $vbsPath"
}

$wscriptExe = Join-Path $env:SystemRoot "System32\wscript.exe"
$action = New-ScheduledTaskAction -Execute $wscriptExe -Argument "`"$vbsPath`"" -WorkingDirectory $cfg.TunnelDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)

Register-ScheduledTask `
    -TaskName $cfg.ScheduledTaskName `
    -Action $action `
    -Trigger $trigger `
    -Settings $settings `
    -Description "Claude Safe Workbench isolated sing-box silent watchdog daemon" `
    -Force | Out-Null

Start-ScheduledTask -TaskName $cfg.ScheduledTaskName
Start-Sleep -Seconds 2
$taskInfo = Get-ScheduledTask -TaskName $cfg.ScheduledTaskName
Write-Host "[OK] 计划任务 '$($cfg.ScheduledTaskName)' 已注册并启动，当前状态: $($taskInfo.State)" -ForegroundColor Green
