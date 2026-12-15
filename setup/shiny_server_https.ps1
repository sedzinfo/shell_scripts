# .SYNOPSIS
# Puts Apache in front of a Shiny Server that is already installed on a Linux machine, with
# https: a certificate from Let's Encrypt for the machine's name on the internet, which renews
# itself, and http redirected to https. It sends shiny_server_https.sh, which is next to it, to
# the machine over ssh and runs it there: both do the same, with the same questions, and that
# script says what it changes. It first shows what it would do, and asks before doing it.
#   shiny_server_https.ps1 -Name myhost.example.com pi@192.168.2.17
#   shiny_server_https.ps1 -Name myhost.example.com -HttpsPort 5003 'dimitrios@myhost.example.com -p 5000'
#   shiny_server_https.ps1 -Check -Name myhost.example.com pi@192.168.2.17    only shows what it would do
#   shiny_server_https.ps1 -Yes -Name myhost.example.com pi@192.168.2.17      does it without asking first
# -Name is the machine's name on the internet. Let's Encrypt checks it over port 80, so the
# router must forward its port 80 to port 80 of the machine, now and at each renewal. -HttpsPort
# is the port people use from outside, when the router forwards another one than 443 to port 443
# of the machine. The machine is written as after ssh (in quotes when it has spaces), or as
# user@host:port. ssh is the OpenSSH client of Windows 10 and 11. The exit code is 1 if https
# does not work at the end.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Machine,
  [string]$Name,
  [int]$HttpsPort = 443,
  [switch]$Check,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$script = Join-Path $PSScriptRoot 'shiny_server_https.sh'
if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
  Write-Host "shiny_server_https.sh is not next to this script, in $PSScriptRoot"; exit 1
}
if (-not $Name) {
  Write-Host 'Which name? For example: shiny_server_https.ps1 -Name myhost.example.com pi@192.168.2.17'; exit 1
}
# a name on the internet, and a port: also so that nothing else reaches the command line that
# runs the script on the machine
if ($Name -notmatch '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' -or $Name -notmatch '\.') {
  Write-Host "-Name takes a name such as myhost.example.com, not: $Name"; exit 1
}
if ($HttpsPort -lt 1 -or $HttpsPort -gt 65535) { Write-Host "-HttpsPort takes a port number, not: $HttpsPort"; exit 1 }
$options = @('--name', $Name, '--https-port', $HttpsPort)
if ($Check) { $options += '--check' }
if ($Yes) { $options += '--yes' }

# without a machine: Windows has no Shiny Server; PowerShell on Linux runs the bash script here
if (-not $Machine) {
  if ($IsLinux) { & bash $script @options; exit $LASTEXITCODE }
  Write-Host 'Shiny Server runs on Linux, not Windows: name the machine, as after ssh:'
  Write-Host '  shiny_server_https.ps1 -Name myhost.example.com pi@192.168.2.17'
  exit 1
}
# the machine as one argument: words without quotes can be taken for options of PowerShell
# itself (-p 5000 for -PipelineVariable 5000, and the port would be lost)
$others = @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Machine', 'Name', 'HttpsPort', 'Check', 'Yes' })
if ($Machine.Count -gt 1 -or $others.Count -gt 0) {
  Write-Host "Put the machine in quotes, as one argument: 'dimitrios@myhost.example.com -p 5000'"
  exit 1
}
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'ssh is missing: Settings > System > Optional features > OpenSSH Client'; exit 1
}

# the parts of the machine's words that matter for logging in (port, user, jump host,
# identity, -o settings), and the machine; forwards (-L -R -D) and flags such as -N or -t are
# left out (the same as in ssh_run_all.ps1)
$words = @($Machine[0].Trim() -split '\s+')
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
if (-not $destination) {
  Write-Host 'Which machine? For example: shiny_server_https.ps1 -Name myhost.example.com pi@192.168.2.17'; exit 1
}
# user@host:port, as ssh_run_all.ps1 names the machines, is user@host -p port for ssh
if ($destination -match '^([^@]+@)?([^:@/]+):([0-9]+)$') {
  $destination = $Matches[1] + $Matches[2]
  $login += '-p', $Matches[3]
}

# the bash script, packed into one word of letters and digits that every shell passes on as it
# is (gzip, then base64), without the \r of a copy saved with Windows line ends
$bytes = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText($script).Replace("`r", ''))
$memory = New-Object IO.MemoryStream
$gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionMode]::Compress)
$gzip.Write($bytes, 0, $bytes.Length)
$gzip.Close()
$payload = [Convert]::ToBase64String($memory.ToArray())

# a terminal there when this window is one, so that the script and sudo can ask there;
# bash <(...) runs it with the terminal still free for the questions, and LogLevel=ERROR
# leaves out "Connection to ... closed." at the end. Called directly, so that what you type
# reaches ssh
if ([Console]::IsInputRedirected) { $tty = '-T' } else { $tty = '-t' }
$remote = "bash -c 'bash <(echo $payload | base64 -d | gunzip) $($options -join ' ')'"
& ssh $tty -o ConnectTimeout=10 -o LogLevel=ERROR @login $destination $remote
$code = $LASTEXITCODE
# 255 is the code of ssh when it cannot log in; the script ends with 0 or 1
if ($code -eq 255) {
  Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red
}
exit $code
