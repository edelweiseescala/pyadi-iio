# Copyright (C) 2026 Analog Devices, Inc.
#
# SPDX short identifier: ADIBSD
<#
.SYNOPSIS
  Kills any running bridge.exe (and admt4000_dashboard.exe, optionally)
  left over from testing, freeing the serial port and releasing the file
  lock that otherwise blocks rebuilding (`flutter build windows` fails
  with "Permission denied" copying bridge.exe if an old one is still
  running).

.DESCRIPTION
  bridge.exe is a PyInstaller --onefile executable: it runs as a
  bootloader process that unpacks itself and launches the real bridge as
  a CHILD process. Each is a separate PID with its own Win32 handle on
  the serial port / bridge.exe file, so killing only one (e.g. via Stop-
  Process on whichever PID a tool happened to start) can leave the other
  running indefinitely. taskkill /T kills the whole process tree for each
  match, which is what actually clears both.

.PARAMETER IncludeDashboard
  Also kill any running admt4000_dashboard.exe. Off by default -- killing
  the bridge alone usually is enough to unblock a rebuild or free the
  serial port, and you may still want the dashboard window open.

.EXAMPLE
  .\scripts\kill_bridge.ps1
.EXAMPLE
  .\scripts\kill_bridge.ps1 -IncludeDashboard
#>
param(
    [switch]$IncludeDashboard
)

$names = @("bridge.exe")
if ($IncludeDashboard) {
    $names += "admt4000_dashboard.exe"
}

$found = Get-CimInstance Win32_Process | Where-Object { $names -contains $_.Name }

if (-not $found) {
    Write-Host "No matching processes running ($($names -join ', '))."
    exit 0
}

Write-Host "Found:"
$found | Select-Object ProcessId, ParentProcessId, Name | Format-Table | Out-String | Write-Host

foreach ($proc in $found) {
    Write-Host "Killing PID $($proc.ProcessId) ($($proc.Name)) and its process tree..."
    taskkill /T /F /PID $proc.ProcessId 2>&1 | Out-Null
}

Start-Sleep -Milliseconds 500

$remaining = Get-CimInstance Win32_Process | Where-Object { $names -contains $_.Name }
if ($remaining) {
    Write-Warning "Still running after taskkill, force-killing directly:"
    $remaining | ForEach-Object {
        Write-Host "  PID $($_.ProcessId) ($($_.Name))"
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
} else {
    Write-Host "Done -- all matching processes terminated."
}
