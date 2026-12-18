# .SYNOPSIS
# The health of every drive of this machine, one row per drive: kind, size, the SMART result,
# temperature, hours on, wear (the share of the rated writes used, and the spare blocks
# left), reallocated, pending and uncorrectable sectors, media and interface errors, and the
# result of the last self-test. Problems are yellow or red, with a line that says what they
# mean. No serial numbers are shown. It only reports: the exit code is 1 when a drive fails,
# so that the Task Scheduler notices. Warning signs, and drives that could not be read, leave
# it 0 unless -Strict is given.
#   hw_disks.ps1                  every drive
#   hw_disks.ps1 0 2              only these drives (the numbers Get-PhysicalDisk shows)
#   hw_disks.ps1 -Strict          warning signs and unread drives are an error too
# In a PowerShell run as administrator, smartctl reads the drives, with all the counters
# (smartmontools, installed with winget when missing); it gets 60 seconds for each question,
# and a drive that does not answer in time shows unread. Otherwise Windows is asked
# (Get-PhysicalDisk and Get-StorageReliabilityCounter): the health, temperature, hours, wear
# and uncorrected errors, but no sector counts and no self-test; some drives give less
# without administrator. A USB drive that smartctl does not know is tried again with -d sat.
# An SD card (or eMMC chip) has no SMART: it is listed as such.
# Red (a failing drive): SMART result FAILED; an NVMe critical warning; wear 90% or more;
# spare blocks at or below the drive's own limit; 100 or more reallocated sectors; any
# pending or uncorrectable sector; any NVMe media error; a failed last self-test;
# 60 C or more on a hard disk, 80 C or more on an SSD.
# Yellow (a warning sign): wear 80% or more; spare blocks below 80%; 1 to 99 reallocated
# sectors; any interface (CRC) error of a SATA drive; 50 C or more on a hard disk, 70 C or
# more on an SSD; a drive that could not be read.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Drives,
  [switch]$Strict
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$names = @()
foreach ($arg in $Drives) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: hw_disks.ps1 -?)"; exit 1 }
  $names += $arg
}

