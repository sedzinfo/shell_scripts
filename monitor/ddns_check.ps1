# .SYNOPSIS
# Checks that dynamic DNS names point at the right public IP address, and that the forwarded
# ports answer from outside. For each name it shows what it resolves to (the A record) from
# the resolver of this system and from the name's own name server, so that a stale cache
# shows; the public address of the network the name should point at; and each port: open,
# refused, or no answer within the timeout.
# The public address is that of this network by default, from api.ipify.org (or, when that
# does not answer, ipv4.icanhazip.com). With -From it is that of another network, asked over
# ssh: the machine there runs curl against the same services. A name of ~\.ssh\machines.txt
# works as well as a login such as 'me@myhost.example.com -p 5000'.
# A check from inside the network that the name points at depends on the router's loopback
# (hairpin NAT): without it the router does not answer its own public address from inside,
# and a port that works from outside shows "no answer". Check from another network then, or
# with -From, from a machine there.
#   ddns_check.ps1                                 the DNS names of ~\.ssh\machines.txt
#   ddns_check.ps1 myhost.example.com              this name (or several)
#   ddns_check.ps1 -Ports 5000,5003,80 myhost.example.com
#   ddns_check.ps1 -From 'me@myhost.example.com -p 5000' myhost.example.com
#   ddns_check.ps1 -From myhost.example.com        the network of that machine of the list
#   ddns_check.ps1 -List ~\servers.txt             another list of machines
#   ddns_check.ps1 -Timeout 10                     seconds a port has to answer (default 5)
# Without -Ports, the ports are the ssh port of the name's line in the list, and 80 and 443.
# Without names, the names are the DNS names of the list (the same format as the one of
# setup\ssh_setup_keys.ps1): not IP addresses, not .local names, not names without a dot,
# and not machines behind a jump host. Another service for the public address:
# $env:DDNS_IP_SERVICES = 'https://one.example https://two.example'
# The ports are tried at the public address, so that they test the router, or at the address
# of the resolver when the public address is unknown. It only reports, and never changes
# anything. The exit code is 1 when a name does not resolve, points elsewhere or its public
# address is unknown, or a port does not answer, and for a wrong option or name.
# Needs ssh for -From or the list (the OpenSSH client of Windows). The name servers are
# asked with Resolve-DnsName (built into Windows; elsewhere with dig) and the public address
# with Invoke-RestMethod, so that it needs no dig and no curl on Windows.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$DnsNames,
  [string]$From,
  [string[]]$Ports,
  [string]$Timeout = '5',
  [string]$List
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$file = Join-Path $HOME '.ssh/machines.txt'
if ($List) { $file = $List }
$listGiven = $PSBoundParameters.ContainsKey('List')
$portText = $Ports -join ','
$names = @()
foreach ($arg in $DnsNames) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: ddns_check.ps1 -?)"; exit 1 }
}
# an option with an empty value is a wrong argument, not the same as no option
foreach ($option in 'From', 'Ports', 'List', 'Timeout') {
  if ($PSBoundParameters.ContainsKey($option) -and -not ($PSBoundParameters[$option] -join '')) {
    Write-Host "-$option needs a value (help: ddns_check.ps1 -?)"; exit 1
  }
}

function Test-IPv4 {
  param([string]$text)
  return $text -match '^([0-9]{1,3}\.){3}[0-9]{1,3}$'
}

if ($portText) {
  if ($portText -notmatch '^[0-9]+(,[0-9]+)*$') {
    Write-Host "Not a list of ports such as 5000,5003,80: $portText"; exit 1
  }
  # a number of 1 to 5 digits (leading zeros allowed), so that no number overflows
  foreach ($port in $portText -split ',') {
    if ($port -notmatch '^0*[1-9][0-9]{0,4}$' -or [int]$port -gt 65535) { Write-Host "Not a port (1 to 65535): $port"; exit 1 }
  }
}
if ($Timeout -notmatch '^0*[1-9][0-9]{0,4}$') {
  Write-Host "-Timeout takes a number of seconds, not: $Timeout"; exit 1
}
$limit = [int]$Timeout
foreach ($arg in $DnsNames) {
  $lower = ($arg -replace '\.$', '').ToLower()
  if ((Test-IPv4 $lower) -or $lower.Contains(':')) { Write-Host "Not a DNS name: $arg (it is an IP address)"; exit 1 }
  if ($lower -notmatch '^[a-z0-9_]([a-z0-9_.-]*[a-z0-9_])?$') { Write-Host "Not a DNS name: $arg"; exit 1 }
  if ($names -notcontains $lower) { $names += $lower }
}
if ($listGiven -and -not (Test-Path -LiteralPath $file -PathType Leaf)) {
  Write-Host "No list of machines: $file (setup\ssh_setup_keys.ps1 -? says how to write it)"; exit 1
}
if ($names.Count -eq 0 -and -not (Test-Path -LiteralPath $file -PathType Leaf)) {
  Write-Host "No names given, and no list of machines: $file (see -?)"; exit 1
}

