@echo off
rem Tek dosyalik Sleepify.exe olusturur (bir kez calistirman yeterli).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build_EXE.ps1"
echo.
pause
