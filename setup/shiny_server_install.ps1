# .SYNOPSIS
# Installs Shiny Server, with R, the R packages shiny and rmarkdown, and typst, on a Linux
# machine with apt (Linux Mint, Ubuntu, Debian, Raspberry Pi OS), over ssh. Shiny Server runs on
# Linux only, so this sends shiny_server_install.sh, which is next to it, to the machine and runs
# it there: both do the same, with the same questions, and that script says what it installs and
# from where. typst, which golemcat draws its PDF report with, comes from GitHub, into
# /usr/local/bin. It first shows what the machine has and what it would install, and asks before
# installing.
#   shiny_server_install.ps1 pi@192.168.2.17
#   shiny_server_install.ps1 'dimitrios@myhost.example.com -p 5000'   in quotes, as one argument
#   shiny_server_install.ps1 -Check pi@192.168.2.17    only shows what it would install
#   shiny_server_install.ps1 -Yes pi@192.168.2.17      installs without asking first
# The machine is written as after ssh (as in ~\.ssh\machines.txt), or as user@host:port. ssh is
# the OpenSSH client of Windows 10 and 11. The exit code is 1 if Shiny Server cannot be installed
# there, or does not run at the end; when typst cannot be installed, it only warns.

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

$target = ConvertFrom-MachineName $Machine[0]
if (-not $target.Destination) {
  Write-Host 'Which machine? For example: shiny_server_install.ps1 pi@192.168.2.17'; exit 1
}
Invoke-RemoteScript $target $script $options
$code = $LASTEXITCODE
# 255 is the code of ssh when it cannot log in; the script ends with 0 or 1
if ($code -eq 255) {
  Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red
}
exit $code
