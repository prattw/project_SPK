<#
.SYNOPSIS
  Launches Moli Beans (Project SPK's local prototype) and opens it in an
  app-like window.

.DESCRIPTION
  Shows a small white progress window with a candy-cane status bar as soon
  as the shortcut is clicked, starts the FastAPI backend inside WSL2 if it
  isn't already running, and opens the app once it answers. The whole
  launch is meant to finish within one minute.

  A second click while the first launch is still going does not start a
  second server. It waits for the same backend and then opens the window.

  The desktop shortcut launches this with a hidden console, so the progress
  window is the only thing you see. Steps are also logged to
  moli-beans-launcher.log next to this script. Failures pop up a message
  box so a problem is never just "nothing happened."

  The shortcut runs the copy of this script under %LOCALAPPDATA%\MoliBeans.
  After updating the repo, re-run Install-MoliBeansShortcut.ps1 once so
  that copy is refreshed.

.NOTES
  Launch via the desktop shortcut from Install-MoliBeansShortcut.ps1, or
  run this file directly from PowerShell to see the log live.
#>

$ErrorActionPreference = "Stop"

$WslDistro   = "Ubuntu"
# Pin the WSL user so ~ is the same home directory used for setup, even when
# the distro's default user is someone else. Edit if `whoami` inside Ubuntu
# is not "cyrus".
$WslUser     = "cyrus"
# Edit if the repo was cloned somewhere else inside WSL2.
$ProjectDir  = "~/Deployment-Laptop"
$AppUrl      = "http://127.0.0.1:8000"
$HealthUrl   = "$AppUrl/health"
# The launch target: the app window should be open within one minute of the click.
$MaxWaitSecs = 60
$LogFile     = Join-Path $PSScriptRoot "moli-beans-launcher.log"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Message"
    Add-Content -Path $LogFile -Value $line
    Write-Host $Message
}

# --- Progress window -------------------------------------------------------
# Small white box, shown on the click, with a red-and-white candy-cane bar
# that keeps moving until the app window opens or the launch fails.

$script:StripeOffset = 0
$script:ProgressForm = $null
$script:StatusLabel = $null
$script:CandyBar = $null
$script:CandyTimer = $null

function Show-ProgressWindow {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Moli Beans"
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.ClientSize = New-Object System.Drawing.Size(340, 108)
    $form.BackColor = [System.Drawing.Color]::White
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    $form.ShowInTaskbar = $true
    $iconPath = Join-Path $PSScriptRoot "app-icon.ico"
    if (Test-Path $iconPath) {
        $form.Icon = New-Object System.Drawing.Icon $iconPath
    }

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Opening Moli Beans"
    $title.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
    $title.Location = New-Object System.Drawing.Point(16, 12)
    $title.Size = New-Object System.Drawing.Size(308, 22)
    $form.Controls.Add($title)

    $status = New-Object System.Windows.Forms.Label
    $status.Text = "Starting..."
    $status.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $status.ForeColor = [System.Drawing.Color]::FromArgb(80, 80, 80)
    $status.Location = New-Object System.Drawing.Point(16, 36)
    $status.Size = New-Object System.Drawing.Size(308, 18)
    $form.Controls.Add($status)

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Location = New-Object System.Drawing.Point(16, 66)
    $bar.Size = New-Object System.Drawing.Size(308, 22)
    $bar.BackColor = [System.Drawing.Color]::White
    $bar.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $w = $sender.ClientSize.Width
        $h = $sender.ClientSize.Height
        $g.Clear([System.Drawing.Color]::White)
        $red = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(196, 30, 45))
        $stripe = 10
        $period = $stripe * 2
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
        $border = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(180, 180, 180))
        $g.DrawRectangle($border, 0, 0, $w - 1, $h - 1)
        $border.Dispose()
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

