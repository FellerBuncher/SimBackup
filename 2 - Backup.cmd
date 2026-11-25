@echo off
rem Creates Backups\SimBackup_<PC>_<date>.zip next to this file.
rem Extra options, e.g.:  "2 - Backup.cmd" -Destination D:\SimBackups -Lean -KeepLast 5
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0SimBackup.ps1" -Mode Backup %*
echo.
pause