$ipServices = @('https://api.ipify.org', 'https://ipv4.icanhazip.com')
if ($env:DDNS_IP_SERVICES) {
  $ipServices = @($env:DDNS_IP_SERVICES -split '\s+' | Where-Object { $_ })
  foreach ($url in $ipServices) {
    if ($url -notmatch '^https?://[^''"]+$') { Write-Host "Not an address in DDNS_IP_SERVICES: $url"; exit 1 }
  }
}

$usesSsh = $From -or (Test-Path -LiteralPath $file -PathType Leaf)
# ssh is the OpenSSH Client, a Windows feature: added when missing, after Windows asks for
# administrator approval (as ssh_run_all.ps1 does). A new program is on the PATH of new
# windows only: this one gets it too
if ($usesSsh -and -not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'Adding the OpenSSH Client (a Windows feature) ...'
  try {
    Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', 'Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
  } catch { }
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
    Write-Host 'ssh is needed: Settings > System > Optional features > OpenSSH Client'; exit 1
  }
}
# the name servers are asked with Resolve-DnsName, which Windows has; elsewhere with dig
$hasResolve = [bool](Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)
$hasDig = [bool](Get-Command dig -ErrorAction SilentlyContinue)

# the parts of a line that matter for logging in (port, user, jump host, identity, -o
# settings), and the machine; forwards (-L -R -D), flags such as -N or -t, and a command
# after the machine are left out (the same as in ssh_run_all.ps1)
function ConvertFrom-MachineLine([string]$line) {
  $words = @($line.Trim() -split '\s+')
  if ($words[0] -ceq 'ssh') { $words = @($words | Select-Object -Skip 1) }
  $login = @(); $destination = ''
  for ($i = 0; $i -lt $words.Count; $i++) {
    $word = $words[$i]
    if ($word -cmatch '^-[DLRWwOQS]$') { $i++ }
    elseif ($word -cmatch '^-[DLRWwOQS].') { }
    elseif ($word -cmatch '^-[BbcEeFIiJlmopP]$') { $login += $word, $words[$i + 1]; $i++ }
    elseif ($word -cmatch '^-[BbcEeFIiJlmopP].') { $login += $word }
    elseif ($word -ceq '-4' -or $word -ceq '-6') { $login += $word }
    elseif ($word -like '-*') { }
    elseif (-not $destination) { $destination = $word }
    else { break }
  }
  return [pscustomobject]@{ Login = $login; Destination = $destination }
}

# the machines of the list, as ssh resolves each line (so ~\.ssh\config applies): the line,
# the host name in lower case, the port, and whether there is a jump host
$machines = @()
if (Test-Path -LiteralPath $file -PathType Leaf) {
  # read as UTF-8, as ssh_run_all.ps1 does; .NET reads paths from the folder the process
  # started in, not from PowerShell's
  foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $file).ProviderPath)) {
    $line = $line.Trim()
    if (-not $line -or $line.StartsWith('#')) { continue }
    $machine = ConvertFrom-MachineLine $line
    if (-not $machine.Destination) { continue }
    $resolved = & ssh -G @($machine.Login) $machine.Destination 2> $null
    if ($LASTEXITCODE -ne 0) { continue }
    $settings = @{ jump = $false }
    foreach ($setting in $resolved) {
      $key, $value = "$setting" -split ' ', 2
      if ($key -eq 'hostname') { $settings.hostname = $value.ToLower() }
      if ($key -eq 'port') { $settings.port = $value }
      if ($key -in 'proxyjump', 'proxycommand' -and $value -ne 'none') { $settings.jump = $true }
    }
    $machines += [pscustomobject]@{ Line = $line; HostName = $settings.hostname; Port = $settings.port; Jump = $settings.jump }
  }
}

