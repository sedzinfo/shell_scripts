# .SYNOPSIS
# The devices on the local network: a line for each IP and MAC address, sorted by IP, with
# the maker of the network card (from the MAC) and a name, from DNS or else from the device
# itself over mDNS (name.local) or LLMNR. Windows has no arp-scan, so this pings every
# address of the network at once and then reads the MACs Windows has learned, from its ARP
# table (Get-NetNeighbor): a device that does not answer pings (a Windows PC behind its
# firewall) is there too when Windows knows its MAC. The makers come from the list of the
# IEEE, downloaded once into %LOCALAPPDATA%\lan_devices and again after 30 days.
# With -Watch it scans again and again and marks the devices that came after the first scan
# (new) and those that went (gone: missing from two scans in a row), with a line for each
# under the table.
#   lan_devices.ps1                       one scan of the network of the default gateway
#   lan_devices.ps1 192.168.2.0/24        this network instead (at most a /20: 4094 addresses)
#   lan_devices.ps1 -Interface Wi-Fi      the network of this adapter (its name or number)
#   lan_devices.ps1 -Watch                a scan every 30 seconds; Ctrl+C to stop
#   lan_devices.ps1 -Watch 60             a scan every 60 seconds
#   lan_devices.ps1 -Watch -Log FILE      also add the lines of what came and went to FILE

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Arguments,
  [string]$Interface,
  [switch]$Watch,
  [string]$Log
)

try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# what is given without a name: the network, and with -Watch the seconds between scans
$network = ''
$seconds = 0
if ($Watch) { $seconds = 30 }
foreach ($arg in $Arguments) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: lan_devices.ps1 -?)"; exit 1 }
  elseif ($Watch -and $arg -match '^\d+$') { $seconds = [int]$arg }
  elseif ($arg -match '^\d+\.\d+\.\d+\.\d+(/\d+)?$' -and -not $network) { $network = $arg }
  else { Write-Host "Not a network such as 192.168.2.0/24: $arg"; exit 1 }
}
if ($Watch -and $seconds -le 0) { Write-Host '-Watch takes a number of seconds, not: 0'; exit 1 }
if ($Log -and -not $Watch) {
  Write-Host '-Log goes with -Watch: one scan has nothing that came or went'; exit 1
}
if ($Log) {
  # the full path, as .NET takes a relative one from another folder than PowerShell
  $Log = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Log)
  try { [IO.File]::AppendAllText($Log, '') }
  catch { Write-Host "Cannot write to the log: $Log"; exit 1 }
}
if (-not (Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue)) {
  Write-Host 'This needs Windows 8 or later (Get-NetNeighbor).'; exit 1
}

# an IPv4 address as a number, and back
function ConvertTo-Number([string]$ip) {
  $bytes = ([System.Net.IPAddress]::Parse($ip)).GetAddressBytes()
  return (([long]$bytes[0] * 256 + $bytes[1]) * 256 + $bytes[2]) * 256 + $bytes[3]
}
function ConvertTo-Address([long]$number) {
  return '{0}.{1}.{2}.{3}' -f (($number -shr 24) -band 255), (($number -shr 16) -band 255),
    (($number -shr 8) -band 255), ($number -band 255)
}

# the adapter: the one given, or the one of the default gateway. Its IPv4 address and MAC are
# this machine, which Windows does not have in its ARP table
$config = $null
if ($Interface) {
  $config = Get-NetIPConfiguration |
    Where-Object { $_.InterfaceAlias -eq $Interface -or "$($_.InterfaceIndex)" -eq $Interface } |
    Select-Object -First 1
  if (-not $config) {
    Write-Host "No such network adapter: $Interface (Get-NetIPConfiguration lists them)"; exit 1
  }
} elseif (-not $network) {
  $config = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
  if (-not $config) { Write-Host 'No default gateway: say which adapter with -Interface'; exit 1 }
}
$self_ip = ''
if ($config) {
  $index = $config.InterfaceIndex
  $address = @(Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction Ignore)[0]
  if (-not $address) { Write-Host "$($config.InterfaceAlias) has no IPv4 address"; exit 1 }
  if (-not $network) {
    $network = "$($address.IPAddress)/$($address.PrefixLength)"
    $self_ip = [string]$address.IPAddress
    $self_mac = [string](Get-NetAdapter -InterfaceIndex $index).MacAddress
    $self_mac = ($self_mac -replace '-', ':').ToLower()
  }
  $where_text = "$($config.InterfaceAlias) ($network)"
} else {
  $where_text = $network
}

