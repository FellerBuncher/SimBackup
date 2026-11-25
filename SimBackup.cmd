@echo off
rem Opens the SimBackup window.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0SimBackup-GUI.ps1"
