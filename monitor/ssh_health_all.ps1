# .SYNOPSIS
# Health of every machine of your list (~\.ssh\machines.txt, the list of setup\ssh_setup_keys.ps1,
# with the same format), or of the machines named: one table with a line per machine, then a part
# for each machine that has problems, then Summary. Read-only, with no sudo: each machine gets one
# short read-only script over ssh and sends back what it finds, and nothing is changed. The
# machines are Linux machines, checked with the OpenSSH client of Windows.
#   ssh_health_all.ps1 [-List file] [-Strict] [machine ...]
# What it looks at, and when it is a problem (yellow: look at it, red: act):
#   reached     no login, a password asked or an unknown host key: red
#   uptime      shown only
#   load        the 5 minute load per CPU: 1 or more yellow, 2 or more red
#   RAM         used (what is not available): 90% yellow, 95% red
#   disk        each local filesystem (ext4, xfs, btrfs, vfat, ntfs, ...): 90% yellow, 95% red
#   reboot      required: yellow, red after 7 days, with the packages (Ubuntu, Linux Mint). Without
#               update-notifier-common (Raspberry Pi OS): the running kernel is gone from
#               /lib/modules, yellow. "?" where neither can tell
#   updates     pending, from the last apt update: 20 or more yellow; any for security red
#   failed      failed systemd units: any red
#   looping     services that fail and start again and again: systemd started them again 10
#               times or more a day since the boot, on average (its NRestarts): any red
#   systemd     its state: a start that has not finished 30 minutes after the boot never will,
#               and no timer runs until it does: red (yellow in the first 30 minutes)
#   temp        the hottest sensor: 70 C yellow, 80 C red
#   power       Raspberry Pi, from vcgencmd get_throttled (the user must be in the video
#               group): under-voltage or throttling now red, since the boot yellow
#   ntp         the clock is not synced: yellow
#   shiny, apache  where installed: not running red
# Machines named are looked for in the list by their host name, their user@host or their
# line; with none named, all are checked. All at the same time, 8 at a time. The logins must
# not ask for a password (setup\ssh_setup_keys.ps1 sets that up): a machine that asks is red.
#   -List ~\servers.txt   another list of machines
#   -Strict                a yellow finding makes the exit code 1 too
# The exit code is 1 when a machine cannot be reached or has a red problem (with -Strict, a
# yellow one too), so that cron notices. Yellow findings are named in the Summary.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [string]$List,
  [switch]$Strict
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option it does not take stops it here: PowerShell itself puts an unknown -h in $args
foreach ($arg in @($Names) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: ssh_health_all.ps1 -?)"; exit 1 }
}
if (-not $List) { $List = Join-Path (Join-Path $HOME '.ssh') 'machines.txt' }
$List = $List.Trim().Trim('"') -replace '^~', $HOME
if (-not (Test-Path -LiteralPath $List -PathType Leaf)) {
  Write-Host "No list of machines: $List (the top of setup\ssh_setup_keys.ps1 says how to write it)"; exit 1
}
# ssh is the OpenSSH Client, a Windows feature: added when missing, after Windows asks for
# administrator approval. A new program is on the PATH of new windows only: this one gets it too
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'Adding the OpenSSH Client (a Windows feature) ...'
  try {
    Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', 'Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
  } catch { }
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'ssh is needed: Settings > System > Optional features > OpenSSH Client'; exit 1
}
# .NET reads paths from the folder the process started in, not from PowerShell's
$List = (Resolve-Path -LiteralPath $List).ProviderPath