# every address of the network, without the network's own and its broadcast address
if ($network -notmatch '/') { $network += '/32' }
$prefix = [int]($network -replace '^.*/', '')
if ($prefix -lt 20 -or $prefix -gt 32) {
  Write-Host "At most a /20 (4094 addresses), not: $network"; exit 1
}
$size = [long][math]::Pow(2, 32 - $prefix)
$first = ConvertTo-Number ($network -replace '/.*$', '')
$first -= $first % $size
$numbers = if ($size -le 2) { 0..($size - 1) } else { 1..($size - 2) }
$hosts = @($numbers | ForEach-Object { ConvertTo-Address ($first + $_) })
$wanted = @{}
foreach ($ip in $hosts) { $wanted[$ip] = 1 }

# the makers of network cards by the first 6 hex digits of the MAC, from the list of the IEEE:
# downloaded when there is none, or when it is older than 30 days. Without it, (Unknown)
function Get-Makers {
  $folder = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'lan_devices'
  $file = Join-Path $folder 'oui.csv'
  $old = (Test-Path -LiteralPath $file) -and
    ((Get-Date) - (Get-Item -LiteralPath $file).LastWriteTime).TotalDays -gt 30
  if ($old -or -not (Test-Path -LiteralPath $file)) {
    Write-Host 'Downloading the list of the makers of network cards from the IEEE ...'
    try {
      New-Item -ItemType Directory -Force -Path $folder | Out-Null
      # Windows PowerShell 5.1 may offer only old TLS versions by itself
      [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
      # the IEEE turns away what looks like a browser, as the usual name of PowerShell does
      Invoke-WebRequest -Uri 'https://standards-oui.ieee.org/oui/oui.csv' -OutFile "$file.new" `
        -UseBasicParsing -TimeoutSec 60 -UserAgent 'lan_devices.ps1' -ErrorAction Stop
      Move-Item -LiteralPath "$file.new" -Destination $file -Force
    } catch {
      Write-Host "Could not download it ($($_.Exception.Message))"
      Remove-Item -LiteralPath "$file.new" -ErrorAction SilentlyContinue
    }
  }
  $list = @{}
  if (Test-Path -LiteralPath $file) {
    # MA-L,E44E12,"Name, Inc.",address: the name in quotes when it has a comma
    switch -Regex -File $file {
      '^MA-L,([0-9A-F]{6}),(?:"([^"]*)"|([^,]*))' {
        $list[$Matches[1]] = "$($Matches[2])$($Matches[3])".Trim()
      }
    }
  }
  return $list
}

# the maker of a MAC, or as arp-scan says when it does not know: (Unknown), and (Unknown:
# locally administered) for a MAC a device made up itself (as phones do for each network)
function Get-Maker([string]$mac) {
  $oui = ($mac -replace '[:-]', '').Substring(0, 6).ToUpper()
  if ($makers.ContainsKey($oui)) { return $makers[$oui] }
  if ('2', '6', 'A', 'E' -contains [string]$oui[1]) { return '(Unknown: locally administered)' }
  return '(Unknown)'
}

# a ping to every address at once, 256 at a time, so that Windows asks each for its MAC (ARP)
function Send-Pings {
  for ($i = 0; $i -lt $hosts.Count; $i += 256) {
    $pings = New-Object System.Collections.Generic.List[object]
    $tasks = New-Object System.Collections.Generic.List[System.Threading.Tasks.Task]
    foreach ($ip in $hosts[$i..([math]::Min($i + 255, $hosts.Count - 1))]) {
      $ping = New-Object System.Net.NetworkInformation.Ping
      $pings.Add($ping)
      $tasks.Add($ping.SendPingAsync($ip, 500))
    }
    # a ping that fails (no route, say) makes WaitAll throw; the others are done all the same
    try { [void][System.Threading.Tasks.Task]::WaitAll($tasks.ToArray(), 3000) } catch { }
    foreach ($ping in $pings) { $ping.Dispose() }
  }
}

# one scan: the IPs of the network with the MAC Windows knows for them, and this machine.
# Reachable is a MAC confirmed just now, Stale one that was right a while ago (a device that
# did not answer the ping); Delay and Probe are Windows checking a Stale one again
function Get-Scan {
  Send-Pings
  $states = 'Reachable', 'Stale', 'Delay', 'Probe'
  $found = @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
    $states -contains "$($_.State)" -and $wanted.ContainsKey([string]$_.IPAddress) -and
      (-not $config -or $_.InterfaceIndex -eq $config.InterfaceIndex) -and
      $_.LinkLayerAddress -match '^([0-9A-Fa-f]{2}[-:]){5}[0-9A-Fa-f]{2}$' -and
      $_.LinkLayerAddress -notmatch '^(00[-:]){5}00$|^(FF[-:]){5}FF$'
  } | ForEach-Object {
    $mac = ($_.LinkLayerAddress -replace '-', ':').ToLower()
    [pscustomobject]@{ IP = [string]$_.IPAddress; MAC = $mac }
  })
  if ($self_ip) { $found += [pscustomobject]@{ IP = $self_ip; MAC = $self_mac } }
  return $found
}

# the name a device gives itself, which Avahi asks for on Linux: over mDNS (name.local) or
# LLMNR, both asked at once. The first answer that is a name, not one of the services some
# devices list too (_http._tcp.local). A script block, as it runs on a thread of its own
$own_name = {
  param([string]$ip)
  $parts = $ip.Split('.')
  [array]::Reverse($parts)
  try {
    $answers = Resolve-DnsName -Name (($parts -join '.') + '.in-addr.arpa') -Type PTR -LlmnrOnly -ErrorAction Stop
    foreach ($answer in $answers) {
      if ($answer.Type -eq 'PTR' -and $answer.NameHost -notmatch '^_') { return $answer.NameHost }
    }
  } catch { }
}

# the threads for those lookups, made when the first is needed; none, and so names from DNS
# only, where Resolve-DnsName is not a cmdlet of this PowerShell. A thread has only
# Resolve-DnsName, without the formats and types of PowerShell: with every command it takes
# about a second to start, and the formats and types triple its memory (to 3 MB)
$lookup_pool = $null
function Get-LookupPool {
  if ($null -eq $script:lookup_pool) {
    $type = (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue).ImplementingType
    if (-not $type) { return }
    $session = [initialsessionstate]::CreateDefault2()
    $session.Formats.Clear()
    $session.Types.Clear()
    $session.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateCmdletEntry `
      'Resolve-DnsName', $type, $null))
    $script:lookup_pool = [runspacefactory]::CreateRunspacePool(1, 64, $session, $Host)
    $script:lookup_pool.Open()
  }
  return $script:lookup_pool
}

