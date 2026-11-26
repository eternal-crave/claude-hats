@echo off
rem Double-click to remove an extra Claude account (its sessions are kept).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" %*
echo.
pause