function Set-LaunchStatus {
    param([string]$Message)
    Write-Log $Message
    if ($script:StatusLabel) {
        $script:StatusLabel.Text = $Message
        $script:StatusLabel.Refresh()
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Close-ProgressWindow {
    if ($script:CandyTimer) {
        $script:CandyTimer.Stop()
        $script:CandyTimer.Dispose()
        $script:CandyTimer = $null
    }
    if ($script:ProgressForm) {
        $script:ProgressForm.Close()
        $script:ProgressForm.Dispose()
        $script:ProgressForm = $null
    }
}

function Wait-Ui {
    param([int]$Milliseconds)
    $until = [datetime]::UtcNow.AddMilliseconds($Milliseconds)
    while ([datetime]::UtcNow -lt $until) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
}

function Show-FailureAndExit {
    param([string]$Message)
    Write-Log "FAILED: $Message"
    Close-ProgressWindow
    [System.Windows.Forms.MessageBox]::Show(
        "$Message`n`nDetails logged to:`n$LogFile`n`nWSL-side app log (if it got that far):`nwsl.exe -d $WslDistro -u $WslUser -- cat /tmp/spk.log",
        "Moli Beans didn't start",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}

function Test-AppHealthy {
    try {
        $response = Invoke-WebRequest -Uri $HealthUrl -TimeoutSec 1 -UseBasicParsing
        return $response.StatusCode -eq 200
    } catch {
        return $false
    }
}

function Test-PortOpen {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect("127.0.0.1", 8000, $null, $null)
        $ok = $async.AsyncWaitHandle.WaitOne(250)
        if ($ok -and $client.Connected) { return $true }
        return $false
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Open-AppWindow {
    $edgePaths = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $edge = $edgePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($edge) {
        Write-Log "Opening in Edge app mode: $edge"
        Start-Process -FilePath $edge -ArgumentList @("--app=$AppUrl", "--window-size=1440,900")
    } else {
        Write-Log "Edge not found at the usual paths - opening default browser instead."
        Start-Process $AppUrl
    }
}

function Start-Backend {
    param([datetime]$Deadline)
    # No --reload: the desktop launch is for using the app, and the file
    # watcher makes a cold start much slower on a large index. Manual
    # ./start.sh still uses --reload for development.
    $startCmd = @"
echo "DIAG: whoami=`$(whoami) HOME=`$HOME"
cd $ProjectDir || { echo 'ERROR: cd to project dir failed - check `$ProjectDir in Start-MoliBeans.ps1'; exit 10; }
if [ ! -x .venv/bin/uvicorn ]; then echo 'ERROR: .venv/bin/uvicorn is missing - run setup first'; exit 11; fi
if pgrep -f '[u]vicorn app.main' >/dev/null 2>&1; then echo 'already starting'; exit 0; fi
nohup .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000 > /tmp/spk.log 2>&1 &
disown
"@
    $wslStdout = Join-Path $env:TEMP "moli-beans-wsl-stdout.log"
    $wslStderr = Join-Path $env:TEMP "moli-beans-wsl-stderr.log"
    Remove-Item -ErrorAction SilentlyContinue $wslStdout, $wslStderr

    # bash -c, not -lc: a login shell sources profile scripts and can add
    # many seconds before the server even starts.
    $proc = Start-Process -FilePath "wsl.exe" `
        -ArgumentList @("-d", $WslDistro, "-u", $WslUser, "--", "bash", "-c", $startCmd) `
        -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $wslStdout -RedirectStandardError $wslStderr

    while (-not $proc.HasExited -and [datetime]::UtcNow -lt $Deadline) {
        Wait-Ui 100
    }
    if (-not $proc.HasExited) {
        Show-FailureAndExit "WSL2 did not finish starting Moli Beans within $MaxWaitSecs seconds."
    }
    Write-Log "wsl.exe exited with code $($proc.ExitCode)"

    $wslOutput = ""
    foreach ($f in @($wslStdout, $wslStderr)) {
        if (Test-Path $f) {
            $content = (Get-Content $f -Raw -ErrorAction SilentlyContinue)
            if ($content) {
                Write-Log "wsl.exe output ($f):`n$content"
                $wslOutput += "$content`n"
            }
        }
    }
    if ($proc.ExitCode -ne 0) {
        Show-FailureAndExit "Starting the backend inside WSL2 failed (exit code $($proc.ExitCode)).`n`n$wslOutput"
    }
}

# One launcher at a time. A second click waits for the first launch instead
# of starting a second server (which used to fail with "address already in use"
# and send people clicking again).
$mutex = New-Object System.Threading.Mutex($false, "Local\MoliBeansLauncher")
$ownsMutex = $false
try {
    $ownsMutex = $mutex.WaitOne(0)
} catch [System.Threading.AbandonedMutexException] {
    $ownsMutex = $true
}

Show-ProgressWindow
Write-Log "== Launch attempt starting =="
$startedAt = [datetime]::UtcNow

try {
    if (Test-AppHealthy) {
        Set-LaunchStatus "Already running. Opening the window..."
    } else {
        if ($ownsMutex) {
            if (Test-PortOpen) {
                Set-LaunchStatus "Moli Beans is starting. Waiting for it..."
            } else {
                Set-LaunchStatus "Starting Moli Beans..."
                Start-Backend -Deadline $startedAt.AddSeconds($MaxWaitSecs)
            }
        } else {
            Set-LaunchStatus "Moli Beans is already opening. Waiting..."
        }

        $deadline = $startedAt.AddSeconds($MaxWaitSecs)
        while (-not (Test-AppHealthy) -and [datetime]::UtcNow -lt $deadline) {
            $elapsed = [int]([datetime]::UtcNow - $startedAt).TotalSeconds
            Set-LaunchStatus "Waiting for Moli Beans... ${elapsed}s"
            Wait-Ui 300
        }

        if (-not (Test-AppHealthy)) {
            Show-FailureAndExit "Moli Beans did not open within $MaxWaitSecs seconds."
        }
        $waited = [int]([datetime]::UtcNow - $startedAt).TotalSeconds
        Write-Log "Moli Beans is up after $waited second(s)."
        Set-LaunchStatus "Opening the window..."
    }

    Open-AppWindow
    Write-Log "== Launch attempt finished OK =="
    Close-ProgressWindow
} catch {
    Show-FailureAndExit "Error while starting Moli Beans: $($_.Exception.Message)"
} finally {
    if ($ownsMutex) {
        try { $mutex.ReleaseMutex() } catch { }
    }
    $mutex.Dispose()
}