# the names of the IPs not looked up yet, all at once: from DNS for at most a second, then
# from the devices themselves (above) for at most two seconds more. A DNS answer that is
# only the IP again, as some routers give, is no name. NetBIOS is not asked, as it takes
# five seconds and more. With -Watch, a name still missing is asked for again at each of the
# next 5 scans, as an answer can get lost (mostly over Wi-Fi); then no more, until the
# device comes again. $name_tries: how many times each IP has been asked
$name_tries = @{}
function Update-Names([string[]]$ips) {
  $dns = @{}
  foreach ($ip in $ips) {
    # once for an IP that answers from several MACs
    if ($dns.ContainsKey($ip)) { continue }
    # asked already: again only for a missing name, with -Watch, 5 times at most
    if ($names.ContainsKey($ip) -and ($names[$ip] -or -not $Watch -or $name_tries[$ip] -gt 5)) { continue }
    $name_tries[$ip]++
    $dns[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip)
  }
  if ($dns.Count -eq 0) { return }
  $tasks = [System.Threading.Tasks.Task[]]@($dns.Values)
  try { [void][System.Threading.Tasks.Task]::WaitAll($tasks, 1000) } catch { }
  $asked = @{}
  foreach ($ip in $dns.Keys) {
    $task = $dns[$ip]
    $names[$ip] = ''
    if ($task.Status -eq 'RanToCompletion' -and $task.Result.HostName -ne $ip) {
      $names[$ip] = $task.Result.HostName
    } elseif (Get-LookupPool) {
      $shell = [powershell]::Create()
      $shell.RunspacePool = $script:lookup_pool
      [void]$shell.AddScript($own_name).AddArgument($ip)
      $asked[$ip] = @{ Shell = $shell; Handle = $shell.BeginInvoke() }
    }
  }
  $deadline = (Get-Date).AddSeconds(2)
  foreach ($ip in $asked.Keys) {
    $left = [math]::Max(0, [int](($deadline - (Get-Date)).TotalMilliseconds))
    # one still busy then is left to end by itself, as stopping it would wait for it too
    if ($asked[$ip].Handle.AsyncWaitHandle.WaitOne($left)) {
      $names[$ip] = [string](@($asked[$ip].Shell.EndInvoke($asked[$ip].Handle)) | Select-Object -First 1)
      $asked[$ip].Shell.Dispose()
    }
  }
}

