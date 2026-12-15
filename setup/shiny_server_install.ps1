# .SYNOPSIS
# Installs Shiny Server, with R and the R packages shiny and rmarkdown, on a Linux machine with
# apt (Linux Mint, Ubuntu, Debian, Raspberry Pi OS), over ssh. Shiny Server runs on Linux only,
# so this sends shiny_server_install.sh, which is next to it, to the machine and runs it there:
# both do the same, with the same questions, and that script says what it installs and from
# where. It first shows what the machine has and what it would install, and asks before
# installing.
#   shiny_server_install.ps1 pi@192.168.2.17
#   shiny_server_install.ps1 'dimitrios@myhost.example.com -p 5000'   in quotes, as one argument
#   shiny_server_install.ps1 -Check pi@192.168.2.17    only shows what it would install
#   shiny_server_install.ps1 -Yes pi@192.168.2.17      installs without asking first
# The machine is written as after ssh (as in ~\.ssh\machines.txt), or as user@host:port. ssh is
# the OpenSSH client of Windows 10 and 11. The exit code is 1 if Shiny Server cannot be installed
# there, or does not run at the end.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Machine,
  [switch]$Check,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$script = Join-Path $PSScriptRoot 'shiny_server_install.sh'
if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
  Write-Host "shiny_server_install.sh is not next to this script, in $PSScriptRoot"; exit 1
}
$options = @()
if ($Check) { $options += '--check' }
if ($Yes) { $options += '--yes' }

# without a machine: Windows has no Shiny Server; PowerShell on Linux runs the bash script here
if (-not $Machine) {
  if ($IsLinux) { & bash $script @options; exit $LASTEXITCODE }
  Write-Host 'Shiny Server runs on Linux, not Windows: name the machine to install it on, as after ssh:'
  Write-Host '  shiny_server_install.ps1 pi@192.168.2.17'
  exit 1
}
# the machine as one argument: words without quotes can be taken for options of PowerShell
# itself (-p 5000 for -PipelineVariable 5000, and the port would be lost)
$others = @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Machine', 'Check', 'Yes' })
if ($Machine.Count -gt 1 -or $others.Count -gt 0) {
  Write-Host "Put the machine in quotes, as one argument: shiny_server_install.ps1 'dimitrios@myhost.example.com -p 5000'"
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
  Write-Host 'Which machine? For example: shiny_server_install.ps1 pi@192.168.2.17'; exit 1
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
