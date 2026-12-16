# .SYNOPSIS
# Network speed to another machine on the LAN, in Mbit/s, upload and download, with iperf3:
# it starts the iperf3 server on the other machine over ssh, runs both tests and stops the
# server again. Only the network is measured, not disks or ssh encryption as scp would.
# The other machine runs Linux (iperf3 cannot run in the background on Windows) and needs
# iperf3 and the port (default 5201) open. iperf3 here is installed with winget when missing;
# ssh is the OpenSSH client of Windows 10 and 11.
#   speed_lan.ps1 user@host                10 seconds each way, one connection
#   speed_lan.ps1 user@host -Time 30       seconds per test (default 10)
#   speed_lan.ps1 user@host -Streams 4     connections at once (default 1)
#   speed_lan.ps1 user@host -Port 5202     port of the iperf3 server (default 5201)

param(
  [Parameter(Position = 0)]
  [string]$Target,
  [int]$Time = 10,
  [int]$Streams = 1,
  [int]$Port = 5201
)

try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

if (-not $Target -or $Target -like '-*') { Write-Host 'Which machine? speed_lan.ps1 user@host'; exit 1 }
foreach ($value in $Time, $Streams, $Port) {
  if ($value -le 0) { Write-Host "-Time, -Streams and -Port take a whole number above 0, not: $value"; exit 1 }
}

if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'ssh is missing: Settings > System > Optional features > OpenSSH Client'; exit 1
}
if (-not (Get-Command iperf3 -ErrorAction SilentlyContinue)) { Install-Program 'ar51an.iPerf3' }
if (-not (Get-Command iperf3 -ErrorAction SilentlyContinue)) {
  Write-Host 'iperf3 is missing: winget install ar51an.iPerf3, then open a new window'; exit 1
}
ssh $Target 'command -v iperf3 > /dev/null'
if ($LASTEXITCODE -ne 0) {
  Write-Host "iperf3 is missing on $Target (or ssh failed): sudo apt install iperf3 there"; exit 1
}

# the address iperf3 connects to, also when $Target is an alias in ~\.ssh\config
$address = (ssh -G $Target | Where-Object { $_ -like 'hostname *' } | Select-Object -First 1) -replace '^hostname ', ''
$pidfile = '/tmp/speed_lan.iperf3.pid'

# one test; returns the Mbit/s the receiving side counted (its [SUM] line with several streams)
function Get-Speed([string[]]$extra) {
  $line = iperf3 -c $address -p $Port -t $Time -P $Streams -f m @extra |
    Where-Object { $_ -match 'receiver' } | Select-Object -Last 1
  if ($line -match '([\d.]+)\s+Mbits/sec') { return $Matches[1] }
  return 'failed'
}

Write-Host "Starting the iperf3 server on $Target (port $Port)"
ssh $Target "iperf3 -s -D -p $Port --pidfile $pidfile"
if ($LASTEXITCODE -ne 0) { Write-Host "Could not start the iperf3 server on $Target"; exit 1 }
# finally also runs on Ctrl+C, so the server never stays behind
try {
  # the server opens its port only after it has gone into the background
  Start-Sleep -Seconds 1
  Write-Host "Upload to ${address}: $Time seconds, $Streams connection(s)"
  $up = Get-Speed @()
  Write-Host "Download from ${address}: $Time seconds, $Streams connection(s)"
  $down = Get-Speed @('-R')
  Write-Host ''
  Write-Banner 'Summary'
  Write-Host "Upload:   $up Mbit/s"
  Write-Host "Download: $down Mbit/s"
} finally {
  Write-Host "Stopping the iperf3 server on $Target"
  ssh $Target "kill `$(cat $pidfile) 2> /dev/null; rm -f $pidfile"
}
