@echo off
setlocal EnableExtensions EnableDelayedExpansion
cd /d "%~dp0"
title ESP32-C3 BLE Mic :: PlatformIO CLI Setup & Firmware Builder
echo ========================================================================
echo   ESP32-C3 BLE MIC :: PLATFORMIO CLI AUTO-SETUP ^& FIRMWARE BUILDER
echo ========================================================================
echo.
echo   Note: Prebuilt binaries already live in firmware\ if you just want
echo   to flash via esp32-mic-hub.exe or the browser Web Flasher.
echo   This script configures PlatformIO CLI from scratch, builds
echo   esp32c3_ble_mic\, and updates firmware\.
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop'; ^
   $Root = '%~dp0'.TrimEnd('\'); ^
   $PioDir = Join-Path $Root 'esp32c3_ble_mic'; ^
   $FwDir = Join-Path $Root 'firmware'; ^
   $PenvScripts = Join-Path $env:USERPROFILE '.platformio\penv\Scripts'; ^
   $PioExe = Join-Path $PenvScripts 'pio.exe'; ^
   if (Test-Path $PioExe) { $env:PATH = \"$PenvScripts;$env:PATH\" }; ^
   Write-Host '[1/4] Checking installed tools (PlatformIO / Python / Git)...' -ForegroundColor Green; ^
   $pioCmd = Get-Command pio -ErrorAction SilentlyContinue; ^
   $pyCmd = $null; ^
   foreach ($c in @('python', 'python3', 'py')) { ^
     $found = Get-Command $c -ErrorAction SilentlyContinue; ^
     if ($found) { ^
       try { ^
         $ver = & $found.Source -c 'import sys; print(sys.version_info.major)' 2>$null; ^
         if ($ver -eq '3') { $pyCmd = $found.Source; break } ^
       } catch {} ^
     } ^
   }; ^
   if (-not $pioCmd) { ^
     if (-not $pyCmd) { ^
       Write-Host '  [INFO] Python 3 not found. Checking winget...' -ForegroundColor Yellow; ^
       $wg = Get-Command winget -ErrorAction SilentlyContinue; ^
       if (-not $wg) { throw 'Python 3 and winget were not found. Install Python 3.11+ from https://python.org and re-run SetUp.bat.' }; ^
       Write-Host '  [GET ] Installing Python 3.11 via winget...' -ForegroundColor Cyan; ^
       & winget install -e --id Python.Python.3.11 --accept-package-agreements --accept-source-agreements; ^
       $env:PATH = \"$env:LOCALAPPDATA\Programs\Python\Python311;$env:LOCALAPPDATA\Programs\Python\Python311\Scripts;$env:PATH\"; ^
       $pyCmd = (Get-Command python -ErrorAction SilentlyContinue).Source; ^
       if (-not $pyCmd) { throw 'Python installed, but not on PATH yet. Open a new terminal and re-run SetUp.bat.' } ^
     } else { ^
       Write-Host \"  [OK  ] Python 3: $pyCmd\" -ForegroundColor DarkGray ^
     }; ^
     Write-Host '[2/4] Installing PlatformIO Core CLI into %USERPROFILE%\.platformio\penv...' -ForegroundColor Green; ^
     $getPio = Join-Path $env:TEMP 'get-platformio.py'; ^
     & curl.exe -L --retry 5 --fail -o $getPio 'https://raw.githubusercontent.com/platformio/platformio-core-installer/master/get-platformio.py'; ^
     if ($LASTEXITCODE -ne 0) { throw 'Failed downloading get-platformio.py' }; ^
     & $pyCmd $getPio; ^
     if ($LASTEXITCODE -ne 0) { throw 'PlatformIO installer failed' }; ^
     if (Test-Path $PioExe) { ^
       $env:PATH = \"$PenvScripts;$env:PATH\"; ^
       $userPath = [Environment]::GetEnvironmentVariable('Path', 'User'); ^
       if ($userPath -notlike \"*$PenvScripts*\") { ^
         [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $PenvScripts), 'User'); ^
         Write-Host \"  [PATH] Added $PenvScripts to User PATH\" -ForegroundColor DarkGray ^
       } ^
     }; ^
     $pioCmd = Get-Command pio -ErrorAction SilentlyContinue; ^
     if (-not $pioCmd) { throw 'pio CLI still not found after installation.' } ^
   } else { ^
     Write-Host \"  [OK  ] PlatformIO CLI: $($pioCmd.Source)\" -ForegroundColor DarkGray; ^
     Write-Host '[2/4] PlatformIO CLI already configured.' -ForegroundColor Green ^
   }; ^
   Write-Host '[3/4] Building esp32c3_ble_mic firmware (auto-fetches espressif32 + NimBLE)...' -ForegroundColor Green; ^
   Push-Location $PioDir; ^
   try { ^
     & $pioCmd.Source run; ^
     if ($LASTEXITCODE -ne 0) { throw \"pio run failed with exit code $LASTEXITCODE\" } ^
   } finally { Pop-Location }; ^
   Write-Host '[4/4] Updating firmware\ binaries...' -ForegroundColor Green; ^
   New-Item -ItemType Directory -Force -Path $FwDir | Out-Null; ^
   $BuildDir = Join-Path $PioDir '.pio\build\esp32c3'; ^
   foreach ($bin in @('bootloader.bin', 'partitions.bin', 'firmware.bin')) { ^
     $srcBin = Join-Path $BuildDir $bin; ^
     if (Test-Path $srcBin) { Copy-Item $srcBin (Join-Path $FwDir $bin) -Force } ^
   }; ^
   $bootApp = Get-ChildItem (Join-Path $env:USERPROFILE '.platformio\packages\framework-arduinoespressif32\tools\partitions') -Filter 'boot_app0.bin' -ErrorAction SilentlyContinue | Select-Object -First 1; ^
   if ($bootApp) { Copy-Item $bootApp.FullName (Join-Path $FwDir 'boot_app0.bin') -Force }; ^
   Write-Host '  [OK  ] Firmware built and copied to firmware\' -ForegroundColor Green; ^
   $ans = Read-Host 'Flash a plugged-in ESP32-C3 SuperMini right now? [y/N]'; ^
   if ($ans -match '^[Yy]') { ^
     Push-Location $PioDir; ^
     try { & $pioCmd.Source run -t upload } finally { Pop-Location } ^
   }"

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [ERROR] ESP32 setup encountered an issue. Check messages above.
    pause
    exit /b %ERRORLEVEL%
)
echo.
echo [DONE] PlatformIO CLI and ESP32-C3 BLE Mic firmware are ready!
pause
