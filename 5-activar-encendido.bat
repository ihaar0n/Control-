@echo off
chcp 65001 >nul
cd /d "%~dp0"
title control · Encender el PC desde el movil
echo.
echo   Preparo Windows para que el movil pueda ENCENDER el PC.
echo   Windows pedira permiso de administrador: pulsa Si.
echo.
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0activar-encendido.ps1\"'"
echo   Hecho. Resultado en salida\encendido.txt
timeout /t 5 >nul
