@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rollback-firewall-killswitch.ps1"
pause
