@echo off
chcp 65001 >nul
cd /d "%~dp0"
title control · Probar todo
echo   Probando todas las funciones de control...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0probar.ps1"
echo   Listo. Resultado en salida\prueba.txt
timeout /t 4 >nul
