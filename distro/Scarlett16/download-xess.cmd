@echo off
rem EN: downloads Intel XeSS 3.0.2 to engine\xess (needs internet). PL: pobiera Intel XeSS 3.0.2 do engine\xess (potrzebny internet).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\download-xess.ps1"
pause
