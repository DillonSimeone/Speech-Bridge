@echo off
setlocal
cd /d "%~dp0"
title ESP32-C3 BLE Mic :: PlatformIO CLI Setup ^& Firmware Builder
echo ========================================================================
echo   ESP32-C3 BLE MIC :: PLATFORMIO CLI AUTO-SETUP ^& FIRMWARE BUILDER
echo ========================================================================
echo.
echo   Note: Prebuilt binaries already live in firmware\ if you just want
echo   to flash via esp32-mic-hub.exe or the browser Web Flasher.
echo   This script configures PlatformIO CLI from scratch, builds
echo   esp32c3_ble_mic\, and updates firmware\.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_esp32.ps1"
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [ERROR] ESP32 setup encountered an issue. Check messages above.
    if /i not "%~1"=="--no-pause" pause
    exit /b %ERRORLEVEL%
)
echo.
echo [DONE] PlatformIO CLI and ESP32-C3 BLE Mic firmware are ready!
if /i not "%~1"=="--no-pause" pause
