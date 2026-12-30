@echo off
cd /d "%~dp0"
powershell -NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0windows\Install-Windows.ps1"
if errorlevel 1 exit /b 1