# without names, the DNS names of the list, each once
if ($names.Count -eq 0) {
  foreach ($machine in $machines) {
    $machineHost = $machine.HostName
    if ($machine.Jump -or (Test-IPv4 $machineHost) -or $machineHost.Contains(':') -or
        -not $machineHost.Contains('.') -or $machineHost.EndsWith('.local')) { continue }
    if ($names -notcontains $machineHost) { $names += $machineHost }
  }
  if ($names.Count -eq 0) {
    Write-Host "No DNS names in $file (IP addresses, .local names and names without a dot are skipped)"; exit 1
  }
}

# the machine of -From: a machine of the list by its name, or else a login as typed
$fromLogin = @(); $fromDestination = ''
if ($From) {
  $fromLine = $From
  foreach ($machine in $machines) {
    if ($machine.HostName -eq $From.ToLower() -or $machine.Line -ceq $From) { $fromLine = $machine.Line; break }
  }
  $parsed = ConvertFrom-MachineLine $fromLine
  $fromLogin = @($parsed.Login); $fromDestination = $parsed.Destination
  if (-not $fromDestination) { Write-Host "Not a machine: $From (see -?)"; exit 1 }
}

# the public address that the names should point at, into $script:expected, with where it
# comes from in $script:expectedFrom; when it cannot be found, $script:expected is empty and
# $script:expectedFrom says why
$script:expected = ''; $script:expectedFrom = ''
function Find-PublicAddress {
  if ($From) {
    $command = ($ipServices | ForEach-Object { "curl -4 -fsS --max-time 10 '$_'" }) -join ' || '
    $errors = [IO.Path]::GetTempFileName()
    try {
      $answer = & ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR @fromLogin $fromDestination $command 2> $errors
      $answer = "$answer" -replace '\s', ''
      if (Test-IPv4 $answer) {
        $script:expected = $answer; $script:expectedFrom = "the network of $From, asked over ssh"
      } else {
        $said = Get-Content -LiteralPath $errors -TotalCount 1
        $script:expectedFrom = "no answer over ssh from ${From}: $said"
      }
    } finally {
      Remove-Item -LiteralPath $errors -ErrorAction SilentlyContinue
    }
    return
  }
  # Windows PowerShell 5.1 does not use TLS 1.2, which most services need, unless told
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $ProgressPreference = 'SilentlyContinue'
  foreach ($url in $ipServices) {
    try {
      $answer = ("$(Invoke-RestMethod -Uri $url -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop)") -replace '\s', ''
      if (Test-IPv4 $answer) {
        $script:expected = $answer; $script:expectedFrom = 'this network, from ' + ($url -replace '^https?://', '')
        return
      }
    } catch { }
  }
  $script:expectedFrom = 'no service answered: ' + (($ipServices | ForEach-Object { $_ -replace '^https://', '' }) -join ' ')
}

# prints rows as a table: the titles in the first row, in grey; the columns named in $right
# (such as 4) right-aligned, as they hold numbers. The first column is the verdict, green for
# ok and open, grey for not checked, red for anything else
function Write-Table($rows, [int[]]$right = @()) {
  $cols = 0
  foreach ($row in $rows) { if ($row.Count -gt $cols) { $cols = $row.Count } }
  $widths = New-Object 'int[]' $cols
  foreach ($row in $rows) {
    for ($i = 0; $i -lt $row.Count; $i++) { if ($row[$i].Length -gt $widths[$i]) { $widths[$i] = $row[$i].Length } }
  }
  $titles = $true
  foreach ($row in $rows) {
    Write-Host '  ' -NoNewline
    for ($i = 0; $i -lt $cols; $i++) {
      $text = $row[$i]
      if ($right -contains ($i + 1)) { $text = $text.PadLeft($widths[$i]) }
      elseif ($i -lt $cols - 1) { $text = $text.PadRight($widths[$i]) }
      $color = ''
      if ($titles) { $color = 'DarkGray' }
      elseif ($i -eq 0) {
        $color = 'Red'
        if ($row[0] -eq 'ok' -or $row[0] -eq 'open') { $color = 'Green' }
        if ($row[0] -eq 'not checked') { $color = 'DarkGray' }
      }
      if ($color) { Write-Host $text -ForegroundColor $color -NoNewline } else { Write-Host $text -NoNewline }
      if ($i -lt $cols - 1) { Write-Host '   ' -NoNewline }
    }
    Write-Host ''
    $titles = $false
  }
}

