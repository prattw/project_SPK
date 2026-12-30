# Installs Moli Beans from the thumb drive onto this Windows laptop.
# One grey window, a status bar, and a message if the install fails.
$ErrorActionPreference = "Stop"

$ThumbRoot = Split-Path -Parent $PSScriptRoot
$SourceApp = Join-Path $ThumbRoot "app"
$Offline = Join-Path $ThumbRoot "offline"
$InstallRoot = Join-Path $env:LOCALAPPDATA "MoliBeans"
$AppDir = Join-Path $InstallRoot "app"
$LogFile = Join-Path $InstallRoot "install.log"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:Form = $null
$script:StatusLabel = $null
$script:Bar = $null
$script:StepBoxes = @()

function Write-InstallLog([string]$Message) {
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Message"
    Add-Content -Path $LogFile -Value $line
}

function Pump-Ui {
    [System.Windows.Forms.Application]::DoEvents()
}

function Show-InstallWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Install Moli Beans"
    $form.FormBorderStyle = "FixedDialog"
    $form.StartPosition = "CenterScreen"
    $form.ClientSize = New-Object System.Drawing.Size(420, 292)
    $form.BackColor = [System.Drawing.Color]::FromArgb(230, 230, 230)
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    $iconPath = Join-Path $PSScriptRoot "app-icon.ico"
    if (Test-Path $iconPath) { $form.Icon = New-Object System.Drawing.Icon $iconPath }

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Installing Moli Beans"
    $title.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
    $title.Location = New-Object System.Drawing.Point(18, 14)
    $title.Size = New-Object System.Drawing.Size(380, 26)
    $form.Controls.Add($title)

    $names = @(
        "1   Copy the app and the library",
        "2   Set up Python and Ollama",
        "3   Copy the models",
        "4   Create the Desktop icon"
    )
    $script:StepBoxes = @()
    for ($i = 0; $i -lt $names.Count; $i++) {
        $box = New-Object System.Windows.Forms.Label
        $box.Text = $names[$i]
        $box.Font = New-Object System.Drawing.Font("Segoe UI", 9)
        $box.ForeColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
        $box.BackColor = [System.Drawing.Color]::FromArgb(208, 208, 208)
        $box.Location = New-Object System.Drawing.Point(18, (48 + ($i * 36)))
        $box.Size = New-Object System.Drawing.Size(384, 30)
        $box.TextAlign = "MiddleLeft"
        $box.Padding = New-Object System.Windows.Forms.Padding(10, 0, 0, 0)
        $form.Controls.Add($box)
        $script:StepBoxes += $box
    }

    $status = New-Object System.Windows.Forms.Label
    $status.Text = "Starting..."
    $status.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $status.ForeColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
    $status.Location = New-Object System.Drawing.Point(18, 196)
    $status.Size = New-Object System.Drawing.Size(384, 22)
    $form.Controls.Add($status)

    $bar = New-Object System.Windows.Forms.ProgressBar
    $bar.Location = New-Object System.Drawing.Point(18, 226)
    $bar.Size = New-Object System.Drawing.Size(384, 22)
    $bar.Minimum = 0
    $bar.Maximum = 100
    $bar.Style = "Continuous"
    $form.Controls.Add($bar)

    $form.Show()
    $script:Form = $form
    $script:StatusLabel = $status
    $script:Bar = $bar
    Pump-Ui
}

function Set-InstallStep([int]$Step, [string]$Message, [int]$Percent) {
    Write-InstallLog $Message
    for ($i = 0; $i -lt $script:StepBoxes.Count; $i++) {
        if ($i -lt $Step) {
            $script:StepBoxes[$i].BackColor = [System.Drawing.Color]::FromArgb(190, 190, 190)
        } elseif ($i -eq $Step) {
            $script:StepBoxes[$i].BackColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
        } else {
            $script:StepBoxes[$i].BackColor = [System.Drawing.Color]::FromArgb(208, 208, 208)
        }
    }
    $script:StatusLabel.Text = $Message
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $script:Bar.Value = $Percent
    Pump-Ui
}

function Wait-InstallProcess([System.Diagnostics.Process]$Process) {
    while (-not $Process.HasExited) {
        Pump-Ui
        Start-Sleep -Milliseconds 150
    }
    $Process.Refresh()
    return $Process.ExitCode
}

function Show-InstallNotice([string]$Title, [string]$Message, [string]$Icon) {
    [System.Windows.Forms.MessageBox]::Show(
        $Message,
        $Title,
        "OK",
        $Icon
    ) | Out-Null
}

function Refresh-Path {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" +
        [System.Environment]::GetEnvironmentVariable("Path", "User")
}

