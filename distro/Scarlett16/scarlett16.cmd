@echo off
chcp 65001 >nul
title Scarlett16
rem Scarlett16: the menu (the first start opens the setup). -Play goes straight into the game.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\scarlett16.ps1" %*
if %errorlevel% neq 0 pause
