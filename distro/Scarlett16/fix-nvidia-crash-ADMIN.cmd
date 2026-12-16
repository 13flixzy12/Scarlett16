@echo off
chcp 65001 >nul
rem EN: fixes the 0x887A0005 crash (device removed) on 6-10 GB NVIDIA cards: NVIDIA shader heap at 1024 MiB. Run once as administrator.
rem PL: naprawia crash 0x887A0005 (utrata urządzenia) na kartach NVIDIA 6-10 GB: heap shaderów 1024 MiB. Uruchom RAZ jako administrator.
net session >nul 2>&1
if errorlevel 1 (
    echo Right click this file and pick "Run as administrator".
    echo Kliknij ten plik prawym przyciskiem i wybierz "Uruchom jako administrator".
    pause
    exit /b 1
)
"%~dp0engine\larp.exe" nvprofile 2>nul
if errorlevel 3 (
    echo Not an NVIDIA card: nothing to do. / To nie jest karta NVIDIA: nic do zrobienia.
) else if errorlevel 1 (
    echo It did not work: run as administrator. / Nie udało się: uruchom jako administrator.
) else (
    echo Done: shader heap at 1024 MiB. Open scarlett16.cmd. / Gotowe: heap shaderów 1024 MiB. Otwórz scarlett16.cmd.
)
pause
