# .SYNOPSIS
# How many times a machine lost its internet connection, and how many times its public IP address
# changed. It logs in to the machine over ssh and reads the log of the cron job that keeps its
# FreeDNS name up to date: every few minutes FreeDNS answers with the address it was asked from,
# and a check that could not reach FreeDNS is a disconnection. The machines are Linux machines.
#   ddns_history.ps1                                  every machine of ~\.ssh\machines.txt
#   ddns_history.ps1 myhost.example.com:5000          this machine (or several)
#   ddns_history.ps1 'me@myhost.example.com -p 5000'  a login as you type it after ssh, in quotes
#   ddns_history.ps1 -Days 2                          only the last 2 days
#   ddns_history.ps1 -Log '~/freedns.log'             another log (default /tmp/freedns_*.log)
#   ddns_history.ps1 -List ~\servers.txt              another list of machines
# A machine of the list is named by its host, host:port, user@host or user@host:port: a host name
# that several machines share means all of them. For each machine it shows the disconnections and
# IP changes of each day, when each disconnection was, and the public addresses; the Summary has
# the totals. Checks that fail one after the other are one disconnection.
# The checks are minutes apart, so a shorter disconnection shows only when a check falls in it, or
# as an IP change, and the times are as exact as the checks. It is what this machine saw: when two
# machines of one network do not agree, the trouble is in the network or the machine, not in the
# internet line. A log in /tmp starts again when the machine does.
# The cron line that writes such a log is the one that freedns.afraid.org gives for wget. It only
# reads, and never shows the log itself, which has the key of the DNS name in it. The logins must
# not ask for a password (setup\ssh_setup_keys.ps1 sets that up). The exit code is 1 when a machine
# cannot be reached or has no such log, and for a wrong option or name.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [string]$Days = '0',
  [string]$Log = '/tmp/freedns_*.log',
  [string]$List
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option it does not take stops it here: PowerShell itself puts an unknown -h in $args
foreach ($arg in @($Names) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: ddns_history.ps1 -?; a login with options goes in quotes)"; exit 1 }
}
# an option with an empty value is a wrong argument, not the same as no option
foreach ($option in 'Days', 'Log', 'List') {
  if ($PSBoundParameters.ContainsKey($option) -and -not $PSBoundParameters[$option]) {
    Write-Host "-$option needs a value (help: ddns_history.ps1 -?)"; exit 1
  }
}
if ($Days -ne '0' -and $Days -notmatch '^0*[1-9][0-9]{0,3}$') { Write-Host "-Days takes a number of days, not: $Days"; exit 1 }
$server = Join-Path $PSScriptRoot '../lib/ddns_history_server.sh'
$file = Join-Path $HOME '.ssh/machines.txt'
if ($List) { $file = $List.Trim().Trim('"') -replace '^~', $HOME }
$hasList = Test-Path -LiteralPath $file -PathType Leaf
if (-not $hasList -and ($List -or -not $Names)) {
  Write-Host "No list of machines: $file (setup\ssh_setup_keys.ps1 -? says how to write it)"; exit 1
}
if (-not (Test-Path -LiteralPath $server -PathType Leaf)) { Write-Host "Missing: $server"; exit 1 }
Add-OpenSsh

$machines = @()
if ($hasList) { $machines = @(Read-MachineList $file) }

# the machines to read: all of the list, or those named, which need not be in it
$selected = @()
if (-not $Names) {
  $selected = $machines
  if ($selected.Count -eq 0) { Write-Host "No machines in $file"; exit 1 }
}
foreach ($want in $Names) {
  $found = @($machines | Where-Object {
      $want -cin @($_.Name, $_.HostName, "$($_.HostName):$($_.Port)", "$($_.User)@$($_.HostName)", $_.Destination, $_.Line)
    })
  if ($found.Count -eq 0) {
    $machine = ConvertFrom-MachineName $want
    $resolved = Resolve-Machine $machine
    if (-not $resolved) { Write-Host "Not a machine: $want (help: ddns_history.ps1 -?)"; exit 1 }
    $found = @($machines | Where-Object { $_.Name -ceq $resolved.Name })
    if ($found.Count -eq 0) {
      $found = @([pscustomobject]@{
          Login = $machine.Login; Destination = $machine.Destination; Line = $want; Name = $resolved.Name
          User = $resolved.User; HostName = $resolved.HostName; Port = $resolved.Port
        })
      $machines += $found
    }
  }
  foreach ($machine in $found) { if ($selected -notcontains $machine) { $selected += $machine } }
}