# The functions up to Get-DnsFacts run in runspaces of their own, one name each: their
# parameters are in a param block, so that their text can be handed over as it is.

# a list of addresses as one line
function Join-Addresses {
  param($ips)
  if (@($ips).Count -eq 0) { return '-' }
  return (@($ips) -join ', ')
}
function Get-SortedAddresses {
  param($ips)
  return @($ips | Where-Object { $_ } | Sort-Object { [version]$_ } | Select-Object -Unique)
}
# the same for a table cell: one address and how many more, so that a round robin name does
# not make a row of hundreds of characters; the public address first when it is in the list
function Join-AddressesShort($ips) {
  $list = @($ips)
  if ($list.Count -le 1) { return (Join-Addresses $list) }
  $first = [string]$list[0]
  if ($script:expected -and $list -contains $script:expected) { $first = $script:expected }
  return "$first (+$($list.Count - 1))"
}

# the IPv4 addresses of a name from the resolver of this system (its cache, the hosts file)
function Get-SystemA {
  param([string]$name)
  try { $found = [System.Net.Dns]::GetHostAddresses($name) } catch { return @() }
  return Get-SortedAddresses ($found | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.IPAddressToString })
}

# the name servers of the zone of a name: those of the name itself, or else of the closest
# parent with some, but never of the top level (com)
function Get-NameServers {
  param([string]$name)
  $zone = $name
  while ($zone.Contains('.')) {
    $found = @()
    if ($hasResolve) {
      try {
        $found = @(Resolve-DnsName -Name $zone -Type NS -DnsOnly -ErrorAction Stop |
          Where-Object { $_.Type -eq 'NS' } | ForEach-Object { $_.NameHost })
      } catch { }
    } elseif ($hasDig) {
      $found = @(& dig +short +time=3 +tries=1 NS $zone 2> $null | Where-Object { $_ -and -not "$_".StartsWith(';') })
    }
    $found = @($found | Where-Object { $_ } | ForEach-Object { "$_".TrimEnd('.') })
    if ($found.Count -gt 0) { return $found }
    $zone = $zone.Substring($zone.IndexOf('.') + 1)
  }
  return @()
}

