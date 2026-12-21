@echo off
rem Xbox indirmesi gorunmuyorsa: indirme surerken calistir, masaustundeki sleepify_xbox_tani.txt dosyasini paylas.
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Xbox_Tani.ps1"
