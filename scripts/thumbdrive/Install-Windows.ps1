# Installs Moli Beans from the thumb drive onto this Windows laptop.
# Offline install: Python, Ollama, models, packages, and the library are on the drive.
$ErrorActionPreference = "Stop"

$ThumbRoot = Split-Path -Parent $PSScriptRoot
$SourceApp = Join-Path $ThumbRoot "app"
$Offline = Join-Path $ThumbRoot "offline"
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

function Copy-Tree([string]$From, [string]$To) {
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    & robocopy $From $To /E /COPY:DAT /R:2 /W:2 /NFL /NDL /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Could not copy $From" }
    $global:LASTEXITCODE = 0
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

function Test-ModelPresent([string]$ModelsDir, [string]$Model) {
    $name, $tag = $Model.Split(":")
    if (-not $tag) { $tag = "latest" }
    $manifest = Join-Path $ModelsDir "manifests\registry.ollama.ai\library\$name\$tag"
    return Test-Path $manifest
}

if (-not (Test-Path (Join-Path $SourceApp "requirements.txt"))) {
    throw "This installer has to stay next to the app folder on the thumb drive."
}
if (-not (Test-Path (Join-Path $SourceApp "chroma_db_local\chroma.sqlite3"))) {
    throw "This thumb drive is missing the document search index. Rebuild the folder on the laptop that has the library."
}
if (-not (Test-Path (Join-Path $Offline "python\windows-amd64.tar.gz"))) {
    throw "This thumb drive is missing the offline installer files. Rebuild the folder."
}

Write-Host "Installing Moli Beans on this laptop."
Write-Host "This install does not use the internet and does not use an API key."

Write-Step "Copying the app and the document library"
New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
if (-not (Test-Path $AppDir)) {
    Copy-Tree $SourceApp $AppDir
} else {
    # Update the program. Bring the library over only when this laptop does not already have one.
    Get-ChildItem $SourceApp -Force | Where-Object {
        $_.Name -notin @(".env", ".venv", "chroma_db_local", "data_local")
    } | ForEach-Object {
        Copy-Item $_.FullName -Destination $AppDir -Recurse -Force
    }
    $installedIndex = Join-Path $AppDir "chroma_db_local\chroma.sqlite3"
    if (-not (Test-Path $installedIndex)) {
        Copy-Tree (Join-Path $SourceApp "chroma_db_local") (Join-Path $AppDir "chroma_db_local")
        Copy-Tree (Join-Path $SourceApp "data_local") (Join-Path $AppDir "data_local")
    }
}
Copy-Item (Join-Path $PSScriptRoot "Start-Windows.ps1") (Join-Path $InstallRoot "Start-MoliBeans.ps1") -Force
Copy-Item (Join-Path $PSScriptRoot "Stop-Windows.ps1") (Join-Path $InstallRoot "Stop-MoliBeans.ps1") -Force
Copy-Item (Join-Path $PSScriptRoot "app-icon.ico") (Join-Path $InstallRoot "app-icon.ico") -Force

Write-Step "Installing the bundled Python"
$pythonDir = Join-Path $InstallRoot "python"
$pythonExe = Join-Path $pythonDir "python.exe"
if (-not (Test-Path $pythonExe)) {
    $unpack = Join-Path $InstallRoot "python-unpack"
    if (Test-Path $unpack) { Remove-Item $unpack -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $unpack | Out-Null
    & tar.exe -xf (Join-Path $Offline "python\windows-amd64.tar.gz") -C $unpack
    if ($LASTEXITCODE -ne 0) { throw "Could not unpack the bundled Python." }
    $extracted = Join-Path $unpack "python"
    if (-not (Test-Path (Join-Path $extracted "python.exe"))) { throw "The bundled Python archive is incomplete." }
    if (Test-Path $pythonDir) { Remove-Item $pythonDir -Recurse -Force }
    Move-Item $extracted $pythonDir
    Remove-Item $unpack -Recurse -Force
}

Write-Step "Installing the bundled Ollama"
$ollama = Find-Ollama
if (-not $ollama) {
    $setup = Join-Path $Offline "ollama\OllamaSetup.exe"
    if (-not (Test-Path $setup)) { throw "OllamaSetup.exe is missing from the thumb drive." }
    $install = Start-Process -FilePath $setup -ArgumentList @("/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-") -Wait -PassThru
    if ($install.ExitCode -ne 0) { throw "Ollama did not install." }
    $ollama = Find-Ollama
    if (-not $ollama) { throw "Ollama did not install." }
}

Write-Step "Copying the local models"
$modelSrc = Join-Path $Offline "models"
$modelDst = Join-Path $env:USERPROFILE ".ollama\models"
New-Item -ItemType Directory -Force -Path $modelDst | Out-Null
Copy-Tree $modelSrc $modelDst
foreach ($model in @("qwen3:8b", "llama3.2:3b", "llava:7b", "nomic-embed-text")) {
    if (-not (Test-ModelPresent $modelDst $model)) {
        throw "The model $model was not copied. Rebuild the thumb drive."
    }
}

Write-Step "Installing Python packages from the thumb drive"
$venvPython = Join-Path $AppDir ".venv\Scripts\python.exe"
if (-not (Test-Path $venvPython)) {
    & $pythonExe -m venv (Join-Path $AppDir ".venv")
}
$wheels = Join-Path $Offline "wheels\windows"
$lock = Join-Path $Offline "wheels\windows.lock"
& $venvPython -m pip install --no-index --find-links $wheels -r $lock
if ($LASTEXITCODE -ne 0) { throw "Could not install the Python packages from the thumb drive." }

Write-Step "Writing the offline settings"
$ramGb = Get-RamGb
if ($ramGb -ge 16) { $chat = "qwen3:8b" } else { $chat = "llama3.2:3b" }
Write-Host "Memory: about $ramGb GB. Chat model: $chat"
$envFile = Join-Path $AppDir ".env"
if (-not (Test-Path $envFile)) {
    $secret = -join ((1..48) | ForEach-Object { "{0:x}" -f (Get-Random -Max 16) })
    @"
OPENAI_BASE_URL=http://127.0.0.1:11434/v1
OPENAI_API_KEY=ollama
OPENAI_MODEL=$chat
OPENAI_VISION_MODEL=llava:7b
OPENAI_VISION_API_KEY=
OPENAI_EMBEDDING_MODEL=nomic-embed-text
EMBEDDING_PROVIDER=openai
OFFLINE_ONLY=true
ENABLE_AGENT_MODE=true
ACCESS_ROSTER=
AUTH_SECRET=$secret
HOST=127.0.0.1
PORT=8000
CHROMA_PERSIST_DIR=./chroma_db_local
DATA_DIR=./data_local
APP_DISPLAY_NAME=Moli Beans
APP_ICON_PATH=/static/img/moli-beans-icon.png
APP_WELCOME_TITLE=Moli's USACE Policies and Publications AI Agent
MAX_CONTEXT_CHARS=40000
ANONYMIZED_TELEMETRY=FALSE
"@ | Set-Content -Path $envFile -Encoding ascii
}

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
Write-Host "The document library is already on this laptop. A small white window with a candy-cane bar will show while the app opens."