# asks one name server for the A record of a name: the addresses (Ips) and the name it is an
# alias of (Alias), or nothing when the server does not answer. A server that refuses, fails
# (SERVFAIL) or only refers to another server did not answer: only NOERROR or NXDOMAIN from a
# server that is the authority (flag aa), or with an answer, counts
function Invoke-NameServer {
  param([string]$server, [string]$name)
  $ips = @(); $alias = ''
  if ($hasResolve) {
    try {
      $records = @(Resolve-DnsName -Name $name -Type A -Server $server -DnsOnly -QuickTimeout -ErrorAction Stop)
    } catch {
      # an answer that says there is no such record is an answer; a timeout is not
      if ("$($_.Exception.Message)" -notmatch 'does not exist') { return $null }
      $records = @()
    }
    $ips = @($records | Where-Object { $_.Type -eq 'A' } | ForEach-Object { $_.IPAddress })
    $first = $records | Where-Object { $_.Type -eq 'CNAME' } | Select-Object -First 1
    if ($first) { $alias = "$($first.NameHost)" }
  } else {
    $answer = @(& dig +time=3 +tries=1 +noall +comments +answer "@$server" A $name 2> $null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $text = $answer -join "`n"
    if ($text -notmatch '->>HEADER<<-[^\n]*status: (NOERROR|NXDOMAIN)') { return $null }
    foreach ($line in $answer) {
      $fields = @("$line" -split '\s+')
      if ($fields.Count -lt 5 -or $fields[0].StartsWith(';') -or $fields[2] -ne 'IN') { continue }
      if ($fields[3] -eq 'A' -and (Test-IPv4 $fields[4])) { $ips += $fields[4] }
      if ($fields[3] -eq 'CNAME' -and -not $alias) { $alias = $fields[4] }
    }
    if ($ips.Count -eq 0 -and -not $alias -and $text -notmatch ';; flags:[^;\n]* aa') { return $null }
  }
  return [pscustomobject]@{ Ips = (Get-SortedAddresses $ips); Alias = $alias.TrimEnd('.') }
}

# everything that is looked up for a name: the addresses of the system resolver (SysIps), and
# of the first name server that answers (AuthIps), which one (AuthServer), how it went
# (AuthState: answered, cname, none, down or skipped) and what the table shows (AuthText)
function Get-DnsFacts {
  param([string]$name)
  $sysIps = @(Get-SystemA $name)
  $authIps = @(); $authServer = '-'; $authState = ''; $authText = ''
  if (-not $hasResolve -and -not $hasDig) {
    $authState = 'skipped'; $authText = 'not checked (dig is missing)'
  } else {
    $servers = @(Get-NameServers $name)
    if ($servers.Count -eq 0) {
      $authState = 'none'; $authText = 'no name server found'
    } else {
      $authState = 'down'; $authText = 'no answer'
      foreach ($server in $servers) {
        $answer = Invoke-NameServer $server $name
        if ($null -eq $answer) { continue }
        $authServer = $server; $authState = 'answered'; $authIps = @($answer.Ips)
        if ($authIps.Count -gt 0) { $authText = '' }
        elseif ($answer.Alias) { $authState = 'cname'; $authText = "CNAME $($answer.Alias)" }
        else { $authText = 'no A record' }
        break
      }
    }
  }
  return [pscustomobject]@{ SysIps = $sysIps; AuthIps = $authIps; AuthServer = $authServer; AuthState = $authState; AuthText = $authText }
}

# Get-DnsFacts for each name, up to 8 at a time, in the order of the names
function Get-DnsFactsOf($names) {
  $state = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
  foreach ($function in 'Test-IPv4', 'Join-Addresses', 'Get-SortedAddresses', 'Get-SystemA', 'Get-NameServers', 'Invoke-NameServer', 'Get-DnsFacts') {
    $definition = (Get-Item -LiteralPath "function:$function").Definition
    $state.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($function, $definition)))
  }
  foreach ($variable in 'hasResolve', 'hasDig') {
    $state.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry($variable, (Get-Variable -Name $variable -ValueOnly), '')))
  }
  $pool = [runspacefactory]::CreateRunspacePool(1, 8, $state, $Host)
  $pool.Open()
  $running = @()
  foreach ($name in $names) {
    $shell = [powershell]::Create()
    $shell.RunspacePool = $pool
    [void]$shell.AddScript('param($n) Get-DnsFacts $n').AddArgument($name)
    $running += [pscustomobject]@{ Shell = $shell; Handle = $shell.BeginInvoke() }
  }
  $facts = @()
  foreach ($job in $running) {
    $found = @($job.Shell.EndInvoke($job.Handle))
    $job.Shell.Dispose()
    if ($found.Count -gt 0) { $facts += $found[-1] } else { $facts += $null }
  }
  $pool.Close()
  return $facts
}

# the ports of a name: those given, or the ssh ports of its lines in the list, then 80 and 443
function Get-PortsOf([string]$name) {
  $found = @()
  if ($portText) {
    foreach ($port in $portText -split ',') {
      if ($found -notcontains [string][int]$port) { $found += [string][int]$port }
    }
    return $found
  }
  foreach ($machine in $machines) {
    if ($machine.HostName -eq $name -and $found -notcontains $machine.Port) { $found += $machine.Port }
  }
  foreach ($port in '80', '443') { if ($found -notcontains $port) { $found += $port } }
  return $found
}

$problems = New-Object System.Collections.Generic.List[string]

Write-Banner 'Public address'
Find-PublicAddress
if ($script:expected) {
  Write-Host '  ' -NoNewline
  Write-Host $script:expected -ForegroundColor Green -NoNewline
  Write-Host "   $($script:expectedFrom)"
} else {
  Write-Host "  could not be found, so the names are not compared: $($script:expectedFrom)"
  $problems.Add('public address: could not be found')
}

