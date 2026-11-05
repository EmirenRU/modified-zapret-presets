@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Test-Lab.ps1" -Mode Benchmark -Services GFL2_HAOPLAY
pause