# the script that each machine runs: it prints key=value lines. It is sent as one argument,
# in base64, so that the login shell of the machine and its quoting do not matter (the same
# text as in ssh_health_all.sh)
$snippet = @'
# read-only health check of this machine: prints key=value lines, nothing is changed
export LC_ALL=C
# SSH_HEALTH_ROOT is for the tests of ssh_health_all only: a folder that stands in for / and /proc
root=${SSH_HEALTH_ROOT:-}
echo "name=$(hostname 2> /dev/null)"
now=$(date +%s)
echo "now=$now"
echo "up=$(cut -d. -f1 "$root/proc/uptime")"
read -r load1 load5 load15 _ < "$root/proc/loadavg"
echo "load1=$load1"; echo "load5=$load5"; echo "load15=$load15"
echo "cpus=$(nproc 2> /dev/null || grep -c '^processor' "$root/proc/cpuinfo")"
awk '/^MemTotal:/ {t = $2} /^MemAvailable:/ {a = $2} END {print "mem_total_kb=" t; print "mem_avail_kb=" a}' "$root/proc/meminfo"
# the local disks: mount point, percent used, size and used in KB
timeout 10 df -PTl 2> /dev/null | awk 'NR > 1 && $2 ~ /^(ext[234]|xfs|btrfs|vfat|f2fs|ntfs3?|exfat|zfs|fuseblk|jfs|reiserfs)$/ && !seen[$1]++ {print "disk=" $7 "|" $6 + 0 "|" $3 "|" $4}'
# a reboot is required when the packages left this file. Without update-notifier-common (Raspberry Pi OS)
# it is when the modules of the running kernel are gone from /lib/modules, as after a kernel upgrade
reboot_file="$root/var/run/reboot-required"
if [ -e "$reboot_file" ]; then
  since=$(stat -c %Y "$reboot_file")
  echo "reboot=1"
  echo "reboot_since=$(date -d "@$since" +%d/%m/%Y)"
  echo "reboot_days=$(((now - since) / 86400))"
  [ -r "$reboot_file.pkgs" ] && echo "reboot_pkgs=$(sort -u "$reboot_file.pkgs" | tr '\n' ' ' | sed 's/ $//')"
elif dpkg-query -W -f='${Status}' update-notifier-common 2> /dev/null | grep -q 'ok installed'; then
  echo "reboot=0"
elif [ -d "$root/lib/modules" ] && release=$(uname -r); then
  if [ -d "$root/lib/modules/$release" ]; then echo "reboot=0"; else echo "reboot=1"; echo "reboot_why=kernel"; fi
else
  echo "reboot=?"
fi
# pending updates, from the package lists of the last apt update (a simulation: nothing is installed)
if command -v apt-get > /dev/null; then
  if plan=$(timeout 60 apt-get -s -o Debug::NoLocking=1 dist-upgrade 2> /dev/null); then
    echo "updates=$(grep -c '^Inst ' <<< "$plan")"
    echo "security=$(sed -n 's/^Inst [^(]*(//p' <<< "$plan" | grep -ci 'security')"
  else
    echo "updates=?"; echo "security=?"
  fi
else
  echo "updates=?"; echo "security=?"
fi
if units=$(systemctl --failed --no-legend --plain 2> /dev/null); then
  echo "failed_units=$(awk '{print $1}' <<< "$units" | tr '\n' ' ' | sed 's/ $//')"
else
  echo "failed_units=?"
fi
# the services that systemd started again by itself (Restart=), as unit:times, without those
# that gave up (failed) or were stopped
if list=$(systemctl list-units --type=service --all --no-legend --plain 2> /dev/null); then
  echo "restarts=$(systemctl show -p Id -p NRestarts -p ActiveState $(awk '{print $1}' <<< "$list") 2> /dev/null |
    awk -F= '/^Id=/ {id = $2} /^NRestarts=/ {n = $2} /^ActiveState=/ {s = $2}
      /^$/ {if (n > 0 && s != "failed" && s != "inactive") printf "%s:%s ", id, n; n = 0}
      END {if (n > 0 && s != "failed" && s != "inactive") printf "%s:%s ", id, n}' | sed 's/ $//')"
else
  echo "restarts=?"
fi
# the state of systemd: starting until the start of the machine has finished, and then the
# jobs that are running, which the start waits for
state=$(systemctl is-system-running 2> /dev/null)
echo "systemd=${state:-?}"
if [ "$state" = starting ] || [ "$state" = initializing ]; then
  echo "systemd_waits=$(systemctl list-jobs --no-legend 2> /dev/null | awk '$4 == "running" {printf "%s ", $2}' | sed 's/ $//')"
fi
# the hottest sensor, in whole degrees
temp=$(cat "$root"/sys/class/thermal/thermal_zone*/temp 2> /dev/null | sort -n | tail -n 1)
[ -z "$temp" ] && temp=$(cat "$root"/sys/class/hwmon/hwmon*/temp*_input 2> /dev/null | sort -n | tail -n 1)
if [ -n "$temp" ]; then
  echo "temp_c=$(((temp + 500) / 1000))"
elif command -v vcgencmd > /dev/null; then
  temp=$(vcgencmd measure_temp 2> /dev/null | sed "s/[^0-9.]//g")
  [ -n "$temp" ] && echo "temp_c=$(awk -v t="$temp" 'BEGIN {printf "%d", t + 0.5}')"
