@echo off
rem Double-click this file to install MoneyPrinterTurbo and start the WebUI.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if errorlevel 1 pause
