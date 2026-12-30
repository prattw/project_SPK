# Stops the native Windows copy of Moli Beans. Does not uninstall it.
$ErrorActionPreference = "SilentlyContinue"
Get-CimInstance Win32_Process -Filter "Name = 'python.exe' OR Name = 'pythonw.exe'" |
  Where-Object { $_.CommandLine -match 'uvicorn app.main:app' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Write-Host "Moli Beans stopped."