if (-not (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
  Write-Host 'This needs Windows 8 or later (Get-PhysicalDisk).'; exit 1
}

$units = @{ 'T' = 1TB; 'G' = 1GB; 'M' = 1MB; 'K' = 1KB }
$invariant = [Globalization.CultureInfo]::InvariantCulture

# a size as lsblk shows it: 931.5G, 256M
function Format-Bytes([double]$bytes) {
  foreach ($unit in 'T', 'G', 'M', 'K') {
    if ($bytes -ge $units[$unit]) {
      return ([math]::Floor($bytes / $units[$unit] * 10 + 0.5) / 10).ToString('0.#', $invariant) + $unit
    }
  }
  return "${bytes}B"
}

# whole drives, not their partitions; no empty card readers or virtual disks (VHD files). Not
# from Get-Disk, which leaves out dynamic disks and those of a storage pool. The DeviceId is the
# number N of \\.\PhysicalDriveN
$all = @(Get-PhysicalDisk | Where-Object { $_.Size -gt 0 -and $_.BusType -ne 'File Backed Virtual' -and $_.DeviceId -match '^\d+$' } |
  Select-Object *, @{ Name = 'Number'; Expression = { [int]$_.DeviceId } }, @{ Name = 'Source'; Expression = { $_ } } | Sort-Object Number)
if ($names.Count -eq 0) {
  $disks = $all
} else {
  $disks = @()
  foreach ($arg in $names) {
    # 1, PhysicalDrive1 or \\.\PhysicalDrive1
    $disk = if ($arg -match '^(?:\\\\\.\\)?(?:PhysicalDrive)?(\d+)$') { $all | Where-Object { $_.Number -eq [int]$Matches[1] } }
    if (-not $disk) { Write-Host "Not a drive: $arg (the numbers are the ones Get-PhysicalDisk shows, such as 0 or 1)"; exit 1 }
    if ($disks.Number -notcontains $disk.Number) { $disks += $disk }
  }
}
if ($disks.Count -eq 0) { Write-Host 'No drives found'; exit 1 }

# whether this PowerShell runs as administrator, which smartctl needs
function Test-Administrator {
  return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# smartctl: on the PATH, or where its installer put it
function Find-Smartctl {
  $found = (Get-Command smartctl -ErrorAction SilentlyContinue).Source
  if (-not $found -and (Test-Path -LiteralPath "$env:ProgramFiles\smartmontools\bin\smartctl.exe")) {
    $found = "$env:ProgramFiles\smartmontools\bin\smartctl.exe"
  }
  return $found
}
$smartctl = Find-Smartctl
# smartctl is installed only in an administrator window, where winget asks nothing more: a
# scheduled task must not wait for a question
if (-not $smartctl -and (Test-Administrator)) {
  Install-Program 'smartmontools.smartmontools'
  $smartctl = Find-Smartctl
}
$smartctl_ok = [bool]($smartctl -and (Test-Administrator))
# a drive that is asleep, failing or behind a bad USB bridge can make smartctl wait for a
# long time: each question gets this many seconds, and an answer that does not come in time
# is read as no answer
$time_limit = 60

# a value as text: a dash when it is not there, true or false for a boolean
function ConvertTo-Text($value) {
  if ($null -eq $value) { return '-' }
  if ($value -is [bool]) { return "$value".ToLower() }
  return "$value"
}

# the fields of a drive, as in hw_disks.sh: whether SMART is there (yes, no, unread), the
# SMART result (true, false, warning), temperature (C), hours on, rotating (yes, no), wear (%
# used), spare blocks (%), their limit (%), NVMe critical warning (bits), reallocated, pending
# and uncorrectable sectors, errors (NVMe media errors, or SATA interface errors), what those
# errors are (media, crc), and the last self-test (passed, failed, running, aborted, none).
# What is not there is a dash
function New-Fields([string]$supported) {
  return [ordered]@{
    Supported = $supported; Passed = '-'; Temp = '-'; Hours = '-'; Rotating = 'no'; Used = '-'; Spare = '-'
    Limit = '-'; Crit = '-'; Realloc = '-'; Pending = '-'; Uncorrectable = '-'; Errors = '-'; ErrKind = 'crc'
    SelfTest = '-'
  }
}

# the last self-test: passed, running, aborted or failed
function Get-SelfTestKind($passed, [string]$text) {
  if ($passed -eq $true) { return 'passed' }
  if ($text -match 'progress') { return 'running' }
  if ($text -match 'abort|interrupt|reset') { return 'aborted' }
  return 'failed'
}

# the attribute of a SATA drive with this id, from the answer of smartctl
function Get-Attribute($json, [int]$id) {
  return $json.ata_smart_attributes.table | Where-Object { $_.id -eq $id } | Select-Object -First 1
}

# the count that an attribute holds in its raw value (the low 32 bits: some drives keep more there)
function Get-RawCount($json, [int]$id) {
  $attribute = Get-Attribute $json $id
  if ($attribute) { return [long]$attribute.raw.value % 4294967296 }
}

# the fields of a drive from the answer of smartctl --json. Wear is read from the one of the
# attributes 231, 233, 202, 177 or 169 that is named for it, as 100 minus its value
function ConvertFrom-Smartctl([string]$text) {
  $fields = New-Fields 'unread'
  try { $json = $text | ConvertFrom-Json } catch { return $fields }
  if (-not $json) { return $fields }
  $has_status = $json.PSObject.Properties.Name -contains 'smart_status'
  $exit_status = [int]$json.smartctl.exit_status
  if ($has_status) { $fields.Supported = 'yes' }
  elseif ([math]::Floor($exit_status / 2) % 2 -eq 1) { $fields.Supported = 'unread' }
  else { $fields.Supported = 'no' }
  $fields.Passed = ConvertTo-Text $json.smart_status.passed
  $fields.Temp = ConvertTo-Text $json.temperature.current
  $fields.Hours = ConvertTo-Text $json.power_on_time.hours
  if ([double]$json.rotation_rate -gt 0) { $fields.Rotating = 'yes' }
  $nvme = $json.nvme_smart_health_information_log
  if ($nvme) {
    $fields.Used = ConvertTo-Text $nvme.percentage_used
    $fields.Spare = ConvertTo-Text $nvme.available_spare
    $fields.Limit = ConvertTo-Text $nvme.available_spare_threshold
    $fields.Crit = ConvertTo-Text $nvme.critical_warning
    $fields.Errors = ConvertTo-Text $nvme.media_errors
    $fields.ErrKind = 'media'
    $test = $json.nvme_self_test_log.table | Select-Object -First 1
    if ($test) { $fields.SelfTest = Get-SelfTestKind ($test.self_test_result.value -eq 0) "$($test.self_test_result.string)" }
    else { $fields.SelfTest = 'none' }
  } else {
    foreach ($id in 231, 233, 202, 177, 169) {
      $wear = Get-Attribute $json $id
      if ($wear -and $wear.name -match 'wear|life|remain') {
        $fields.Used = ConvertTo-Text ([math]::Max(0, [math]::Min(100, 100 - [int]$wear.value)))
        break
      }
    }
    $spare = $json.ata_smart_attributes.table | Where-Object { ($_.id -eq 232 -or $_.id -eq 170) -and $_.name -match 'reserv|spare' } |
      Select-Object -First 1
    if ($spare) { $fields.Spare = ConvertTo-Text $spare.value; $fields.Limit = ConvertTo-Text $spare.thresh }
    $fields.Realloc = ConvertTo-Text (Get-RawCount $json 5)
    $fields.Pending = ConvertTo-Text (Get-RawCount $json 197)
    $fields.Uncorrectable = ConvertTo-Text (Get-RawCount $json 198)
    $fields.Errors = ConvertTo-Text (Get-RawCount $json 199)
    $test = $json.ata_smart_self_test_log.standard.table | Select-Object -First 1
    if ($test) { $fields.SelfTest = Get-SelfTestKind $test.status.passed "$($test.status.string)" }
    else { $fields.SelfTest = 'none' }
  }
  return $fields
}

# what smartctl answers to these arguments, or nothing when the answer does not come in time.
# smartctl is then stopped, but neither it nor its output is waited for: a drive that hangs
# can hold smartctl in Windows, which ends it only when the drive lets go
function Invoke-Smartctl([string]$arguments) {
  $info = New-Object System.Diagnostics.ProcessStartInfo $smartctl, $arguments
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.RedirectStandardOutput = $true; $info.StandardOutputEncoding = [Text.Encoding]::UTF8
  $info.RedirectStandardError = $true
  $text = ''
  try {
    $process = [System.Diagnostics.Process]::Start($info)
    # both are read while it runs, so that a long answer cannot hold it up
    $output = $process.StandardOutput.ReadToEndAsync()
    $null = $process.StandardError.ReadToEndAsync()
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not $output.IsCompleted -and $clock.Elapsed.TotalSeconds -lt $time_limit) { Start-Sleep -Milliseconds 20 }
    if ($output.IsCompleted) { $text = $output.Result }
  } catch {
    # a smartctl that does not start gives no answer either
  } finally {
    # out of time, or Ctrl+C
    if (-not $text) { try { $process.Kill() } catch { } }
  }
  return $text
}

# the fields of a drive from smartctl; a USB drive that gives no SMART is asked again as a
# SATA drive (-d sat), as most USB bridges need
function Get-SmartctlFields($disk, [string]$kind) {
  $device = "/dev/pd$($disk.Number)"
  $fields = ConvertFrom-Smartctl (Invoke-Smartctl "-a --json $device")
  if ($kind -eq 'USB' -and $fields.Supported -ne 'yes') {
    $again = ConvertFrom-Smartctl (Invoke-Smartctl "-a --json -d sat $device")
    if ($again.Supported -eq 'yes') { $fields = $again }
  }
  return $fields
}

# the fields of a drive from Windows: its health, and the reliability counters (which need
# administrator on some drives). Windows keeps no sector counts and no self-test log
function Get-WindowsFields($disk) {
  $fields = New-Fields 'no'
  # Windows often gives no health (Unknown, many USB drives) and no counters without
  # administrator: that is unread, not a drive without SMART
  $unread = if (Test-Administrator) { 'no' } else { 'unread' }
  switch ([string]$disk.HealthStatus) {
    'Healthy'   { $fields.Supported = 'yes'; $fields.Passed = 'true' }
    'Warning'   { $fields.Supported = 'yes'; $fields.Passed = 'warning' }
    'Unhealthy' { $fields.Supported = 'yes'; $fields.Passed = 'false' }
  }
  if ($disk.MediaType -eq 'HDD') { $fields.Rotating = 'yes' }
  $counter = $disk.Source | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
  if ($counter) {
    $fields.Supported = 'yes'
    if ([double]$counter.Temperature -gt 0) { $fields.Temp = ConvertTo-Text $counter.Temperature }
    $fields.Hours = ConvertTo-Text $counter.PowerOnHours
    $fields.Used = ConvertTo-Text $counter.Wear
    if ($null -ne $counter.ReadErrorsUncorrected -or $null -ne $counter.WriteErrorsUncorrected) {
      $fields.Errors = ConvertTo-Text ([long]$counter.ReadErrorsUncorrected + [long]$counter.WriteErrorsUncorrected)
      $fields.ErrKind = 'media'
    }
  }
  $fields.Supported = if ($fields.Supported -eq 'no') { $unread } else { $fields.Supported }
  return $fields
}

# NVMe, SSD, HDD, USB drive, or SD card / eMMC
function Get-Kind($disk) {
  switch ([string]$disk.BusType) {
    'NVMe' { return 'NVMe' }
    'SD'   { return 'SD card' }
    'MMC'  { return 'SD card' }
    'USB'  { return 'USB' }
    default { if ($disk.MediaType -eq 'HDD') { return 'HDD' } else { return 'SSD' } }
  }
}

# the problems found: level, drive and what it means. A drive's level is the worst of its problems
$script:problems = @()
$script:level = 0
function Add-Problem([int]$level, [string]$text) {
  $script:problems += [pscustomobject]@{ Level = $level; Drive = $script:name; Text = $text }
  if ($level -gt $script:level) { $script:level = $level }
}

# the level of each cell of the row (0 none, 1 yellow, 2 red, 3 grey), and the problems, of one drive
function Test-Drive($f, [string]$kind) {
  $script:level = 0
  $l = @{ smart = 0; temp = 0; used = 0; spare = 0; real = 0; pend = 0; unc = 0; err = 0; self = 0 }
  if ($f.Supported -eq 'no') { $l.smart = 3; return $l }
  if ($f.Supported -eq 'unread') {
    $l.smart = 1; $script:level = 1
    if ($smartctl_ok) { Add-Problem 1 'SMART could not be read: smartctl gave no usable answer.' }
    return $l
  }
  if ((Test-Number $f.Crit) -and [int]$f.Crit -gt 0) {
    $l.smart = 2
    $crit = [int]$f.Crit
    $words = @()
    foreach ($bit in @(@(1, 'the spare blocks are below their limit'), @(2, 'the temperature is out of range'),
        @(4, 'its reliability is degraded'), @(8, 'it went read-only'), @(16, 'its volatile memory backup failed'))) {
      if ($crit -band $bit[0]) { $words += $bit[1] }
    }
    Add-Problem 2 "The drive gives a critical warning ($($words -join ', ')). Back up its data now."
  } elseif ($f.Passed -eq 'false') {
    $l.smart = 2
    Add-Problem 2 'SMART says the drive is failing. Back up its data now and replace it.'
  } elseif ($f.Passed -eq 'warning') {
    $l.smart = 1
    Add-Problem 1 'The drive reports a health warning. Back up its data and watch it.'
  }
  if (Test-Number $f.Temp) {
    $temp = [int]$f.Temp
    $warm = 70; $hot = 80
    if ($f.Rotating -eq 'yes' -or $kind -eq 'HDD') { $warm = 50; $hot = 60 }
    if ($temp -ge $hot) {
      $l.temp = 2; Add-Problem 2 "It is at $temp C, too hot for a drive. Check the airflow and the fans."
    } elseif ($temp -ge $warm) {
      $l.temp = 1; Add-Problem 1 "It is at $temp C, hotter than it should be. Check the airflow and the fans."
    }
  }
  if (Test-Number $f.Used) {
    $used = [int]$f.Used
    if ($used -ge 90) {
      $l.used = 2; Add-Problem 2 "$used% of its rated writes are used. Replace it soon, and keep a backup."
    } elseif ($used -ge 80) {
      $l.used = 1; Add-Problem 1 "$used% of its rated writes are used. Plan to replace it."
    }
  }
  if (Test-Number $f.Spare) {
    $spare = [int]$f.Spare
    if ((Test-Number $f.Limit) -and $spare -le [int]$f.Limit) {
      $l.spare = 2
      Add-Problem 2 "Only $spare% of its spare blocks are left (limit $($f.Limit)%). It is wearing out: back it up and replace it."
    } elseif ($spare -lt 80) {
      $l.spare = 1; Add-Problem 1 "$spare% of its spare blocks are left. It is wearing out: plan to replace it."
    }
  }
  if ((Test-Number $f.Realloc) -and [long]$f.Realloc -gt 0) {
    if ([long]$f.Realloc -ge 100) {
      $l.real = 2; Add-Problem 2 "Sectors moved to spare ones: $($f.Realloc). The surface is failing: back it up and replace it."
    } else {
      $l.real = 1; Add-Problem 1 "Sectors moved to spare ones: $($f.Realloc). Watch it: when the number grows, replace the drive."
    }
  }
  if ((Test-Number $f.Pending) -and [long]$f.Pending -gt 0) {
    $l.pend = 2
    Add-Problem 2 "Sectors waiting to be moved: $($f.Pending). Their data cannot be read now. Back it up and replace the drive."
  }
  if ((Test-Number $f.Uncorrectable) -and [long]$f.Uncorrectable -gt 0) {
    $l.unc = 2
    Add-Problem 2 "Sectors that cannot be read or corrected: $($f.Uncorrectable). Back it up and replace the drive."
  }
  if ((Test-Number $f.Errors) -and [long]$f.Errors -gt 0) {
    if ($f.ErrKind -eq 'media') {
      $l.err = 2; Add-Problem 2 "Media errors (data the flash could not keep): $($f.Errors). Back it up and replace the drive."
    } else {
      $l.err = 1; Add-Problem 1 "Interface errors: $($f.Errors), on the cable and not on the surface. Check the cable and the port."
    }
  }
  if ($f.SelfTest -eq 'failed') {
    $l.self = 2; Add-Problem 2 'The last self-test failed. Back up its data and replace the drive.'
  }
  return $l
}

# a cell of a table: its text, width (0: not padded), alignment (l or r) and level
function New-Cell([int]$width, [string]$align, [int]$level, [string]$text) {
  return [pscustomobject]@{ Width = $width; Align = $align; Level = $level; Text = $text }
}

# the level of a cell that holds a dash: grey
function Get-DashLevel([string]$text, [int]$level) { if ($text -eq '-') { return 3 } else { return $level } }

# a row of cells, two spaces apart; each is padded first and then colored
function Write-Cells($cells) {
  $colors = @{ 1 = 'Yellow'; 2 = 'Red'; 3 = 'DarkGray' }
  for ($i = 0; $i -lt $cells.Count; $i++) {
    $cell = $cells[$i]
    if ($i -gt 0) { Write-Host '  ' -NoNewline }
    $color = ''
    if ($colors.ContainsKey($cell.Level)) { $color = $colors[$cell.Level] }
    Write-Cell $cell.Text $cell.Width $color $cell.Align
  }
  Write-Host ''
}

$rows_one = @(); $rows_two = @(); $unavailable = @()
$healthy = 0; $warnings = 0; $failing = 0; $without = 0; $unread = 0
foreach ($disk in $disks) {
  $script:name = "$($disk.Number)"
  $kind = Get-Kind $disk
  $model = "$($disk.FriendlyName)".Trim()
  if (-not $model) { $model = '-' }
  $size = Format-Bytes $disk.Size
  if ($kind -eq 'SD card') { $f = New-Fields 'no' }
  elseif ($smartctl_ok) { $f = Get-SmartctlFields $disk $kind }
  else { $f = Get-WindowsFields $disk }
  $l = Test-Drive $f $kind

  $smart = '-'
  if ($f.Supported -eq 'yes') {
    switch ($f.Passed) {
      'true'    { $smart = 'PASSED' }
      'false'   { $smart = 'FAILED' }
      'warning' { $smart = 'WARNING' }
      default   { $l.smart = 3 }
    }
  } elseif ($f.Supported -eq 'unread') {
    $smart = 'unread'
  } else {
    $smart = 'no SMART'
    if ($kind -eq 'SD card') { $unavailable += "${script:name}: an SD card has no SMART, so its health cannot be read." }
    elseif ($kind -eq 'USB' -and $smartctl_ok) { $unavailable += "${script:name}: this USB drive gives no SMART data, not even with -d sat." }
    elseif ($kind -eq 'USB') { $unavailable += "${script:name}: this USB drive gives no SMART data." }
    else { $unavailable += "${script:name}: this drive gives no SMART data." }
  }
  if ($f.Supported -ne 'yes') { $f.Temp = '-'; $f.Hours = '-'; $f.SelfTest = '-' }

  if ($f.Supported -eq 'unread') { $unread++ }
  if ($f.Supported -eq 'no') { $without++ }
  elseif ($script:level -eq 0) { $healthy++ }
  elseif ($script:level -eq 1) { $warnings++ }
  else { $failing++ }

  $shown = if ($model.Length -gt 25) { $model.Substring(0, 25) } else { $model }
  $rows_one += , @(
    (New-Cell 9 'l' 0 $script:name), (New-Cell 7 'l' 0 $kind), (New-Cell 7 'r' 0 $size),
    (New-Cell 8 'l' $l.smart $smart), (New-Cell 6 'r' (Get-DashLevel $f.Temp $l.temp) $f.Temp),
    (New-Cell 6 'r' (Get-DashLevel $f.Hours 0) $f.Hours), (New-Cell 0 'l' 0 $shown))
  $rows_two += , @(
    (New-Cell 9 'l' 0 $script:name), (New-Cell 6 'r' (Get-DashLevel $f.Used $l.used) $f.Used),
    (New-Cell 7 'r' (Get-DashLevel $f.Spare $l.spare) $f.Spare),
    (New-Cell 7 'r' (Get-DashLevel $f.Realloc $l.real) $f.Realloc),
    (New-Cell 7 'r' (Get-DashLevel $f.Pending $l.pend) $f.Pending),
    (New-Cell 7 'r' (Get-DashLevel $f.Uncorrectable $l.unc) $f.Uncorrectable),
    (New-Cell 6 'r' (Get-DashLevel $f.Errors $l.err) $f.Errors),
    (New-Cell 0 'l' (Get-DashLevel $f.SelfTest $l.self) $f.SelfTest))
}

function Write-Titles([string[]]$titles, [int[]]$widths, [string[]]$aligns) {
  $parts = @()
  for ($i = 0; $i -lt $titles.Count; $i++) {
    if ($widths[$i] -eq 0) { $parts += $titles[$i] }
    elseif ($aligns[$i] -eq 'r') { $parts += $titles[$i].PadLeft($widths[$i]) }
    else { $parts += $titles[$i].PadRight($widths[$i]) }
  }
  Write-Host ($parts -join '  ') -ForegroundColor DarkGray
}

Write-Banner 'Drives'
Write-Titles @('drive', 'kind', 'size', 'SMART', 'temp C', 'hours', 'model') @(9, 7, 7, 8, 6, 6, 0) @('l', 'l', 'r', 'l', 'r', 'r', 'l')
foreach ($row in $rows_one) { Write-Cells $row }

Write-Banner 'Wear and errors'
Write-Titles @('drive', 'used %', 'spare %', 'realloc', 'pending', 'uncorr', 'errors', 'last self-test') @(9, 6, 7, 7, 7, 7, 6, 0) @('l', 'r', 'r', 'r', 'r', 'r', 'r', 'l')
foreach ($row in $rows_two) { Write-Cells $row }

# the problems, the red ones first
if ($script:problems.Count -gt 0) {
  Write-Banner 'Problems'
  foreach ($problem in $script:problems | Where-Object { $_.Level -eq 2 }) {
    Write-Host ($problem.Drive.PadRight(9) + '  ' + $problem.Text) -ForegroundColor Red
  }
  foreach ($problem in $script:problems | Where-Object { $_.Level -eq 1 }) {
    Write-Host ($problem.Drive.PadRight(9) + '  ' + $problem.Text) -ForegroundColor Yellow
  }
}

Write-Banner 'Summary'
Write-Host ('  ' + (Format-Count $disks.Count 'drive') + ', ') -NoNewline
Write-Number $healthy "$healthy".Length 'Green'
Write-Host ' healthy, ' -NoNewline
Write-Number $warnings "$warnings".Length 'Yellow'
Write-Host ' with a warning, ' -NoNewline
Write-Number $failing "$failing".Length 'Red'
Write-Host ' failing' -NoNewline
if ($without -gt 0) { Write-Host ", $without without SMART" -NoNewline }
Write-Host ''
foreach ($line in $unavailable) { Write-Host "  $line" -ForegroundColor DarkGray }
if ($smartctl_ok) {
  Write-Host '  Read with smartctl' -ForegroundColor DarkGray
} elseif (Test-Administrator) {
  Write-Host '  Read through Windows: no sector counts and no self-tests. Install smartmontools (winget install smartmontools) to read them with smartctl' -ForegroundColor DarkGray
} else {
  Write-Host '  Read through Windows: no sector counts and no self-tests. Run PowerShell as administrator to read them with smartctl' -ForegroundColor DarkGray
}

# one hint, when administrator would read what could not be read
if ($unread -gt 0 -and -not (Test-Administrator)) {
  Write-Host '  The drives that show unread: run PowerShell as administrator to read those too' -ForegroundColor DarkGray
}

# red problems are an error; yellow ones only with -Strict
if ($failing -gt 0 -or ($Strict -and $warnings -gt 0)) { exit 1 }
exit 0
