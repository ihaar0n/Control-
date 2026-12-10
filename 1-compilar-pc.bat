@echo off
chcp 65001 >nul
setlocal EnableExtensions
title control · Programa del PC
cd /d "%~dp0"
set "OUT=%~dp0salida"
set "DEST=%LOCALAPPDATA%\Programs\control"
if not exist "%OUT%" mkdir "%OUT%"
del /q "%OUT%\pc-*.txt" 2>nul

echo.
echo   ==============================================
echo      CONTROL  ·  crear el programa del PC
echo   ==============================================
echo.
echo   [1/4] Cerrando control si estaba abierto...
taskkill /im control.exe /f >nul 2>&1

echo   [2/4] Compilando (la primera vez descarga paquetes)...
dotnet publish pc\Control.csproj -c Release -r win-x64 --self-contained false -p:PublishSingleFile=true -p:DebugType=none -o "%OUT%\pc" > "%OUT%\pc-build.txt" 2>&1
if errorlevel 1 (
    echo FALLO> "%OUT%\pc-fin.txt"
    echo.
    echo   Error al compilar. Detalles en salida\pc-build.txt
    echo   Avisa a Claude: ya puede leer el error.
    goto :fin
)

echo   [3/4] Instalando en %DEST% ...
if not exist "%DEST%" mkdir "%DEST%"
xcopy /y /e /q "%OUT%\pc\*" "%DEST%\" >nul
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Programs')+'\control.lnk');$s.TargetPath='%DEST%\control.exe';$s.WorkingDirectory='%DEST%';$s.Description='Mando del PC desde el movil';$s.Save()" >nul 2>&1

echo   [4/4] Permiso del firewall para el Wi-Fi de casa (Windows pedira confirmacion)...
netsh advfirewall firewall show rule name="control (movil)" >nul 2>&1
if errorlevel 1 (
    > "%TEMP%\control-firewall.bat" echo @netsh advfirewall firewall add rule name="control (movil)" dir=in action=allow program="%DEST%\control.exe" enable=yes profile=private,domain
    powershell -NoProfile -Command "Start-Process -FilePath '%TEMP%\control-firewall.bat' -Verb RunAs -WindowStyle Hidden -Wait" >nul 2>&1
)

echo OK> "%OUT%\pc-fin.txt"
start "" "%DEST%\control.exe"
echo.
echo   ==============================================
echo      LISTO. control esta abierto y junto al reloj.
echo      Tambien lo tienes en el menu Inicio.
echo   ==============================================

:fin
echo.
timeout /t 8 >nul
