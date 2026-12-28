<#
.SYNOPSIS
    Configures PlatformIO CLI from scratch on Windows, builds esp32c3_ble_mic,
    and updates prebuilt binaries in firmware\.
#>
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$PioDir = Join-Path $Root "esp32c3_ble_mic"
$FwDir = Join-Path $Root "firmware"

$PioHome = if ($env:PLATFORMIO_CORE_DIR) { $env:PLATFORMIO_CORE_DIR } else { Join-Path $env:USERPROFILE ".platformio" }
$PenvScripts = Join-Path $PioHome "penv\Scripts"
$PioExe = Join-Path $PenvScripts "pio.exe"
if (Test-Path $PioExe) {
    $env:PATH = "$PenvScripts;$env:PATH"
}

function Find-RealPython3 {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($cmdName in @("python", "python3")) {
        $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and ($cmd.Source -notlike "*\WindowsApps\*")) {
            $candidates.Add($cmd.Source)
        }
    }
    $pyLauncher = Get-Command "py" -ErrorAction SilentlyContinue
    if ($pyLauncher -and $pyLauncher.Source) {
        try {
            $py3Path = (& $pyLauncher.Source -3 -c "import sys; print(sys.executable)" 2>$null).Trim()
            if ($py3Path -and (Test-Path $py3Path)) {
                $candidates.Add($py3Path)
            }
        } catch {}
    }
    $globDirs = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python3*\python.exe"),
        "C:\Python3*\python.exe",
        "C:\Program Files\Python3*\python.exe"
    )
    foreach ($g in $globDirs) {
        Get-Item $g -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object {
            $candidates.Add($_.FullName)
        }
    }

    foreach ($exe in $candidates) {
        if (-not (Test-Path $exe)) { continue }
        try {
            $major = (& $exe -c "import sys; print(sys.version_info.major)" 2>$null).Trim()
            if ($major -eq "3") {
                return $exe
            }
        } catch {}
    }
    return $null
}

Write-Host "[1/4] Checking installed tools (PlatformIO / Python 3)..." -ForegroundColor Green
$pioCmd = Get-Command pio -ErrorAction SilentlyContinue
$pioPath = if ($pioCmd) { $pioCmd.Source } elseif (Test-Path $PioExe) { $PioExe } else { $null }

