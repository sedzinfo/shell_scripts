# .SYNOPSIS
# Runs a command, or a script of this computer, on every machine of your list
# (~\.ssh\machines.txt, the list of setup\ssh_setup_keys.ps1, with the same format), and shows
# what each machine printed and whether it worked there:
#   ssh_run_all.ps1 'sudo apt update && sudo apt full-upgrade -y'
#   ssh_run_all.ps1 'df -h /'
#   ssh_run_all.ps1 uptime
#   ssh_run_all.ps1 -Script setup\apt_upgrade_daily.sh
# Put the command in quotes, as one argument: unquoted, PowerShell would take its options for
# the script's own, as it takes any beginning of an option's name (-y for -Yes).
# It shows the command and the machines, and asks before running it. One machine after the
# other (the default) the command can ask you things, such as the password of sudo or a
# question of apt, and what it prints goes straight to this window; with -Parallel all
# machines run at the same time and nothing can be asked (a sudo that needs a password
# fails), and what each machine printed is shown when all are done, and kept in
# %LOCALAPPDATA%\ssh_run_all until the next run. The logins must not ask for a password:
# setup\ssh_setup_keys.ps1 sets that up, and a machine that asks is skipped.
#   ssh_run_all.ps1 [options] command
#   -List ~\servers.txt   another list of machines
#   -Parallel             all machines at the same time
#   -Yes                  runs without asking first
#   -Script file          instead of a command, a script of this computer, which bash runs there
#                         (no copy of it is needed there). Its arguments come after the file
#                         (one with spaces in quotes): -Script setup\apt_upgrade_daily.sh --remove
#                         Started with powershell -File, such as in the Task Scheduler, PowerShell
#                         keeps a --yes among them for itself: use -Command instead, as in
#                         powershell -Command "ssh_run_all.ps1 -Yes -Script file.sh --yes"
# The exit code is 1 if the command failed on a machine, or a machine could not be reached or
# asked for a password.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Command,
  [string]$List,
  [switch]$Parallel,
  [switch]$Yes,
  [string]$Script
)

