@echo off
rem Telefon sunucusu baslamiyorsa bunu calistir: hatalari ekranda gosterir. Kapatmak icin Ctrl+C.
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Sleepify_Server.ps1"
echo.
echo Sunucu durdu. Kayit dosyasi: %ProgramData%\Sleepify\server.log
if exist "%ProgramData%\Sleepify\server.log" type "%ProgramData%\Sleepify\server.log"
pause
