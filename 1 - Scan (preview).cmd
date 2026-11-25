@echo off
rem Shows what SimBackup would back up. Changes nothing.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0SimBackup.ps1" -Mode Scan %*
echo.
pause
