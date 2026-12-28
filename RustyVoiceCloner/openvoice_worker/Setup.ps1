$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Here

Write-Host "=== RustyVoiceCloner: OpenVoice v2 Sidecar Setup ===" -ForegroundColor Cyan

# 0. Ensure Git is available (required for pip install git+https://github.com/myshell-ai/OpenVoice.git)
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "Git not found (required to install OpenVoice v2 from GitHub)." -ForegroundColor Yellow
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Installing Git via winget..." -ForegroundColor Cyan
        & winget install -e --id Git.Git --accept-package-agreements --accept-source-agreements
        $env:Path = ([Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User"))
    }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "Git is required to install OpenVoice v2. Install Git for Windows from https://git-scm.com/download/win and re-run Setup.bat."
    }
}

# 1. Ensure uv is available
if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Host "Installing uv (fast Python & venv manager)..." -ForegroundColor Yellow
    powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
    if ($LASTEXITCODE -ne 0) { throw "uv install failed (exit $LASTEXITCODE)" }
    $env:Path = "$env:USERPROFILE\.local\bin;$env:USERPROFILE\.cargo\bin;$env:Path"
    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        throw "uv was installed, but could not be found on PATH. Open a new terminal and re-run Setup.bat."
    }
}

# 2. Create isolated Python 3.11 venv (leaves system Python 3.14 untouched)
if (-not (Test-Path ".venv\Scripts\python.exe")) {
    Write-Host "Creating Python 3.11 virtual environment..." -ForegroundColor Yellow
    uv venv --python 3.11 .venv
    if ($LASTEXITCODE -ne 0) { throw "uv venv failed (exit $LASTEXITCODE)" }
}

$Py = Join-Path $Here ".venv\Scripts\python.exe"

# 3. Install PyTorch (CUDA 12.8 on NVIDIA GPUs, CPU wheel otherwise)
$GpuNames = @()
try {
    $GpuNames += @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
} catch {}
if (-not $GpuNames -or ($GpuNames -join " ") -notmatch "NVIDIA") {
    $nvsmi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($nvsmi) {
        try { $GpuNames += @(& nvidia-smi --query-gpu=name --format=csv,noheader 2>$null) } catch {}
    }
}
$HasNvidia = [bool]($GpuNames | Where-Object { $_ -match "NVIDIA" })
if ($HasNvidia) {
    Write-Host "Installing PyTorch (CUDA 12.8)..." -ForegroundColor Yellow
    uv pip install --python $Py torch torchaudio --index-url https://download.pytorch.org/whl/cu128
} else {
    Write-Host "No NVIDIA GPU detected; installing PyTorch (CPU)..." -ForegroundColor Yellow
    uv pip install --python $Py torch torchaudio --index-url https://download.pytorch.org/whl/cpu
}
if ($LASTEXITCODE -ne 0) { throw "PyTorch install failed (exit $LASTEXITCODE)" }

# 4. Install OpenVoice v2 + minimal runtime deps
Write-Host "Installing OpenVoice v2..." -ForegroundColor Yellow
uv pip install --python $Py "git+https://github.com/myshell-ai/OpenVoice.git" --no-deps
if ($LASTEXITCODE -ne 0) { throw "OpenVoice install failed (exit $LASTEXITCODE)" }
uv pip install --python $Py librosa scipy numpy soundfile pydub wavmark inflect unidecode eng_to_ipa pypinyin cn2an jieba huggingface_hub
if ($LASTEXITCODE -ne 0) { throw "OpenVoice dependencies install failed (exit $LASTEXITCODE)" }

# 5. Download OpenVoice v2 converter checkpoints if missing
$ConverterDir = Join-Path $Here "checkpoints_v2\converter"
if (-not (Test-Path (Join-Path $ConverterDir "checkpoint.pth"))) {
    Write-Host "Downloading OpenVoice v2 converter checkpoints from HuggingFace..." -ForegroundColor Yellow
    & $Py -c "from huggingface_hub import hf_hub_download; hf_hub_download('myshell-ai/OpenVoiceV2', 'converter/config.json', local_dir='checkpoints_v2'); hf_hub_download('myshell-ai/OpenVoiceV2', 'converter/checkpoint.pth', local_dir='checkpoints_v2')"
    if ($LASTEXITCODE -ne 0) { throw "OpenVoice checkpoint download failed (exit $LASTEXITCODE)" }
}

Write-Host "Verifying OpenVoice worker..." -ForegroundColor Yellow
& $Py -c "import torch; from openvoice.api import ToneColorConverter; print('CUDA available:', torch.cuda.is_available())"
if ($LASTEXITCODE -ne 0) { throw "OpenVoice verification failed (exit $LASTEXITCODE)" }
Write-Host "Setup complete!" -ForegroundColor Green