# what each IP and MAC (a key: IP and MAC with a space) has been: its maker, the last scan it
# was in, how many scans in a row it has missed, new, back or gone (nothing: there from the
# start), and when that changed. What came or went in this scan waits in $pending for its line
$makers = Get-Makers
$maker = @{}; $last = @{}; $missed = @{}; $state = @{}; $changed = @{}; $names = @{}
$pending = New-Object System.Collections.Generic.List[string]
$events = New-Object System.Collections.Generic.List[string]
$scans = 0
if ($self_ip) { $names[$self_ip] = "$([Environment]::MachineName) (this machine)" }

# brings the above up to date with a scan made at $now
function Update-State($found, [datetime]$now) {
  $here = @{}
  foreach ($device in $found) {
    $key = "$($device.IP) $($device.MAC)"
    if ($here.ContainsKey($key)) { continue }
    $here[$key] = 1
    $maker[$key] = Get-Maker $device.MAC
    if (-not $last.ContainsKey($key) -and $scans -gt 0) {
      $state[$key] = 'new'; $changed[$key] = $now; $pending.Add("new $key")
    } elseif ($state[$key] -eq 'gone') {
      $state[$key] = 'back'; $changed[$key] = $now; $pending.Add("back $key")
    }
    # a device that came can be another one than before at the same IP: its name again
    if ($changed[$key] -eq $now -and $device.IP -ne $self_ip) {
      $names.Remove($device.IP); $name_tries.Remove($device.IP)
    }
    $last[$key] = $now; $missed[$key] = 0
  }
  foreach ($key in @($last.Keys)) {
    if ($here.ContainsKey($key) -or $state[$key] -eq 'gone') { continue }
    $missed[$key]++
    if ($missed[$key] -ge 2) {
      $state[$key] = 'gone'; $changed[$key] = $now; $pending.Add("gone $key")
    }
  }
}

# one line of what came or went: on the screen, in the log, and printed straight away when
# the output is not a terminal
function Add-Event([string]$line, [datetime]$now) {
  $events.Add("$($now.ToString('HH:mm:ss')) $line")
  if ($Log) { Add-Content -LiteralPath $Log -Value "$($now.ToString('yyyy-MM-dd HH:mm:ss')) $line" }
  if ($Watch -and -not $interactive) { Write-Host "$($now.ToString('HH:mm:ss')) $line" }
}

# the lines of what came and went in this scan
function Write-Events([datetime]$now) {
  foreach ($entry in $pending) {
    $what, $ip, $mac = $entry -split ' '
    $key = "$ip $mac"
    $line = '{0,-4} {1,-15} {2}  {3}' -f $what, $ip, $mac, $maker[$key]
    if ($names[$ip]) { $line += ", $($names[$ip])" }
    if ($what -eq 'gone') { $line += ", last seen $($last[$key].ToString('HH:mm:ss'))" }
    Add-Event $line $now
  }
  $pending.Clear()
}

# one line of the table; the first column, of what came and went, only with -Watch
function Format-Row([string]$mark, [string]$ip, [string]$mac, [string]$maker_name, [string]$name) {
  if ($maker_name.Length -gt 31) { $maker_name = $maker_name.Substring(0, 31) }
  $line = '{0,-16} {1,-17}  {2,-31}  {3}' -f $ip, $mac, $maker_name, $name
  if ($Watch) { $line = '{0,-14}{1}' -f $mark, $line }
  return $line.TrimEnd()
}