if (-not $pioPath) {
    $pyCmd = Find-RealPython3
    if (-not $pyCmd) {
        Write-Host "  [INFO] Python 3 not found. Checking winget..." -ForegroundColor Yellow
        $wg = Get-Command winget -ErrorAction SilentlyContinue
        if ($wg) {
            Write-Host "  [GET ] Installing Python 3.11 via winget..." -ForegroundColor Cyan
            & winget install -e --id Python.Python.3.11 --accept-package-agreements --accept-source-agreements
        } else {
            Write-Host "  [WARN] winget not found. Downloading official Python 3.11.9 installer..." -ForegroundColor Yellow
            $pyInst = Join-Path $env:TEMP "python-3.11.9-amd64.exe"
            & curl.exe -L --retry 5 --fail -o $pyInst "https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe"
            if ($LASTEXITCODE -ne 0) {
                throw "Failed downloading Python 3.11.9 installer. Install Python 3.11+ from https://python.org and re-run SetUp.bat."
            }
            $pyProc = Start-Process -FilePath $pyInst -ArgumentList "/quiet", "InstallAllUsers=0", "PrependPath=1", "Include_test=0" -Wait -PassThru
            if ($pyProc.ExitCode -ne 0) {
                throw "Python 3.11.9 installer failed (exit $($pyProc.ExitCode)). Install Python 3.11+ from https://python.org and re-run SetUp.bat."
            }
        }
        $env:PATH = ([Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User"))
        $pyCmd = Find-RealPython3
        if (-not $pyCmd) {
            throw "Python installed, but python.exe could not be located yet. Open a new terminal and re-run SetUp.bat."
        }
    } else {
        Write-Host "  [OK  ] Python 3: $pyCmd" -ForegroundColor DarkGray
    }

    Write-Host "[2/4] Installing PlatformIO Core CLI into $env:USERPROFILE\.platformio\penv..." -ForegroundColor Green
    $getPio = Join-Path $env:TEMP "get-platformio.py"
    & curl.exe -L --retry 5 --fail -o $getPio "https://raw.githubusercontent.com/platformio/platformio-core-installer/master/get-platformio.py"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed downloading get-platformio.py"
    }
    & $pyCmd $getPio
    if ($LASTEXITCODE -ne 0) {
        throw "PlatformIO installer failed with exit code $LASTEXITCODE"
    }

    if (Test-Path $PioExe) {
        $env:PATH = "$PenvScripts;$env:PATH"
        $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
        if ($userPath -notlike "*$PenvScripts*") {
            $nextPath = if ([string]::IsNullOrWhiteSpace($userPath)) { $PenvScripts } else { $userPath.TrimEnd(';') + ";" + $PenvScripts }
            [Environment]::SetEnvironmentVariable("Path", $nextPath, "User")
            Write-Host "  [PATH] Added $PenvScripts to User PATH" -ForegroundColor DarkGray
        }
        $pioPath = $PioExe
    } else {
        $pioCmd = Get-Command pio -ErrorAction SilentlyContinue
        if ($pioCmd) { $pioPath = $pioCmd.Source }
    }
    if (-not $pioPath) {
        throw "pio CLI still not found after installation."
    }
} else {
    Write-Host "  [OK  ] PlatformIO CLI: $pioPath" -ForegroundColor DarkGray
    Write-Host "[2/4] PlatformIO CLI already configured." -ForegroundColor Green
}

Write-Host "[3/4] Building esp32c3_ble_mic firmware (auto-fetches espressif32 + NimBLE)..." -ForegroundColor Green
if (-not (Test-Path (Join-Path $PioDir "platformio.ini"))) {
    throw "Missing $PioDir\platformio.ini"
}
$BuildOutDir = Join-Path $PioDir ".pio\build\esp32c3"
if ($PioDir.Length -gt 75) {
    $BuildBase = Join-Path $env:TEMP "esp32c3_ble_mic_pio"
    $env:PLATFORMIO_BUILD_DIR = Join-Path $BuildBase "build"
    $env:PLATFORMIO_LIBDEPS_DIR = Join-Path $BuildBase "libdeps"
    $BuildOutDir = Join-Path $env:PLATFORMIO_BUILD_DIR "esp32c3"
    Write-Host "  [PATH] Long path detected; using short build/libdeps dir $BuildBase" -ForegroundColor DarkGray
}
Push-Location $PioDir
try {
    & $pioPath run
    if ($LASTEXITCODE -ne 0) {
        throw "pio run failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Write-Host "[4/4] Updating firmware\ binaries..." -ForegroundColor Green
New-Item -ItemType Directory -Force -Path $FwDir | Out-Null
foreach ($bin in @("bootloader.bin", "partitions.bin", "firmware.bin")) {
    $srcBin = Join-Path $BuildOutDir $bin
    if (Test-Path $srcBin) {
        Copy-Item $srcBin (Join-Path $FwDir $bin) -Force
    } else {
        Write-Host "  [WARN] Expected firmware artifact missing: $srcBin" -ForegroundColor Yellow
    }
}
$bootApp = Get-ChildItem (Join-Path $PioHome "packages\framework-arduinoespressif32*\tools\partitions") -Filter "boot_app0.bin" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($bootApp) {
    Copy-Item $bootApp.FullName (Join-Path $FwDir "boot_app0.bin") -Force
}
Write-Host "  [OK  ] Firmware built and copied to firmware\" -ForegroundColor Green

if ($env:ESP32_SETUP_NO_FLASH -ne "1") {
    $ans = Read-Host "Flash a plugged-in ESP32-C3 SuperMini right now? [y/N]"
    if ($ans -match "^[Yy]") {
        Push-Location $PioDir
        try {
            & $pioPath run -t upload
        } finally {
            Pop-Location
        }
    }
}
