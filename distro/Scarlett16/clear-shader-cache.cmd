@echo off
rem EN: deletes the video driver's shader cache (it can grow past 50 GB). Close the game first.
rem PL: kasuje cache shaderów sterownika (może urosnąć ponad 50 GB). Najpierw zamknij grę.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\clear-shader-cache.ps1"
pause
