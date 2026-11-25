@echo off
rem Restores a SimBackup zip onto this PC (asks which zip, shows the plan, asks before changing anything).
rem Extra options, e.g.:  "3 - Restore.cmd" -DryRun     or     -Only DCS,StreamDeck     or     -IncludeProgramFiles
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0SimBackup.ps1" -Mode Restore %*
echo.
pause
