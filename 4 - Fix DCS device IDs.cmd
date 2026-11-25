@echo off
rem Re-maps DCS controller binding files to the device IDs of this PC.
rem Run after: controllers plugged in, DCS started once to the main menu and closed.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0SimBackup.ps1" -Mode FixGuids %*
echo.
pause