fi
# a Raspberry Pi: its model, and the power supply, now and since the boot, from vcgencmd
model=""
[ -r "$root/proc/device-tree/model" ] && model=$(tr -d '\0' < "$root/proc/device-tree/model")
case "$model" in *Raspberry*) echo "pi=$model" ;; *) model="" ;; esac
if [ -n "$model" ] || command -v vcgencmd > /dev/null; then
  value=$(vcgencmd get_throttled 2> /dev/null | cut -d= -f2)
  if [[ "$value" =~ ^0x[0-9a-fA-F]+$ ]]; then
    value=$((value))
    words=(under-voltage frequency-capped throttled temperature-limit)
    now_text=""; boot_text=""
    for bit in 0 1 2 3; do
      (( value >> bit & 1 )) && now_text+="${now_text:+,}${words[$bit]}"
      (( value >> (bit + 16) & 1 )) && boot_text+="${boot_text:+,}${words[$bit]}"
    done
    echo "thr_now=$now_text"; echo "thr_boot=$boot_text"
  else
    echo "thr_now=?"; echo "thr_boot=?"
  fi
fi
echo "ntp=$(timedatectl show -p NTPSynchronized --value 2> /dev/null || true)"
# a service: none when it is not installed, else what systemd says (active, inactive, failed, ...)
service() {
  local key=$1 unit state=none
  shift
  for unit in "$@"; do
    if systemctl list-unit-files "$unit.service" 2> /dev/null | grep -q "^$unit.service"; then
      state=$(systemctl is-active "$unit" 2> /dev/null); break
    fi
  done
  echo "$key=${state:-unknown}"
}
service shiny shiny-server
service apache apache2 httpd
echo "end=1"
'@
$snippet = ($snippet -replace "`r`n", "`n").TrimEnd("`n") + "`n"
$remote = 'echo ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($snippet)) + ' | base64 -d | bash'

