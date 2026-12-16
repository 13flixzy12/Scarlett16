@echo off
chcp 65001 >nul
title Scarlett16 setup
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\scarlett16.ps1" -Setup %*
