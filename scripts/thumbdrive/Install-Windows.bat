@echo off
title Install Moli Beans
cd /d "%~dp0"
powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\Install-Windows.ps1"
if errorlevel 1 (
  echo.
  echo Install did not finish. The message above says why.
  pause
)
