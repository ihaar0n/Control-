@echo off
chcp 65001 >nul
setlocal EnableExtensions
title control · Crear version para GitHub
cd /d "%~dp0"
set "OUT=%~dp0salida"
set "REL=%OUT%\version"
if not exist "%OUT%" mkdir "%OUT%"
del /q "%OUT%\version-*.txt" 2>nul
if exist "%REL%" rmdir /s /q "%REL%"
mkdir "%REL%\control-pc"

echo.
echo   Creando la version descargable del programa del PC
echo   (lleva todo dentro: no hace falta instalar .NET)
echo.
dotnet publish pc\Control.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=none -o "%REL%\publicar" > "%OUT%\version-build.txt" 2>&1
if errorlevel 1 (
    echo FALLO> "%OUT%\version-fin.txt"
    echo   Error al compilar. Detalles en salida\version-build.txt
    goto :fin
)

rem Solo el programa: nunca el remoto.json con los datos privados de Supabase
copy /y "%REL%\publicar\control.exe" "%REL%\control-pc\control.exe" >nul
powershell -NoProfile -Command "Compress-Archive -Path '%REL%\control-pc\*' -DestinationPath '%REL%\control-pc.zip' -Force" >> "%OUT%\version-build.txt" 2>&1
if not exist "%REL%\control-pc.zip" (
    echo FALLO> "%OUT%\version-fin.txt"
    goto :fin
)
if exist "%OUT%\control.apk" copy /y "%OUT%\control.apk" "%REL%\control.apk" >nul
echo OK> "%OUT%\version-fin.txt"
echo   Listo: salida\version\control-pc.zip y control.apk

:fin
timeout /t 4 >nul
endlocal