$command = Get-RemoteScript $server @($Log, "$([int]$Days)")

# reads the log of a machine, on a thread of its own: the file with what it printed (Out; what ssh
# said is in the same name with .err) and the exit code (Code; 124 when nothing came back in 90
# seconds, as timeout has it in the bash version). Three tries, as the connection of such a machine
# may be a bad one. The files are read once every ssh has ended: until then, another one that was
# started at the same time can hold them
function Get-AddressLog($machine) {
  $out = Join-Path $tmp ([guid]::NewGuid().ToString('N'))
  $process = Start-Program 'ssh' (@('-n', '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'ConnectionAttempts=3',
      '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=6') + $machine.Login + @($machine.Destination, $command)) -Output $out
  $code = 124
  try {
    if ($process.WaitForExit(90000)) { $process.WaitForExit(); $code = $process.ExitCode }
  } finally {
    # no answer, or stopped with Ctrl+C: no ssh is left running
    if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
  }
  return [pscustomobject]@{ Out = $out; Code = $code }
}
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ddns_history_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
Write-Progress -Activity "Reading the log of $(Format-Count $selected.Count 'machine')"
try {
  $answers = @(foreach ($run in @(Invoke-Parallel 'Get-AddressLog' $selected 'command', 'tmp')) {
      [pscustomobject]@{ Out = [IO.File]::ReadAllLines($run.Out); Err = [IO.File]::ReadAllText("$($run.Out).err"); Code = $run.Code }
    })
} finally {
  Write-Progress -Activity 'Reading' -Completed
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# the rows of the summary, and the machines whose log could not be read, with the reason
$colors = @{ g = 'DarkGray'; r = 'Red'; y = 'Yellow' }
$rows = @(); $lost = @()
for ($i = 0; $i -lt $selected.Count; $i++) {
  $name = $selected[$i].Name; $answer = $answers[$i]
  Write-Banner $name
  $numbers = $null; $reason = ''
  foreach ($line in $answer.Out) {
    $kind, $level, $text = $line -split '\|', 3
    if ($kind -ceq 'line') {
      if ($level) { Write-Host $text -ForegroundColor $colors[$level] } else { Write-Host $text }
    } elseif ($kind -ceq 'problem') {
      $reason = $level
    } elseif ($kind -ceq 'sum') {
      $numbers = @($line -split '\|')
    }
  }
  if ($numbers) { $rows += [pscustomobject]@{ Name = $name; Numbers = $numbers }; continue }
  if (-not $reason) {
    if ($answer.Code -eq 124) { $reason = 'no answer in 90 seconds' }
    elseif ($answer.Code -eq 255) { $reason = (Get-LoginFailure $answer.Err).Reason }
    else { $reason = "could not read the log (exit code $($answer.Code)): $(Get-LastLine $answer.Err)" }
  }
  Write-Host "  $reason" -ForegroundColor Red
  $lost += "${name}: $reason"
}

Write-Banner 'Summary'
if ($rows.Count -gt 0) {
  $width = 7
  foreach ($row in $rows) { if ($row.Name.Length -gt $width) { $width = $row.Name.Length } }
  Write-Host "  $('machine'.PadRight($width))   disconnections   time offline   IP changes   addresses   last address" -ForegroundColor DarkGray
  foreach ($row in $rows) {
    $drops, $offline, $changes, $addresses, $address = $row.Numbers[1..5]
    Write-Host "  $($row.Name.PadRight($width))   " -NoNewline
    Write-Number ([int]$drops) 14 'Red'
    Write-Host "   $($offline.PadLeft(12))   " -NoNewline
    Write-Number ([int]$changes) 10 'Yellow'
    Write-Host "   $($addresses.PadLeft(9))   $address"
  }
}
if ($lost.Count -gt 0) {
  Write-Host "Could not check ($($lost.Count)):"
  foreach ($line in $lost) { Write-Host "  $line" -ForegroundColor Red }
  exit 1
}
exit 0