Write-Banner 'DNS'
$rows = New-Object System.Collections.Generic.List[string[]]
$rows.Add([string[]]('verdict', 'name', 'system resolver', 'name server', 'asked'))
$addresses = @{}
foreach ($name in $names) {
  $sysIps = @(Get-SystemA $name)
  # the first name server that answers
  $authIps = @(); $authServer = '-'; $authState = ''; $authText = ''
  if (-not $hasResolve -and -not $hasDig) {
    $authState = 'skipped'; $authText = 'not checked (dig is missing)'
  } else {
    $servers = @(Get-NameServers $name)
    if ($servers.Count -eq 0) {
      $authState = 'none'; $authText = 'no name server found'
    } else {
      $authState = 'down'; $authText = 'no answer'
      foreach ($server in $servers) {
        $answer = Invoke-NameServer $server $name
        if ($null -eq $answer) { continue }
        $authServer = $server; $authState = 'answered'; $authIps = @($answer.Ips)
        if ($authIps.Count -gt 0) { $authText = Join-Addresses $authIps }
        elseif ($answer.Alias) { $authState = 'cname'; $authText = "CNAME $($answer.Alias)" }
        else { $authText = 'no A record' }
        break
      }
    }
  }
  $verdict = 'ok'; $why = ''
  if ($sysIps.Count -eq 0) {
    $verdict = 'NO ADDRESS'; $why = 'does not resolve'
    if ($authIps.Count -gt 0) { $why += " (the name server says $(Join-Addresses $authIps))" }
  } elseif (-not $script:expected) {
    $verdict = 'UNKNOWN'; $why = 'no public address to compare with'
  } elseif ($sysIps -notcontains $script:expected) {
    if ($authIps.Count -gt 0 -and $authIps -contains $script:expected) {
      $verdict = 'STALE CACHE'; $why = "the resolver answers $(Join-Addresses $sysIps), the name server $($script:expected)"
    } else {
      $verdict = 'WRONG IP'; $why = "points at $(Join-Addresses $sysIps), not $($script:expected)"
    }
  } elseif ($authIps.Count -gt 0 -and $authIps -notcontains $script:expected) {
    $verdict = 'WRONG IP'; $why = "the name server says $(Join-Addresses $authIps), not $($script:expected)"
  } elseif ($authState -eq 'answered' -and $authIps.Count -eq 0) {
    $verdict = 'STALE CACHE'; $why = "the resolver answers $(Join-Addresses $sysIps), the name server has no A record"
  } elseif ($authState -eq 'down') {
    $verdict = 'NS NO ANSWER'; $why = 'no name server answers'
  }
  if ($verdict -ne 'ok') { $problems.Add("${name}: $why") }
  $addresses[$name] = if ($sysIps.Count -gt 0) { [string]$sysIps[0] } else { '' }
  $rows.Add([string[]]($verdict, $name, (Join-Addresses $sysIps), $authText, $authServer))
}
Write-Table $rows

Write-Banner 'Ports'
$jobs = @()
foreach ($name in $names) {
  foreach ($port in (Get-PortsOf $name)) {
    $jobs += [pscustomobject]@{ Name = $name; Address = $addresses[$name]; Port = $port; Client = $null; Wait = $null; Verdict = 'not checked' }
  }
}
# all the connections are started first, and then each is waited for until the same deadline
foreach ($job in $jobs) {
  if (-not $job.Address) { continue }
  $job.Client = New-Object System.Net.Sockets.TcpClient
  $job.Wait = $job.Client.BeginConnect([System.Net.IPAddress]::Parse($job.Address), [int]$job.Port, $null, $null)
}
$deadline = (Get-Date).AddSeconds($limit)
foreach ($job in $jobs) {
  if (-not $job.Client) { continue }
  $left = [int][math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
  if (-not $job.Wait.AsyncWaitHandle.WaitOne($left)) {
    $job.Verdict = 'no answer'
  } else {
    try {
      $job.Client.EndConnect($job.Wait)
      $job.Verdict = 'open'
    } catch {
      $problem = $_.Exception
      if ($problem.InnerException) { $problem = $problem.InnerException }
      if ($problem.SocketErrorCode -eq 'ConnectionRefused') { $job.Verdict = 'refused' } else { $job.Verdict = 'no answer' }
    }
  }
  $job.Client.Close()
}
$rows = New-Object System.Collections.Generic.List[string[]]
$rows.Add([string[]]('verdict', 'name', 'address', 'port'))
foreach ($job in $jobs) {
  if ($job.Verdict -notin 'open', 'not checked') { $problems.Add("$($job.Name): port $($job.Port) $($job.Verdict)") }
  $shown = '-'
  if ($job.Address) { $shown = $job.Address }
  $rows.Add([string[]]($job.Verdict, $job.Name, $shown, [string]$job.Port))
}
Write-Table $rows @(4)

Write-Banner 'Summary'
if ($problems.Count -gt 0) {
  Write-Host "With a problem ($($problems.Count)):"
  foreach ($problem in $problems) { Write-Host "  $problem" }
  exit 1
}
Write-Host 'No problems'
