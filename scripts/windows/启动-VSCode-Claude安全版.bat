@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-vscode-claude.ps1" -PromptWorkspace
set result=%ERRORLEVEL%
if not %result%==0 pause
exit /b %result%
