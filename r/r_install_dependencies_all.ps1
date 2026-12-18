# .SYNOPSIS
# Installs the R packages that the R packages and Shiny apps of Documents\GitHub need, with the
# system packages (apt) those need, into the library of all users
# (/usr/local/lib/R/site-library) of a Linux machine, over ssh. Both you and Shiny Server's user
# (shiny) see that library there, so one copy serves both. It reads the DESCRIPTION files here
# and sends the list there, with lib\r_dependencies_server.sh (the same as for
# r_install_dependencies_all.sh), so that machine needs no copy of the repositories. It shows
# what is missing there and asks before installing; packages that are installed are left as
# they are.
#   r_install_dependencies_all.ps1 'dimitrios@myhost.example.com -p 5000'   in quotes, as one argument
#   r_install_dependencies_all.ps1 -Apps pi@192.168.2.17    only what the Shiny apps need
#   r_install_dependencies_all.ps1 -Check pi@192.168.2.17   only shows what it would install
#   r_install_dependencies_all.ps1 -Yes pi@192.168.2.17     installs without asking first
# Another folder than Documents\GitHub: r_install_dependencies_all.ps1 -Root ~\Projects pi@192.168.2.17
# All: the Depends, Imports, LinkingTo and Suggests of every DESCRIPTION (three folders deep at
# most, as rwf\rwf). -Apps: the Depends and Imports of the Shiny apps that are R packages (a
# folder with app.R and DESCRIPTION), and pkgload, which their app.R loads them with: what a
# Shiny Server needs for r_shiny_deploy_all.ps1. Your own packages (rwf, ...) are left out:
# r_install_all installs those. Windows has no apt and no Shiny Server, so the machine is a
# Linux one, written as after ssh (as in ~\.ssh\machines.txt) or as user@host:port; for the R
# library of this computer, r_install_dependencies.ps1 installs what one repository needs. The
# exit code is 1 if a package could not be installed.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Machine,
  [string]$Root = $env:ROOT,
  [switch]$Apps,
  [switch]$Check,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }
$serverPart = Join-Path $PSScriptRoot '../lib/r_dependencies_server.sh'
if (-not (Test-Path -LiteralPath $serverPart -PathType Leaf)) {
  Write-Host 'lib\r_dependencies_server.sh is missing next to this script'; exit 1
}
$options = @()
if ($Check) { $options += '--check' }
if ($Yes) { $options += '--yes' }

# without a machine: PowerShell on Linux runs the bash script here; Windows has no apt
if (-not $Machine) {
  if ($IsLinux) {
    $bashOptions = @($options)
    if ($Apps) { $bashOptions = @('--apps') + $bashOptions }
    if ($Root) { $env:ROOT = $Root }
    & bash (Join-Path $PSScriptRoot 'r_install_dependencies_all.sh') @bashOptions
    exit $LASTEXITCODE
  }
  Write-Host 'This installs on a Linux machine (apt, Shiny Server): name it, as after ssh:'
  Write-Host '  r_install_dependencies_all.ps1 pi@192.168.2.17'
  Write-Host 'For the R library of this computer: r_install_dependencies.ps1 <repository>'
  exit 1
}
# the machine as one argument: words without quotes can be taken for options of PowerShell
# itself (-p 5000 for -PipelineVariable 5000, and the port would be lost)
$others = @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Machine', 'Root', 'Apps', 'Check', 'Yes' })
if ($Machine.Count -gt 1 -or $others.Count -gt 0) {
  Write-Host "Put the machine in quotes, as one argument: r_install_dependencies_all.ps1 'dimitrios@myhost.example.com -p 5000'"
  exit 1
}
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
  Write-Host 'ssh is missing: Settings > System > Optional features > OpenSSH Client'; exit 1
}

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
if (-not $Root) {
  $Root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $Root -PathType Container)) { $Root = Join-Path $HOME 'GitHub' }
}
$Root = $Root.Trim().Trim('"') -replace '^~', $HOME
# ask for the folder until one that exists is given (~ works, and the quotes of "Copy as path")
while (-not (Test-Path -LiteralPath $Root -PathType Container)) {
  Write-Host "Folder not found: $Root"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Root = Read-Host 'Folder with the repositories (empty to quit)' } catch { exit 1 }
  if (-not $Root) { exit 1 }
  $Root = $Root.Trim().Trim('"') -replace '^~', $HOME
}
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath

