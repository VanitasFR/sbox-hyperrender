@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install_all_windows.ps1" %*
pause
