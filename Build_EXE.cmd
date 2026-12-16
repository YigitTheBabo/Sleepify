@echo off
rem Sleepify.exe dosyasini olusturur (bir kez calistirman yeterli).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build_EXE.ps1"
echo.
pause