function Copy-Tree([string]$From, [string]$To) {
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    $proc = Start-Process -FilePath "robocopy.exe" -ArgumentList @(
        "`"$From`"", "`"$To`"", "/E", "/COPY:DAT", "/R:2", "/W:2", "/NFL", "/NDL", "/NP"
    ) -PassThru -WindowStyle Hidden
    $code = Wait-InstallProcess $proc
    if ($code -ge 8) { throw "Could not copy $From" }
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

Show-InstallWindow

try {
    if (-not (Test-Path (Join-Path $SourceApp "requirements.txt"))) {
        throw "This installer has to stay next to the app folder on the thumb drive."
    }
    if (-not (Test-Path (Join-Path $SourceApp "chroma_db_local\chroma.sqlite3"))) {
        throw "This thumb drive is missing the document search index. Rebuild the folder on the laptop that has the library."
    }
    if (-not (Test-Path (Join-Path $Offline "python\windows-amd64.tar.gz"))) {
        throw "This thumb drive is missing the offline installer files. Rebuild the folder."
    }

    Set-InstallStep 0 "Copying the app and the document library..." 10
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    if (-not (Test-Path $AppDir)) {
        Copy-Tree $SourceApp $AppDir
    } else {
        Get-ChildItem $SourceApp -Force | Where-Object {
            $_.Name -notin @(".env", ".venv", "chroma_db_local", "data_local")
        } | ForEach-Object {
            Copy-Item $_.FullName -Destination $AppDir -Recurse -Force
            Pump-Ui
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

    Set-InstallStep 1 "Setting up Python and Ollama..." 35
    $pythonDir = Join-Path $InstallRoot "python"
    $pythonExe = Join-Path $pythonDir "python.exe"
    if (-not (Test-Path $pythonExe)) {
        $unpack = Join-Path $InstallRoot "python-unpack"
        if (Test-Path $unpack) { Remove-Item $unpack -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $unpack | Out-Null
        $tar = Start-Process -FilePath "tar.exe" -ArgumentList @(
            "-xf", "`"$(Join-Path $Offline 'python\windows-amd64.tar.gz')`"", "-C", "`"$unpack`""
        ) -PassThru -WindowStyle Hidden
        if ((Wait-InstallProcess $tar) -ne 0) { throw "Could not unpack the bundled Python." }
        $extracted = Join-Path $unpack "python"
        if (-not (Test-Path (Join-Path $extracted "python.exe"))) { throw "The bundled Python archive is incomplete." }
        if (Test-Path $pythonDir) { Remove-Item $pythonDir -Recurse -Force }
        Move-Item $extracted $pythonDir
        Remove-Item $unpack -Recurse -Force
    }

    $ollama = Find-Ollama
    if (-not $ollama) {
        $setup = Join-Path $Offline "ollama\OllamaSetup.exe"
        if (-not (Test-Path $setup)) { throw "OllamaSetup.exe is missing from the thumb drive." }
        $setupProc = Start-Process -FilePath $setup -ArgumentList @("/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-") -PassThru
        if ((Wait-InstallProcess $setupProc) -ne 0) { throw "Ollama did not install." }
        $ollama = Find-Ollama
        if (-not $ollama) { throw "Ollama did not install." }
    }

    Set-InstallStep 2 "Copying the models. This can take a while..." 55
    $modelSrc = Join-Path $Offline "models"
    $modelDst = Join-Path $env:USERPROFILE ".ollama\models"
    New-Item -ItemType Directory -Force -Path $modelDst | Out-Null
    Copy-Tree $modelSrc $modelDst
    foreach ($model in @("qwen3:8b", "llama3.2:3b", "llava:7b", "nomic-embed-text")) {
        if (-not (Test-ModelPresent $modelDst $model)) {
            throw "The model $model was not copied. Rebuild the thumb drive."
        }
    }

    Set-InstallStep 2 "Installing the Python packages from the thumb drive..." 75
    $venvPython = Join-Path $AppDir ".venv\Scripts\python.exe"
    if (-not (Test-Path $venvPython)) {
        $venvProc = Start-Process -FilePath $pythonExe -ArgumentList @("-m", "venv", "`"$(Join-Path $AppDir '.venv')`"") -PassThru -WindowStyle Hidden
        if ((Wait-InstallProcess $venvProc) -ne 0) { throw "Could not create the Python environment." }
    }
    $wheels = Join-Path $Offline "wheels\windows"
    $lock = Join-Path $Offline "wheels\windows.lock"
    $pip = Start-Process -FilePath $venvPython -ArgumentList @(
        "-m", "pip", "install", "--no-index", "--find-links", "`"$wheels`"", "-r", "`"$lock`""
    ) -PassThru -WindowStyle Hidden
    if ((Wait-InstallProcess $pip) -ne 0) { throw "Could not install the Python packages from the thumb drive." }

    Set-InstallStep 3 "Creating the Desktop icon..." 90
    $ramGb = Get-RamGb
    if ($ramGb -ge 16) { $chat = "qwen3:8b" } else { $chat = "llama3.2:3b" }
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
MAX_UPLOAD_MB=780
ANONYMIZED_TELEMETRY=FALSE
"@ | Set-Content -Path $envFile -Encoding ascii
    }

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

    Set-InstallStep 3 "Install finished." 100
    foreach ($box in $script:StepBoxes) {
        $box.BackColor = [System.Drawing.Color]::FromArgb(190, 190, 190)
    }
    Pump-Ui
    Show-InstallNotice "Moli Beans" "Install finished.`n`nDouble-click Moli Beans on the Desktop to open it." "Information"
    $script:Form.Close()
} catch {
    $reason = $_.Exception.Message
    Write-InstallLog "FAILED: $reason"
    if ($script:StatusLabel) { $script:StatusLabel.Text = "Install did not finish." }
    Pump-Ui
    Show-InstallNotice "Moli Beans install did not finish" "$reason`n`nDetails: $LogFile" "Error"
    if ($script:Form) { $script:Form.Close() }
    exit 1
}
