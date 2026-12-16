@echo off
rem Sleepify acil geri yukleme: arayuz acilmasa bile her seyi eski haline getirir.
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Engine\Sleep_Mode_3_0.ps1" -Restore
pause
