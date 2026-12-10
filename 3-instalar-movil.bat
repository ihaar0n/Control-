@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title control · Instalar en el movil
cd /d "%~dp0"
set "APK=%~dp0salida\control.apk"

echo.
echo   ==============================================
echo      CONTROL  ·  instalar en el movil
echo   ==============================================
echo.
if not exist "%APK%" (
  echo   Primero hay que crear la app: abre 2-compilar-movil.bat
  pause
  exit /b 1
)
echo   1. Conecta el Pixel al PC con el cable USB.
echo   2. En el movil, acepta "Permitir depuracion USB" si aparece.
echo   (Si no lo conectas, te dejo el APK en el Escritorio.)
echo.
pause

copy /y "%APK%" "%USERPROFILE%\Desktop\control.apk" >nul

set "ADB="
if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not defined ADB if defined ANDROID_HOME if exist "%ANDROID_HOME%\platform-tools\adb.exe" set "ADB=%ANDROID_HOME%\platform-tools\adb.exe"
if not defined ADB for /f "delims=" %%A in ('where adb 2^>nul') do if not defined ADB set "ADB=%%A"
if not defined ADB goto :manual

set "DEV="
for /f "skip=1 tokens=1,2" %%A in ('"!ADB!" devices') do if "%%B"=="device" set "DEV=%%A"
if not defined DEV goto :manual

"!ADB!" -s !DEV! install -r "%APK%"
if errorlevel 1 goto :manual
"!ADB!" -s !DEV! shell monkey -p com.axid.control -c android.intent.category.LAUNCHER 1 >nul 2>&1
echo.
echo   ==============================================
echo      LISTO. control se ha abierto en el movil.
echo      Escanea el QR que sale en el PC.
echo   ==============================================
echo.
pause
exit /b 0

:manual
echo.
echo   No veo el movil por USB. Instalala asi:
echo    1. Pasa control.apk (esta en tu Escritorio) al movil.
echo    2. Abrelo y toca "Instalar" (permite "apps desconocidas" si lo pide).
echo.
pause
exit /b 0