# the table of every IP and MAC seen, sorted by IP, and the IP only on the first of its lines
# when it answers from several MACs; then a count and what the marks mean
function Get-Table {
  $ips = @{}; $macs = @{}; $shown = ''; $several = $false
  Format-Row '' 'IP' 'MAC' 'Maker' 'Name'
  $rows = $last.Keys |
    ForEach-Object { $ip, $mac = $_ -split ' '; [pscustomobject]@{ IP = $ip; MAC = $mac } } |
    Sort-Object { [version]$_.IP }, MAC
  foreach ($row in $rows) {
    $key = "$($row.IP) $($row.MAC)"
    $mark = [string]$state[$key]
    # the count is of what is there now, so not of what has gone
    if ($mark -ne 'gone') { $ips[$row.IP] = 1; $macs[$row.MAC] = 1 }
    if ($mark -eq 'new' -or $mark -eq 'back') { $mark += ' ' + $changed[$key].ToString('HH:mm:ss') }
    if ($mark -eq 'gone') { $mark += ' ' + $last[$key].ToString('HH:mm:ss') }
    if ($row.IP -eq $shown) {
      $several = $true
      Format-Row $mark '' $row.MAC $maker[$key] ''
    } else {
      Format-Row $mark $row.IP $row.MAC $maker[$key] $names[$row.IP]
    }
    $shown = $row.IP
  }
  "$($ips.Count) IP addresses, $($macs.Count) MAC addresses (network cards)"
  if ($several) {
    'A line without an IP: the IP above answers from one more MAC. Mostly a machine with'
    'two network cards here (cable and Wi-Fi, both answering for all its IPs); or two'
    'devices with the same IP.'
  }
  if ($Watch) { 'new, back: since then; gone: last seen then (missing from 2 scans in a row)' }
}

# lines of the table in color: what came in green, what went in gray
function Get-Colour([string]$line) {
  if ($line -match '^(new|back) \d') { return 'Green' }
  if ($line -match '^gone \d') { return 'DarkGray' }
  return ''
}
function Write-Lines($lines) {
  foreach ($line in $lines) {
    $colour = Get-Colour $line
    if ($colour) { Write-Host $line -ForegroundColor $colour } else { Write-Host $line }
  }
}

# the screen of -Watch, written over the previous one so that it does not flash, with as
# many of the last lines of what came and went as fit under the table
$previous = 0
function Write-Screen([datetime]$now) {
  $screen = @(
    "Devices on ${where_text}: a scan every $seconds seconds since " +
      "$($started.ToString('HH:mm:ss')), the last at $($now.ToString('HH:mm:ss')); Ctrl+C to stop"
    '#' * 80
    Get-Table
    '#' * 80
  )
  $room = [math]::Max(3, [Console]::WindowHeight - $screen.Count - 1)
  if ($events.Count -eq 0) { $screen += 'Nothing came or went yet' }
  $screen += @($events | Select-Object -Last $room)
  $width = [Console]::WindowWidth - 1
  [Console]::SetCursorPosition(0, 0)
  foreach ($line in $screen) {
    if ($line.Length -gt $width) { $line = $line.Substring(0, $width) }
    $colour = Get-Colour $line
    if ($colour) { [Console]::ForegroundColor = $colour }
    [Console]::WriteLine($line.PadRight($width))
    if ($colour) { [Console]::ResetColor() }
  }
  for ($i = $screen.Count; $i -lt $script:previous; $i++) {
    [Console]::WriteLine(''.PadRight($width))
  }
  $script:previous = $screen.Count
}

$started = Get-Date
$problem = ''
$table_shown = $false
# the screen is cleared only once; when the output goes to a file, the table comes once and
# then only the lines of what came and went
$interactive = $Watch -and -not [Console]::IsOutputRedirected
if ($interactive) {
  Clear-Host
  [Console]::CursorVisible = $false
}
try {
  while ($true) {
    $now = Get-Date
    try {
      $found = @(Get-Scan)
    } catch {
      $found = @()
      $problem = $_.Exception.Message
    }
    # nobody at all (this machine aside) is a network that is down, not every device gone
    if (@($found | Where-Object { $_.IP -ne $self_ip }).Count -eq 0) {
      if (-not $problem) { $problem = 'no device answered' }
      if (-not $Watch) { Write-Host "The scan of $where_text failed: $problem"; exit 1 }
      # a failed scan counts for nothing: no device is missing from it
      Add-Event "scan failed: $problem" $now
    } else {
      Update-State $found $now
      Update-Names @($found | ForEach-Object { $_.IP })
      Write-Events $now
      $scans++
    }
    $problem = ''
    if (-not $Watch) {
      Write-Host "Devices on $where_text, $($now.ToString('HH:mm:ss'))"
      Write-Host ('#' * 80)
      Write-Lines (Get-Table)
      exit 0
    }
    if ($interactive) {
      Write-Screen $now
    } elseif ($scans -eq 1 -and -not $table_shown) {
      Write-Host "Devices on $where_text, $($now.ToString('HH:mm:ss')); below, what comes and goes"
      Write-Lines (Get-Table)
      $table_shown = $true
    }
    Start-Sleep -Seconds $seconds
  }
} finally {
  # the cursor comes back on Ctrl+C
  if ($interactive) { [Console]::CursorVisible = $true }
}