# an argument as a program's command line needs it: in double quotes when it has spaces or
# quotes, with the quotes (and the backslashes before them) escaped
function ConvertTo-Argument([string]$value) {
  if ($value -ne '' -and $value -notmatch '[\s"]') { return $value }
  return '"' + (($value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

# starts a program whose output goes to files (Start-Process gives it no terminal, so nothing it
# asks can be answered). Windows PowerShell 5.1 passes arguments to programs in a way of its own
# (it drops empty ones and the quotes inside them), so the command line is written here, the
# same for 5.1 and PowerShell 7. What it prints goes to the file $Output, and its errors to the
# same name with .err. Returns the process, or with -Wait its exit code
function Start-Program([string]$Program, [string[]]$Arguments, [string]$Output, [switch]$Wait) {
  $start = @{
    FilePath     = $Program
    ArgumentList = (($Arguments | ForEach-Object { ConvertTo-Argument $_ }) -join ' ')
    NoNewWindow  = $true
    PassThru     = $true
  }
  if ($Output) { $start.RedirectStandardOutput = $Output; $start.RedirectStandardError = "$Output.err" }
  $process = Start-Process @start
  $null = $process.Handle   # without it Windows PowerShell 5.1 loses the exit code
  if (-not $Wait) { return $process }
  $process.WaitForExit()
  return $process.ExitCode
}

# how ssh resolves a line (with ~\.ssh\config): its User, Host and Port, and the Label
# user@host:port (with the jump host); nothing if ssh does not understand it
function Resolve-Machine($machine) {
  if (-not $machine.Destination) { return $null }
  $out = [IO.Path]::GetTempFileName()
  try {
    if ((Start-Program 'ssh' (@('-G') + $machine.Login + $machine.Destination) -Output $out -Wait) -ne 0) { return $null }
    $settings = @{}
    foreach ($line in [IO.File]::ReadAllLines($out)) {
      $name, $value = $line -split ' ', 2
      if ($name -in 'user', 'hostname', 'port', 'proxyjump', 'proxycommand') { $settings[$name] = $value }
    }
    # with the jump host, as the same address behind two jump hosts is two machines
    $via = ''
    foreach ($name in 'proxyjump', 'proxycommand') {
      if ($settings[$name] -and $settings[$name] -ne 'none') { $via = " via $($settings[$name])" }
    }
    return [pscustomobject]@{
      User = $settings.user; HostName = $settings.hostname; Port = $settings.port
      Label = "$($settings.user)@$($settings.hostname):$($settings.port)$via"
    }
  } finally {
    Remove-Item -LiteralPath $out, "$out.err" -ErrorAction SilentlyContinue
  }
}

# the machines of the list, each once
$machines = @(); $seen = @{}; $lineNumber = 0
foreach ($line in [IO.File]::ReadAllLines($List)) {
  $lineNumber++
  $line = $line.Trim()
  if (-not $line -or $line.StartsWith('#')) { continue }
  $machine = ConvertFrom-MachineLine $line
  $resolved = Resolve-Machine $machine
  if (-not $resolved) { Write-Host "line $lineNumber is not a machine ssh understands, skipped: $line" -ForegroundColor Yellow; continue }
  if ($seen.ContainsKey($resolved.Label)) { continue }
  $seen[$resolved.Label] = $true
  $machine | Add-Member -NotePropertyName Line -NotePropertyValue $line
  $machine | Add-Member -NotePropertyName Resolved -NotePropertyValue $resolved
  $machine | Add-Member -NotePropertyName Name -NotePropertyValue ''
  $machines += $machine
}
if ($machines.Count -eq 0) { Write-Host "No machines in $List"; exit 1 }

# the name of each machine in the table: its host, with the port when that is not 22; the
# whole user@host:port where two machines would have the same name
foreach ($machine in $machines) {
  $machine.Name = $machine.Resolved.HostName
  if ($machine.Resolved.Port -ne '22') { $machine.Name += ':' + $machine.Resolved.Port }
}
# (the short names are kept in Short, so that every machine of a pair gets its label)
foreach ($machine in $machines) { $machine | Add-Member -NotePropertyName Short -NotePropertyValue $machine.Name }
foreach ($machine in $machines) {
  if (@($machines | Where-Object { $_.Short -ceq $machine.Short }).Count -gt 1) { $machine.Name = $machine.Resolved.Label }
}

# the machines to check: those named, or all
$selected = @()
if (-not $Names) {
  $selected = $machines
} else {
  foreach ($want in $Names) {
    $found = $false
    foreach ($machine in $machines) {
      $r = $machine.Resolved
      if ($want -cin @($machine.Name, $r.HostName, $r.Label, $machine.Destination, "$($r.User)@$($r.HostName)", $machine.Line)) {
        $found = $true
        if ($selected -notcontains $machine) { $selected += $machine }
      }
    }
    if (-not $found) { Write-Host "Not in the list: $want"; exit 1 }
  }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ssh_health_all_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null

# logs in to every selected machine and runs the script there, 8 at a time: what it printed goes
# to $tmp\N.out, what ssh said to N.out.err. No terminal, no password, no hanging on a machine
# that waits: after 90 seconds a machine is stopped. Each run gets its Code (255 when ssh could
# not log in, 124 when nothing came back in 90 seconds) and its files
$runs = @(); $index = 0; $running = @(); $finished = $false
foreach ($machine in $selected) {
  $runs += [pscustomobject]@{ Machine = $machine; Out = (Join-Path $tmp "$index.out"); Process = $null; Start = $null; Code = $null }
  $index++
}
Write-Progress -Activity "Checking $(Format-Count $runs.Count 'machine')"
try {
  $waiting = [System.Collections.Queue]::new($runs)
  while ($waiting.Count -gt 0 -or $running.Count -gt 0) {
    while ($waiting.Count -gt 0 -and $running.Count -lt 8) {
      $run = $waiting.Dequeue()
      $arguments = @('-n', '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'ServerAliveInterval=5',
        '-o', 'ServerAliveCountMax=3', '-o', 'LogLevel=ERROR') + $run.Machine.Login + @($run.Machine.Destination, $remote)
      $run.Process = Start-Program 'ssh' $arguments -Output $run.Out
      $run.Start = Get-Date
      $running += $run
    }
    foreach ($run in @($running)) {
      if ($run.Process.HasExited) {
        $run.Code = $run.Process.ExitCode; $running = @($running | Where-Object { $_ -ne $run })
      } elseif (((Get-Date) - $run.Start).TotalSeconds -gt 90) {
        try { $run.Process.Kill() } catch { }
        $run.Code = 124; $running = @($running | Where-Object { $_ -ne $run })
      }
    }
    Start-Sleep -Milliseconds 100
  }
  $finished = $true
} finally {
  Write-Progress -Activity 'Checking' -Completed
  # stopped with Ctrl-C: no ssh is left running, and the folder of the answers goes
  if (-not $finished) {
    foreach ($run in $running) { try { $run.Process.Kill() } catch { } }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}

# the colors of the levels: r red, y yellow, g grey (unknown or nothing), o green
$colors = @{ r = 'Red'; y = 'Yellow'; g = 'DarkGray'; o = 'Green' }

# a number of seconds as 12d 4h, 5h 30m or 7m
function Format-Age([long]$seconds) {
  $d = [math]::Floor($seconds / 86400); $h = [math]::Floor(($seconds % 86400) / 3600); $m = [math]::Floor(($seconds % 3600) / 60)
  if ($d -gt 0) { return "${d}d ${h}h" }
  if ($h -gt 0) { return "${h}h ${m}m" }
  return "${m}m"
}

# a size in KB as GB with one decimal, by whole numbers
function Format-Gb([long]$kb) {
  $t = [long][math]::Floor(($kb * 10 + 524288) / 1048576)
  return '{0}.{1}' -f [math]::Floor($t / 10), ($t % 10)
}


# the columns of the table: title and alignment (l, r); a cell is its text and its level
$titles = 'machine', 'status', 'up', 'load', 'RAM', 'disk', 'mount', 'reboot', 'updates', 'security', 'failed', 'looping', 'systemd', 'temp', 'power', 'ntp', 'shiny', 'apache'
$aligns = 'l', 'l', 'r', 'r', 'r', 'r', 'l', 'l', 'r', 'r', 'r', 'r', 'l', 'r', 'l', 'l', 'l', 'l'
$cells = @{}
# a cell of the table: row (a machine), column, text and level
function Set-Cell([int]$row, [int]$column, [string]$text, [string]$level) { $script:cells["$row,$column"] = @($text, $level) }

# the problems of the machine being judged: level and text
$script:plevels = @(); $script:ptexts = @()
function Add-Problem([string]$level, [string]$text) { $script:plevels += $level; $script:ptexts += $text }

# the cell of a service: running, "-" where it is not installed, red where it stopped
function Set-ServiceCell([int]$row, [int]$column, [string]$state, [string]$name) {
  if ($state -eq 'active') { Set-Cell $row $column 'running' '' }
  elseif ($state -eq 'none' -or -not $state) { Set-Cell $row $column '-' 'g' }
  elseif ($state -eq 'activating') { Set-Cell $row $column 'starting' 'y'; Add-Problem 'y' "$name is starting" }
  else { Set-Cell $row $column 'stopped' 'r'; Add-Problem 'r' "$name is not running ($state)" }
}

# the table row and the problems of the machine in row $row, from what it printed
function Test-Machine([int]$row, [string]$name, [string]$path) {
  $v = @{}; $disks = @()
  foreach ($line in [IO.File]::ReadAllLines($path)) {
    if ($line -cnotmatch '^([a-z_0-9]+)=(.*)$') { continue }
    $value = $Matches[2].TrimEnd("`r")
    if ($Matches[1] -ceq 'disk') { $disks += $value } else { $v[$Matches[1]] = $value }
  }
  $script:plevels = @(); $script:ptexts = @()
  Set-Cell $row 0 $name ''
  # up
  if (Test-Number $v.up) { Set-Cell $row 2 (Format-Age ([long]$v.up)) '' } else { Set-Cell $row 2 '?' 'g' }
  # load: the 5 minute load against the number of CPUs, in hundredths
  $load5 = "$($v.load5)" -replace '\.', ''; $cpus = "$($v.cpus)"
  if ((Test-Number $load5) -and (Test-Number $cpus) -and [long]$cpus -gt 0) {
    $level = ''
    if ([long]$load5 -ge [long]$cpus * 100) { $level = 'y' }
    if ([long]$load5 -ge [long]$cpus * 200) { $level = 'r' }
    Set-Cell $row 3 "$($v.load5)/$cpus" $level
    if ($level) { Add-Problem $level "load is $($v.load5) (5 minutes) on $(Format-Count ([int]$cpus) 'CPU')" }
  } else { Set-Cell $row 3 '?' 'g' }
  # RAM
  if ((Test-Number $v.mem_total_kb) -and (Test-Number $v.mem_avail_kb) -and [long]$v.mem_total_kb -gt 0) {
    $total = [long]$v.mem_total_kb; $used = $total - [long]$v.mem_avail_kb
    $usedPct = [long][math]::Floor(($used * 100 + [math]::Floor($total / 2)) / $total)
    $level = ''
    if ($usedPct -ge 90) { $level = 'y' }
    if ($usedPct -ge 95) { $level = 'r' }
    Set-Cell $row 4 "$usedPct%" $level
    if ($level) { Add-Problem $level "RAM is $usedPct% used ($(Format-Gb $used) of $(Format-Gb $total) GB)" }
  } else { Set-Cell $row 4 '?' 'g' }
  # disk: the fullest filesystem in the table, every one over the limits below it
  $worst = -1; $worstMount = ''
  foreach ($value in $disks) {
    $mount, $pct, $size, $usedKb = $value -split '\|'
    if (-not (Test-Number $pct)) { continue }
    if ([long]$pct -gt $worst) { $worst = [long]$pct; $worstMount = $mount }
    $level = ''
    if ([long]$pct -ge 90) { $level = 'y' }
    if ([long]$pct -ge 95) { $level = 'r' }
    if ($level) {
      $free = [long]$size - [long]$usedKb
      Add-Problem $level "disk $mount is $pct% full ($(Format-Gb $free) GB free of $(Format-Gb ([long]$size)) GB)"
    }
  }
  if ($worst -ge 0) {
    $level = ''
    if ($worst -ge 90) { $level = 'y' }
    if ($worst -ge 95) { $level = 'r' }
    Set-Cell $row 5 "$worst%" $level; Set-Cell $row 6 $worstMount $level
  } else { Set-Cell $row 5 '-' 'g'; Set-Cell $row 6 '' 'g' }
  # reboot
  $reboot = '?'; if ($v.ContainsKey('reboot') -and $v.reboot -ne '') { $reboot = $v.reboot }
  if ($reboot -eq '1' -and $v.reboot_why -eq 'kernel') {
    Set-Cell $row 7 'yes' 'y'
    Add-Problem 'y' 'reboot required: the modules of the running kernel are gone (a kernel upgrade)'
  } elseif ($reboot -eq '1') {
    $days = 0; if (Test-Number $v.reboot_days) { $days = [long]$v.reboot_days }
    $level = 'y'; if ($days -ge 7) { $level = 'r' }
    Set-Cell $row 7 "yes, ${days}d" $level
    $since = '?'; if ($v.reboot_since) { $since = $v.reboot_since }
    $text = "reboot required since $since ($(Format-Count ([int]$days) 'day'))"
    if ($v.reboot_pkgs) { $text += ", for: $($v.reboot_pkgs)" }
    Add-Problem $level $text
  } elseif ($reboot -eq '0') { Set-Cell $row 7 'no' '' }
  else { Set-Cell $row 7 '?' 'g' }
  # updates
  if ((Test-Number $v.updates) -and (Test-Number $v.security)) {
    $level = ''
    if ([long]$v.updates -ge 20) { $level = 'y' }
    Set-Cell $row 8 $v.updates $level
    if ([long]$v.security -gt 0) {
      Set-Cell $row 9 $v.security 'r'
      Add-Problem 'r' "$(Format-Count ([int]$v.updates) 'update') pending, $($v.security) of them for security (from the last apt update)"
    } else {
      Set-Cell $row 9 $v.security ''
      if ($level) { Add-Problem $level "$(Format-Count ([int]$v.updates) 'update') pending (from the last apt update)" }
    }
  } else { Set-Cell $row 8 '?' 'g'; Set-Cell $row 9 '?' 'g' }
  # failed units
  if (-not $v.ContainsKey('failed_units') -or $v.failed_units -eq '?') {
    Set-Cell $row 10 '?' 'g'
  } else {
    $units = @($v.failed_units -split ' ' | Where-Object { $_ })
    $level = ''; if ($units.Count -gt 0) { $level = 'r' }
    Set-Cell $row 10 "$($units.Count)" $level
    if ($units.Count -gt 0) { Add-Problem 'r' "failed units: $($v.failed_units)" }
  }
  # services that fail and start again and again: systemd started them again by itself 10
  # times or more a day since the boot, on average, and they are still at it
  if (-not $v.ContainsKey('restarts') -or $v.restarts -eq '?') {
    Set-Cell $row 11 '?' 'g'
  } else {
    $days = 1
    if ((Test-Number $v.up) -and [long]$v.up -ge 172800) { $days = [long][math]::Floor([long]$v.up / 86400) }
    $looping = @()
    foreach ($word in @($v.restarts -split ' ' | Where-Object { $_ })) {
      $times = $word -replace '^.*:', ''
      if ((Test-Number $times) -and [long]$times -ge $days * 10) {
        $looping += "$($word -replace ':[^:]*$', '') ($(Format-Count ([int]$times) 'restart'))"
      }
    }
    $level = ''; if ($looping.Count -gt 0) { $level = 'r' }
    Set-Cell $row 11 "$($looping.Count)" $level
    if ($looping.Count -gt 0) { Add-Problem 'r' "failing and starting again: $($looping -join ', ')" }
  }
  # systemd: whether the start of the machine has finished. One that has not, 30 minutes after
  # the boot, never will, and no timer runs until it does
  $state = '?'; if ($v.systemd) { $state = $v.systemd }
  if ($state -ceq 'running' -or $state -ceq 'degraded') { Set-Cell $row 12 $state '' }
  elseif ($state -ceq 'starting' -or $state -ceq 'initializing') {
    if ((Test-Number $v.up) -and [long]$v.up -ge 1800) {
      Set-Cell $row 12 'stuck' 'r'
      if ($v.systemd_waits) { $text = "systemd waits for $($v.systemd_waits)" } else { $text = 'systemctl list-jobs shows what systemd waits for' }
      Add-Problem 'r' "its start never finished, so no timer runs (log rotation, apt, cleanups): $text"
    } else { Set-Cell $row 12 'starting' 'y'; Add-Problem 'y' 'its start has not finished yet' }
  }
  elseif ($state -ceq 'maintenance') { Set-Cell $row 12 'maintenance' 'r'; Add-Problem 'r' 'systemd is in maintenance (the rescue or emergency target)' }
  elseif ($state -ceq 'stopping') { Set-Cell $row 12 'stopping' 'y'; Add-Problem 'y' 'it is shutting down' }
  elseif ($state -ceq 'offline') { Set-Cell $row 12 '-' 'g' }
  else { Set-Cell $row 12 '?' 'g' }
  # temperature
  if (Test-Number $v.temp_c) {
    $level = ''
    if ([long]$v.temp_c -ge 70) { $level = 'y' }
    if ([long]$v.temp_c -ge 80) { $level = 'r' }
    Set-Cell $row 13 "$($v.temp_c)C" $level
    if ($level) { Add-Problem $level "temperature is $($v.temp_c) C" }
  } else { Set-Cell $row 13 '-' 'g' }
  # power (Raspberry Pi)
  if (-not $v.ContainsKey('thr_now')) {
    Set-Cell $row 14 '-' 'g'
  } elseif ($v.thr_now -eq '?') {
    Set-Cell $row 14 '?' 'g'
  } elseif ($v.thr_now) {
    Set-Cell $row 14 'now' 'r'
    Add-Problem 'r' "power supply, now: $($v.thr_now -replace ',', ', ')"
    if ($v.thr_boot -and $v.thr_boot -ne $v.thr_now) { Add-Problem 'y' "power supply, since the boot: $($v.thr_boot -replace ',', ', ')" }
  } elseif ($v.thr_boot) {
    Set-Cell $row 14 'since boot' 'y'
    Add-Problem 'y' "power supply, since the boot: $($v.thr_boot -replace ',', ', ')"
  } else { Set-Cell $row 14 'ok' '' }
  # NTP
  if ($v.ntp -eq 'yes') { Set-Cell $row 15 'yes' '' }
  elseif ($v.ntp -eq 'no') { Set-Cell $row 15 'no' 'y'; Add-Problem 'y' 'the clock is not synced (NTP)' }
  else { Set-Cell $row 15 '?' 'g' }
  # the services
  Set-ServiceCell $row 16 $v.shiny 'Shiny Server'
  Set-ServiceCell $row 17 $v.apache 'Apache'
}

# what went wrong with the login, from the exit code and what ssh said
function Get-ReachFailure($run) {
  $err = ''
  if (Test-Path -LiteralPath "$($run.Out).err") { $err = [IO.File]::ReadAllText("$($run.Out).err") }
  $last = @($err -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
  if ($run.Code -eq 124) { return 'no answer in 90 seconds' }
  if ($err -match 'Permission denied|No more authentication methods') { return 'asks for a password (setup\ssh_setup_keys.ps1 sets up the key)' }
  if ($err -match 'Host key verification failed') { return 'not known yet: log in once with ssh to confirm its fingerprint' }
  if ($run.Code -eq 255) { return "cannot reach it: $last" }
  $text = "no answer from the check (exit code $($run.Code))"
  if ($last) { $text += ": $last" }
  return $text
}

$okNames = @(); $problemNames = @(); $warningNames = @(); $lostNames = @()
$problemsOf = @{}; $stateOf = @{}
for ($row = 0; $row -lt $runs.Count; $row++) {
  $run = $runs[$row]; $name = $run.Machine.Name
  $answered = (Test-Path -LiteralPath $run.Out) -and @([IO.File]::ReadAllLines($run.Out) | Where-Object { $_ -ceq 'end=1' -or $_ -ceq "end=1`r" }).Count -gt 0
  if ($answered) {
    Test-Machine $row $name $run.Out
    $problemsOf[$row] = @(for ($n = 0; $n -lt $script:ptexts.Count; $n++) { , @($script:plevels[$n], $script:ptexts[$n]) })
    if ($script:ptexts.Count -eq 0) {
      Set-Cell $row 1 'ok' 'o'; $okNames += $name; $stateOf[$row] = 'ok'
    } else {
      $level = 'y'; if ($script:plevels -contains 'r') { $level = 'r' }
      Set-Cell $row 1 (Format-Count $script:ptexts.Count 'problem') $level; $stateOf[$row] = 'problems'
      if ($level -eq 'r') { $problemNames += $name } else { $warningNames += $name }
    }
  } else {
    $reason = Get-ReachFailure $run
    $status = 'unreachable'
    if ($reason -like 'asks for a password*') { $status = 'asks password' }
    elseif ($reason -like 'not known yet*') { $status = 'unknown host key' }
    elseif ($reason -like 'no answer in*') { $status = 'no answer' }
    Set-Cell $row 0 $name ''; Set-Cell $row 1 $status 'r'
    $problemsOf[$row] = @(, @('r', $reason)); $lostNames += $name; $stateOf[$row] = 'lost'
  }
}

# the table: each column as wide as its longest cell; the text is padded first, then colored
$widths = @()
for ($c = 0; $c -lt $titles.Count; $c++) {
  $w = $titles[$c].Length
  for ($row = 0; $row -lt $runs.Count; $row++) {
    $cell = $cells["$row,$c"]
    if ($cell -and $cell[0].Length -gt $w) { $w = $cell[0].Length }
  }
  $widths += $w
}
$last = $titles.Count - 1
Write-Banner 'Machines'
for ($c = 0; $c -lt $titles.Count; $c++) {
  if ($aligns[$c] -eq 'r') { $text = $titles[$c].PadLeft($widths[$c]) }
  elseif ($c -lt $last) { $text = $titles[$c].PadRight($widths[$c]) }
  else { $text = $titles[$c] }
  if ($c -lt $last) { $text += '  ' }
  Write-Host $text -ForegroundColor DarkGray -NoNewline
}
Write-Host ''
for ($row = 0; $row -lt $runs.Count; $row++) {
  for ($c = 0; $c -lt $titles.Count; $c++) {
    $text = ''; $level = ''
    if ($cells.ContainsKey("$row,$c")) { $text = $cells["$row,$c"][0]; $level = $cells["$row,$c"][1] }
    if ($aligns[$c] -eq 'r') { $text = $text.PadLeft($widths[$c]) }
    elseif ($c -lt $last) { $text = $text.PadRight($widths[$c]) }
    if ($c -lt $last) { $pad = '  ' } else { $pad = '' }
    if ($level) { Write-Host $text -ForegroundColor $colors[$level] -NoNewline } else { Write-Host $text -NoNewline }
    Write-Host $pad -NoNewline
  }
  Write-Host ''
}

# a part for each machine that has problems
for ($row = 0; $row -lt $runs.Count; $row++) {
  if ($stateOf[$row] -eq 'ok') { continue }
  Write-Host ''
  Write-Banner $runs[$row].Machine.Name Cyan
  foreach ($problem in $problemsOf[$row]) { Write-Host "  $($problem[1])" -ForegroundColor $colors[$problem[0]] }
}

Write-Host ''
Write-Banner 'Summary' Cyan
Write-Host "Checked $(Format-Count $runs.Count 'machine')"
if ($okNames.Count -gt 0) { Write-Host "Healthy: $($okNames -join ' ')" -ForegroundColor Green }
if ($warningNames.Count -gt 0) { Write-Host "Warnings on: $($warningNames -join ' ')" -ForegroundColor Yellow }
if ($problemNames.Count -gt 0) { Write-Host "Problems on: $($problemNames -join ' ')" -ForegroundColor Red }
if ($lostNames.Count -gt 0) { Write-Host "Could not check: $($lostNames -join ' ')" -ForegroundColor Red }
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
# red findings and machines that could not be checked make the exit code 1; yellow ones only with -Strict
if ($problemNames.Count -gt 0 -or $lostNames.Count -gt 0 -or ($Strict -and $warningNames.Count -gt 0)) { exit 1 }
exit 0
