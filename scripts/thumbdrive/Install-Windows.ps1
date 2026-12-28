# Installs Moli Beans from the thumb drive onto this Windows laptop.
# Native install: no WSL. First run needs internet to download the models.
$ErrorActionPreference = "Stop"

$ThumbRoot = Split-Path -Parent $PSScriptRoot
$SourceApp = Join-Path $ThumbRoot "app"
$InstallRoot = Join-Path $env:LOCALAPPDATA "MoliBeans"
$AppDir = Join-Path $InstallRoot "app"

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "== $Message"
}

function Refresh-Path {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" +
        [System.Environment]::GetEnvironmentVariable("Path", "User")
}

function Find-Python {
    Refresh-Path
    $probes = @(
        @{ Exe = "py"; Args = @("-3") },
        @{ Exe = "python"; Args = @() },
        @{ Exe = "python3"; Args = @() }
    )
    foreach ($probe in $probes) {
        if (-not (Get-Command $probe.Exe -ErrorAction SilentlyContinue)) { continue }
        try {
            $version = & $probe.Exe @($probe.Args) -c "import sys; print(sys.version_info[0]*100+sys.version_info[1])"
            if ([int]$version -ge 310) { return $probe }
        } catch { }
    }
    return $null
}

function Invoke-Python {
    param($Probe, [string[]]$PythonArgs)
    & $Probe.Exe @($Probe.Args + $PythonArgs)
}

function Find-Ollama {
    Refresh-Path
    $paths = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama.exe"),
        "$env:ProgramFiles\Ollama\ollama.exe"
    )
    foreach ($path in $paths) { if (Test-Path $path) { return $path } }
    $cmd = Get-Command ollama -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-RamGb {
    $bytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    return [int][math]::Floor($bytes / 1GB)
}

if (-not (Test-Path (Join-Path $SourceApp "requirements.txt"))) {
    throw "This installer has to stay next to the app folder on the thumb drive."
}

Write-Host "Installing Moli Beans on this laptop."
Write-Host "The first install needs internet and can take a while."

Write-Step "Copying the app"
New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
if (Test-Path $AppDir) {
    # Keep an existing index and .env if this is a reinstall.
    $keep = @(".env", ".venv", "chroma_db_local", "data_local")
    Get-ChildItem $SourceApp -Force | ForEach-Object {
        if ($keep -contains $_.Name) { return }
        Copy-Item $_.FullName -Destination $AppDir -Recurse -Force
    }
} else {
    Copy-Item $SourceApp -Destination $AppDir -Recurse -Force
}
Copy-Item (Join-Path $PSScriptRoot "Start-Windows.ps1") (Join-Path $InstallRoot "Start-MoliBeans.ps1") -Force
Copy-Item (Join-Path $PSScriptRoot "Stop-Windows.ps1") (Join-Path $InstallRoot "Stop-MoliBeans.ps1") -Force
Copy-Item (Join-Path $PSScriptRoot "app-icon.ico") (Join-Path $InstallRoot "app-icon.ico") -Force

Write-Step "Checking Python"
$python = Find-Python
if (-not $python) {
    Write-Host "Python is not installed. Installing it..."
    winget install -e --id Python.Python.3.12 --accept-package-agreements --accept-source-agreements
    $python = Find-Python
    if (-not $python) { throw "Python 3.10 or newer is required, and the automatic install did not finish. Install Python from https://www.python.org/downloads/ and run this installer again." }
}

Write-Step "Checking Ollama"
$ollama = Find-Ollama
if (-not $ollama) {
    Write-Host "Ollama is not installed. Installing it..."
    winget install -e --id Ollama.Ollama --accept-package-agreements --accept-source-agreements
    $ollama = Find-Ollama
    if (-not $ollama) { throw "Ollama did not install. Install it from https://ollama.com/download and run this installer again." }
}

Write-Step "Installing Python packages"
$venvPython = Join-Path $AppDir ".venv\Scripts\python.exe"
if (-not (Test-Path $venvPython)) {
    Invoke-Python $python @("-m", "venv", (Join-Path $AppDir ".venv"))
}
& $venvPython -m pip install --upgrade pip
& $venvPython -m pip install -r (Join-Path $AppDir "requirements.txt")

Write-Step "Choosing a model for this laptop"
$ramGb = Get-RamGb
if ($ramGb -ge 16) {
    $chat = "qwen3:8b"
    $vision = "llava:7b"
} else {
    $chat = "llama3.2:3b"
    $vision = "llava:7b"
}
Write-Host "Memory: about $ramGb GB. Chat model: $chat"

$envFile = Join-Path $AppDir ".env"
if (-not (Test-Path $envFile)) {
    Copy-Item (Join-Path $AppDir ".env.local.example") $envFile
    $secret = -join ((1..48) | ForEach-Object { "{0:x}" -f (Get-Random -Max 16) })
    (Get-Content $envFile) `
        -replace '^OPENAI_MODEL=.*', "OPENAI_MODEL=$chat" `
        -replace '^OPENAI_VISION_MODEL=.*', "OPENAI_VISION_MODEL=$vision" `
        -replace '^AUTH_SECRET=.*', "AUTH_SECRET=$secret" `
        -replace '^OPENAI_VISION_API_KEY=.*', '# OPENAI_VISION_API_KEY left unset so OCR stays on this laptop' |
        Set-Content $envFile
}

Write-Step "Downloading models (this is the slow part)"
try {
    Invoke-WebRequest -Uri "http://127.0.0.1:11434/api/tags" -TimeoutSec 2 -UseBasicParsing | Out-Null
} catch {
    Start-Process -FilePath $ollama -ArgumentList "serve" -WindowStyle Hidden
    Start-Sleep -Seconds 3
}
& $ollama pull $chat
& $ollama pull $vision
& $ollama pull "nomic-embed-text"

Write-Step "Creating the Desktop icon"
$shell = New-Object -ComObject WScript.Shell
$desktop = [Environment]::GetFolderPath("Desktop")
$shortcut = $shell.CreateShortcut((Join-Path $desktop "Moli Beans.lnk"))
$shortcut.TargetPath = "powershell.exe"
$shortcut.Arguments = "-NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $InstallRoot 'Start-MoliBeans.ps1')`""
$shortcut.WorkingDirectory = $InstallRoot
$shortcut.IconLocation = "$(Join-Path $InstallRoot 'app-icon.ico'),0"
$shortcut.Description = "Moli Beans"
$shortcut.Save()

$startMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
$stop = $shell.CreateShortcut((Join-Path $startMenu "Stop Moli Beans.lnk"))
$stop.TargetPath = "powershell.exe"
$stop.Arguments = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $InstallRoot 'Stop-MoliBeans.ps1')`""
$stop.WorkingDirectory = $InstallRoot
$stop.IconLocation = "$(Join-Path $InstallRoot 'app-icon.ico'),0"
$stop.Save()

Write-Host ""
Write-Host "Install finished. Double-click Moli Beans on the Desktop."
Write-Host "A small white window with a candy-cane bar will show while it opens."
