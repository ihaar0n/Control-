@echo off
chcp 65001 >nul
cd /d "%~dp0movil"
title control · Compilar la app del movil
set "FLUTTER=%~dp0..\flutter\bin\flutter.bat"
if not exist "%FLUTTER%" set "FLUTTER=flutter"
set "OUT=%~dp0salida"
if not exist "%OUT%" mkdir "%OUT%"
del /q "%OUT%\movil-*.txt" 2>nul
echo.
echo   Creando la app del movil (la primera vez tarda varios minutos)...
(
  echo === create ===
  if not exist "android\settings.gradle.kts" call "%FLUTTER%" create --org com.axid --project-name control --platforms android .
  if exist test\widget_test.dart del /q test\widget_test.dart
  echo === pubget ===
  call "%FLUTTER%" pub get
  echo === analyze ===
  call "%FLUTTER%" analyze --no-fatal-infos
  echo === test ===
  call "%FLUTTER%" test
  if not "%1"=="noapk" (
    echo === build ===
    call "%FLUTTER%" build apk --release --target-platform android-arm64
  )
) > "%OUT%\movil-log.txt" 2>&1
if exist "build\app\outputs\flutter-apk\app-release.apk" (
  copy /y "build\app\outputs\flutter-apk\app-release.apk" "%OUT%\control.apk" >nul
  echo OK> "%OUT%\movil-fin.txt"
  echo   Listo: salida\control.apk
) else (
  echo FALLO> "%OUT%\movil-fin.txt"
  echo   Ha fallado. Avisa a Claude: el detalle esta en salida\movil-log.txt
)
timeout /t 6 >nul