# the R packages that a DESCRIPTION names in some fields, without R and the versions; each line
# on its own, as Depends: R (>= 4.1) has no comma at its end
function Get-FieldPackages([string]$description, [string]$fields) {
  $text = ''; $inside = $false
  foreach ($line in Get-Content -LiteralPath $description) {
    if ($line -match '^\S') { $inside = $line -cmatch "^($fields):" }
    if ($inside) { $text += ($line -creplace "^($fields):", '') + "`n" }
  }
  foreach ($item in $text -split "[,`n]") {
    $name = ($item -replace '\(.*', '') -replace '\s', ''
    if ($name -cmatch '^[A-Za-z][A-Za-z0-9.]*$' -and $name -cne 'R') { $name }
  }
}
# the packages that come with R itself
$base = 'base', 'compiler', 'datasets', 'graphics', 'grDevices', 'grid', 'methods', 'parallel', 'splines',
  'stats', 'stats4', 'tcltk', 'tools', 'utils'

# the DESCRIPTION files to read, and the fields
if ($Apps) {
  $descriptions = @(Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name | Where-Object {
      (Test-Path -LiteralPath (Join-Path $_.FullName 'app.R') -PathType Leaf) -and
      (Test-Path -LiteralPath (Join-Path $_.FullName 'DESCRIPTION') -PathType Leaf)
    } | ForEach-Object { Join-Path $_.FullName 'DESCRIPTION' })
  $fields = 'Depends|Imports'
  $what = 'Shiny apps'
} else {
  $skipDirs = '^(\.git|renv|venv|\.venv|node_modules|.*\.Rcheck)$'
  $descriptions = @(Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter DESCRIPTION -File -ErrorAction SilentlyContinue |
      Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skipDirs }) } |
      Sort-Object FullName | ForEach-Object { $_.FullName })
  $fields = 'Depends|Imports|LinkingTo|Suggests'
  $what = 'R packages'
}
if ($descriptions.Count -eq 0) { Write-Host "No $what in $Root"; exit 1 }

# your own packages, which are not on CRAN
$own = @{}
foreach ($description in $descriptions) {
  $name = Get-Field $description 'Package'
  if ($name) { $own[$name] = $true }
}
$needed = @{}
foreach ($description in $descriptions) {
  $packages = @(Get-FieldPackages $description $fields)
  if ($Apps) { $packages = @('pkgload') + $packages }
  foreach ($package in $packages) {
    if ($base -cnotcontains $package) { $needed[$package] = $true }
  }
}
$names = [string[]]@($needed.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
$wanted = @($names | Where-Object { -not $own.ContainsKey($_) })
$ownNeeded = @($names | Where-Object { $own.ContainsKey($_) })
Write-Banner 'Dependencies'
Write-Host "$($descriptions.Count) $what in $Root ($($fields -replace '\|', ' ')): $($wanted.Count) R packages"
if ($ownNeeded.Count -gt 0) {
  Write-Host "Your own, left out (r_install_all installs them): $($ownNeeded -join ' ')" -ForegroundColor DarkGray
}
if ($wanted.Count -eq 0) { Write-Host 'No R packages to install'; exit 0 }

# the parts of the machine's words that matter for logging in (port, user, jump host,
# identity, -o settings), and the machine (the same as in ssh_run_all.ps1)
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
  Write-Host 'Which machine? For example: r_install_dependencies_all.ps1 pi@192.168.2.17'; exit 1
}
# user@host:port, as ssh_run_all.ps1 names the machines, is user@host -p port for ssh
if ($destination -match '^([^@]+@)?([^:@/]+):([0-9]+)$') {
  $destination = $Matches[1] + $Matches[2]
  $login += '-p', $Matches[3]
}

# the part that runs there, packed into one word of letters and digits that every shell passes
# on as it is (gzip, then base64), without the \r of a copy saved with Windows line ends
$bytes = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText((Resolve-Path $serverPart)).Replace("`r", ''))
$memory = New-Object IO.MemoryStream
$gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionMode]::Compress)
$gzip.Write($bytes, 0, $bytes.Length)
$gzip.Close()
$payload = [Convert]::ToBase64String($memory.ToArray())

# a terminal there when this window is one, so that it and sudo can ask there. Called
# directly, so that what you type reaches ssh
if ([Console]::IsInputRedirected) { $tty = '-T' } else { $tty = '-t' }
$remote = "bash -c 'bash <(echo $payload | base64 -d | gunzip) $($options -join ' ') $($wanted -join ',')'"
& ssh $tty -o ConnectTimeout=10 -o LogLevel=ERROR @login $destination $remote
$code = $LASTEXITCODE
# 255 is the code of ssh when it cannot log in
if ($code -eq 255) {
  Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red
}
exit $code
