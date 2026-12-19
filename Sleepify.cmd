@echo off
rem Sleepify baslatici. Yonetici izni istenir (UAC), sonra arayuz acilir.
start "" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0Sleepify.ps1"
exit /b
