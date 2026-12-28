# Opens the native Windows install of Moli Beans.
# Shows a small white window with a candy-cane bar, then opens the app.
$ErrorActionPreference = "Stop"

$InstallRoot = Join-Path $env:LOCALAPPDATA "MoliBeans"
$AppDir = Join-Path $InstallRoot "app"
$AppUrl = "http://127.0.0.1:8000"
$HealthUrl = "$AppUrl/health"
$MaxWaitSecs = 60
$LogFile = Join-Path $InstallRoot "launcher.log"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Write-Log([string]$Message) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Message"
    Add-Content -Path $LogFile -Value $line
}

$script:StripeOffset = 0
$script:ProgressForm = $null
$script:StatusLabel = $null
$script:CandyBar = $null
$script:CandyTimer = $null

function Show-ProgressWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Moli Beans"
    $form.FormBorderStyle = "FixedDialog"
    $form.StartPosition = "CenterScreen"
    $form.ClientSize = New-Object System.Drawing.Size(340, 108)
    $form.BackColor = [System.Drawing.Color]::White
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    $iconPath = Join-Path $InstallRoot "app-icon.ico"
    if (Test-Path $iconPath) { $form.Icon = New-Object System.Drawing.Icon $iconPath }

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Opening Moli Beans"
    $title.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $title.Size = New-Object System.Drawing.Size(308, 22)
    $form.Controls.Add($title)

    $status = New-Object System.Windows.Forms.Label
    $status.Text = "Starting..."
    $status.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $status.Location = New-Object System.Drawing.Point(16, 36)
    $status.Size = New-Object System.Drawing.Size(308, 18)
    $form.Controls.Add($status)

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Location = New-Object System.Drawing.Point(16, 66)
    $bar.Size = New-Object System.Drawing.Size(308, 22)
    $bar.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $w = $sender.ClientSize.Width
        $h = $sender.ClientSize.Height
        $g.Clear([System.Drawing.Color]::White)
        $red = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(196, 30, 45))
        $stripe = 10
        $period = 20
        $offset = $script:StripeOffset % $period
        for ($x = -$h - $period + $offset; $x -lt $w + $h; $x += $period) {
            $points = @(
                (New-Object System.Drawing.Point ($x, $h)),
                (New-Object System.Drawing.Point ($x + $h, 0)),
                (New-Object System.Drawing.Point ($x + $h + $stripe, 0)),
                (New-Object System.Drawing.Point ($x + $stripe, $h))
            )
            $g.FillPolygon($red, $points)
        }
        $red.Dispose()
        $g.DrawRectangle([System.Drawing.Pens]::Gray, 0, 0, $w - 1, $h - 1)
    })
    $form.Controls.Add($bar)

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 40
    $timer.Add_Tick({
        $script:StripeOffset = ($script:StripeOffset + 2) % 20
        if ($script:CandyBar) { $script:CandyBar.Invalidate() }
    })

    $script:ProgressForm = $form
    $script:StatusLabel = $status
    $script:CandyBar = $bar
    $script:CandyTimer = $timer
    $form.Show()
    $timer.Start()
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-LaunchStatus([string]$Message) {
    Write-Log $Message
    if ($script:StatusLabel) { $script:StatusLabel.Text = $Message }
    [System.Windows.Forms.Application]::DoEvents()
}

function Close-ProgressWindow {
    if ($script:CandyTimer) { $script:CandyTimer.Stop(); $script:CandyTimer.Dispose() }
    if ($script:ProgressForm) { $script:ProgressForm.Close(); $script:ProgressForm.Dispose() }
}

function Wait-Ui([int]$Milliseconds) {
    $until = [datetime]::UtcNow.AddMilliseconds($Milliseconds)
    while ([datetime]::UtcNow -lt $until) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
}

function Show-FailureAndExit([string]$Message) {
    Write-Log "FAILED: $Message"
    Close-ProgressWindow
    [System.Windows.Forms.MessageBox]::Show(
        "$Message`n`nDetails: $LogFile",
        "Moli Beans didn't start",
        "OK",
        "Error"
    ) | Out-Null
    exit 1
}

function Test-AppHealthy {
    try {
        $response = Invoke-WebRequest -Uri $HealthUrl -TimeoutSec 1 -UseBasicParsing
        return $response.StatusCode -eq 200
    } catch { return $false }
}

function Test-OllamaUp {
    try {
        $response = Invoke-WebRequest -Uri "http://127.0.0.1:11434/api/tags" -TimeoutSec 1 -UseBasicParsing
        return $response.StatusCode -eq 200
    } catch { return $false }
}

function Find-Ollama {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama.exe"),
        "$env:ProgramFiles\Ollama\ollama.exe"
    )
    foreach ($path in $candidates) {
        if (Test-Path $path) { return $path }
    }
    $cmd = Get-Command ollama -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Open-AppWindow {
    $edgePaths = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $edge = $edgePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($edge) {
        Start-Process -FilePath $edge -ArgumentList @("--app=$AppUrl", "--window-size=1440,900")
    } else {
        Start-Process $AppUrl
    }
}

Show-ProgressWindow
$startedAt = [datetime]::UtcNow

try {
    if (-not (Test-Path (Join-Path $AppDir ".venv\Scripts\uvicorn.exe"))) {
        Show-FailureAndExit "Moli Beans is not installed. Run Install on Windows.bat from the thumb drive first."
    }

    if (-not (Test-AppHealthy)) {
        if (-not (Test-OllamaUp)) {
            Set-LaunchStatus "Starting the local model..."
            $ollama = Find-Ollama
            if (-not $ollama) {
                Show-FailureAndExit "Ollama is not installed. Run the installer again."
            }
            Start-Process -FilePath $ollama -ArgumentList "serve" -WindowStyle Hidden
        }

        Set-LaunchStatus "Starting Moli Beans..."
        $env:ANONYMIZED_TELEMETRY = "FALSE"
        $env:HF_HUB_OFFLINE = "1"
        $uvicorn = Join-Path $AppDir ".venv\Scripts\uvicorn.exe"
        $serverLog = Join-Path $InstallRoot "server.log"
        # cmd redirection keeps the server hidden and still leaves a log.
        Start-Process -FilePath "cmd.exe" `
            -ArgumentList @("/c", "`"$uvicorn`" app.main:app --host 127.0.0.1 --port 8000 > `"$serverLog`" 2>&1") `
            -WorkingDirectory $AppDir `
            -WindowStyle Hidden

        $deadline = $startedAt.AddSeconds($MaxWaitSecs)
        while (-not (Test-AppHealthy) -and [datetime]::UtcNow -lt $deadline) {
            $elapsed = [int]([datetime]::UtcNow - $startedAt).TotalSeconds
            Set-LaunchStatus "Waiting for Moli Beans... ${elapsed}s"
            Wait-Ui 300
        }
        if (-not (Test-AppHealthy)) {
            Show-FailureAndExit "Moli Beans did not open within $MaxWaitSecs seconds. See $serverLog"
        }
    } else {
        Set-LaunchStatus "Already running. Opening the window..."
    }

    Open-AppWindow
    Close-ProgressWindow
} catch {
    Show-FailureAndExit $_.Exception.Message
}