# the functions that several scripts share
try { . "$PSScriptRoot/lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# anything but y/yes is no. Not Read-Host: in PowerShell on Linux and macOS it keeps
# reading the terminal afterwards, and what you then type for ssh (a password) is lost
# (this Test-Yes replaces the one of lib\helpers.ps1)
function Test-Yes([string]$question) {
  Write-Host "$question [y/N]: " -NoNewline
  $answer = [Console]::ReadLine()
  return $answer -match '^\s*y(es)?\s*$'
}

# the command as one argument, in quotes: words of a command without them can be taken for the
# script's options (a -y for -Yes, which runs without asking, a -s for -Script). And -Yes and
# -Script written in full, when it can be seen how they were written
if ($Command.Count -gt 1 -and -not $Script) {
  Write-Host "Put the whole command in quotes, its options too, as one argument: ssh_run_all.ps1 'df -h /'"; exit 1
}
if ($Yes -and $MyInvocation.Line -and $MyInvocation.Line -notmatch '(?i)(^|\s)-Yes(\s|:|$)') {
  Write-Host 'Write -Yes in full to run without asking (or put the command in quotes)'; exit 1
}
if ($Script -and $MyInvocation.Line -and $MyInvocation.Line -notmatch '(?i)(^|\s)-Script(\s|:|$)') {
  Write-Host 'Write -Script in full to run a script (or put the command in quotes)'; exit 1
}
# started with powershell -File there is no such line, only the words of the program's command
# line, and PowerShell then takes words with two dashes for options too (--yes for -Yes). So
# each option it found must be there in full: any other was meant for the command or the script
$words = [Environment]::GetCommandLineArgs()
if (-not $MyInvocation.Line -and $words -like '*ssh_run_all.ps1') {
  foreach ($option in $PSBoundParameters.Keys) {
    if ($option -eq 'Command' -or $words -match "^-$option(:|$)") { continue }
    $word = "--$($option.ToLower())"
    $instead = 'put the whole command in quotes'
    if ($Script) { $instead = "start it with -Command: powershell -Command `"ssh_run_all.ps1 -Script file.sh $word`"" }
    Write-Host "Nothing was run: powershell -File takes a $word for -$option, an option of ssh_run_all.ps1."
    Write-Host "Write -$option in full if you want that option; if not, $instead"; exit 1
  }
}
if ($Script) {
  if (-not (Test-Path -LiteralPath $Script -PathType Leaf)) { Write-Host "No such script: $Script"; exit 1 }
  $commandText = Get-RemoteScript $Script $Command
  $shown = ((@($Script) + $Command) -join ' ') + '  (a script of this computer, run there with bash)'
} else {
  $commandText = ($Command -join ' ').Trim()
  if (-not $commandText) {
    Write-Host "Which command? For example: ssh_run_all.ps1 'df -h /'"; exit 1
  }
  # an option it does not take, which PowerShell puts in the command
  if ($commandText -like '-*') { Write-Host "Unknown option: $commandText (help: ssh_run_all.ps1 -?)"; exit 1 }
  $shown = $commandText
}
if (-not $List) { $List = Join-Path (Join-Path $HOME '.ssh') 'machines.txt' }
$List = $List.Trim().Trim('"') -replace '^~', $HOME
if (-not (Test-Path -LiteralPath $List -PathType Leaf)) {
  Write-Host "No list of machines: $List (the top of setup\ssh_setup_keys.ps1 says how to write it)"; exit 1
}
Add-OpenSsh

# the machines of the list, each once, by their Name user@host:port
$machines = @(Read-MachineList $List)
if ($machines.Count -eq 0) { Write-Host "No machines in $List"; exit 1 }

if ($Script) { Write-Host 'Script:   ' -NoNewline } else { Write-Host 'Command:  ' -NoNewline }
Write-Host $shown -ForegroundColor Cyan
Write-Host "Machines: $(($machines | ForEach-Object { $_.Name }) -join ' ')"
if ($Parallel) { Write-Host 'All at the same time (-Parallel): the command cannot ask anything' }
if (-not $Yes) {
  if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to run it'; exit 1 }
  if (-not (Test-Yes "Run it on these $($machines.Count) machines?")) { Write-Host 'Nothing was run'; exit 0 }
}

# the ssh command line for a machine: no password asked, and without ssh's own notes such as
# "Connection to ... closed."
function Get-SshArguments($machine, [string[]]$first) {
  return $first + @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'LogLevel=ERROR') + $machine.Login + @($machine.Destination, $commandText)
}

$ok = @(); $failed = @(); $asks = @(); $unreachable = @()
# what happened on a machine, from its exit code. 255 is the code of ssh when it cannot log
# in, but a command can end with it too: a second login, without the command, tells them
# apart, and says why ssh could not log in
function Write-Outcome($machine, [int]$code, [int]$seconds) {
  if ($code -eq 0) {
    Write-Host "  done in ${seconds}s" -ForegroundColor Green; $script:ok += $machine.Name; return
  }
  if ($code -eq 255) {
    $probe = [IO.Path]::GetTempFileName()
    try {
      $status = Start-Program 'ssh' (@('-n', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'LogLevel=ERROR') +
        $machine.Login + @($machine.Destination, 'exit')) -Output $probe -Wait
      $printed = Read-Output $probe
    } finally {
      Remove-Item -LiteralPath $probe, "$probe.err" -ErrorAction SilentlyContinue
    }
    if ($status -ne 0) {
      if ($printed -match 'Permission denied|No more authentication methods') {
        Write-Host '  asks for a password: skipped (setup\ssh_setup_keys.ps1 sets up the key)' -ForegroundColor Yellow; $script:asks += $machine.Name
      } elseif ($printed -match 'Host key verification failed') {
        Write-Host '  not known yet: log in once with ssh to confirm its fingerprint' -ForegroundColor Yellow; $script:unreachable += $machine.Name
      } else {
        $last = @($printed -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
        Write-Host "  cannot reach it: $last" -ForegroundColor Red; $script:unreachable += $machine.Name
      }
      return
    }
  }
  Write-Host "  failed with exit code $code, after ${seconds}s" -ForegroundColor Red; $script:failed += "$($machine.Name) ($code)"
}

if (-not $Parallel) {
  # straight to this window, with a terminal on the machine when there is one here, so that
  # the command can ask you things
  if ([Console]::IsInputRedirected) { $first = @('-n') } else { $first = @('-t') }
  foreach ($machine in $machines) {
    Write-Host ''
    Write-Banner $machine.Name Cyan
    $start = Get-Date
    # called directly, as only then the terminal is ssh's, so that what you type reaches it
    $arguments = @(Get-SshArguments $machine $first | ForEach-Object { Protect-Argument $_ })
    & ssh @arguments
    $code = $LASTEXITCODE
    Write-Outcome $machine $code ([int]((Get-Date) - $start).TotalSeconds)
  }
} else {
  if ($env:XDG_CACHE_HOME) { $cache = $env:XDG_CACHE_HOME }
  elseif ($env:LOCALAPPDATA) { $cache = $env:LOCALAPPDATA }
  else { $cache = Join-Path $HOME '.cache' }
  $logs = Join-Path $cache 'ssh_run_all'
  if (Test-Path -LiteralPath $logs) { Remove-Item -LiteralPath $logs -Recurse -Force }
  New-Item -ItemType Directory -Path $logs | Out-Null
  $running = @()
  foreach ($machine in $machines) {
    # Windows allows no : in a file name
    $log = Join-Path $logs (($machine.Name -replace '[:\\/]', '_') + '.log')
    $process = Start-Program 'ssh' (Get-SshArguments $machine @('-n')) -Output $log
    $running += [pscustomobject]@{ Machine = $machine; Process = $process; Log = $log; Start = Get-Date; Seconds = 0; Done = $false }
  }
  Write-Host "Running on $(if ($running.Count -eq 1) { '1 machine' } else { '{0} machines' -f $running.Count })..."
  $finished = 0
  while ($finished -lt $running.Count) {
    foreach ($run in $running) {
      if (-not $run.Done -and $run.Process.HasExited) {
        $run.Done = $true; $finished++
        $run.Seconds = [int]((Get-Date) - $run.Start).TotalSeconds
        Write-Host "  $($run.Machine.Name) finished ($finished of $($running.Count))"
      }
    }
    Start-Sleep -Milliseconds 200
  }
  foreach ($run in $running) {
    Write-Host ''
    Write-Banner $run.Machine.Name Cyan
    $printed = Read-Output $run.Log
    if ($printed) { Write-Host $printed.TrimEnd() }
    Write-Outcome $run.Machine $run.Process.ExitCode $run.Seconds
  }
}

Write-Host ''
Write-Banner 'Summary'
if ($ok.Count -gt 0) { Write-Host "Done on: $($ok -join ' ')" -ForegroundColor Green }
if ($failed.Count -gt 0) { Write-Host "Failed on: $($failed -join ' ')" -ForegroundColor Red }
if ($asks.Count -gt 0) { Write-Host "Ask for a password, skipped: $($asks -join ' ')" -ForegroundColor Yellow }
if ($unreachable.Count -gt 0) { Write-Host "Could not reach: $($unreachable -join ' ')" -ForegroundColor Red }
if ($Parallel) { Write-Host "What each machine printed: $logs" }
Write-Host ''
$bad = $failed.Count + $asks.Count + $unreachable.Count
Write-Totals 'machines' $ok.Count $bad 0
if ($bad -gt 0) { exit 1 }
exit 0
