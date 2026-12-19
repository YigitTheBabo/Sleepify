@echo off
rem Sleepify acilmazsa bunu calistir: hatayi ekranda gosterir.
net session >nul 2>&1
if errorlevel 1 (
    echo Yonetici izni isteniyor...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
echo Surum bilgisi:
powershell -NoProfile -Command "$PSVersionTable.PSVersion.ToString(); [Environment]::OSVersion.VersionString"
echo.
echo Sleepify baslatiliyor, hata olursa asagida gorunur...
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Sleepify.ps1"
echo.
echo Cikis kodu: %errorlevel%
if exist "%TEMP%\Sleepify_hata.log" (echo --- Hata kaydi --- & type "%TEMP%\Sleepify_hata.log")
pause
