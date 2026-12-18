# .SYNOPSIS
# Installs the R package of every repository in Documents\GitHub (or the folder given) from
# its folder, also when it is installed already, so that library() loads each package as it
# is now, changes not yet committed included. One after the other, with R CMD INSTALL (what
# devtools::install() does for one package). It lists the packages and asks first.
#   r_install_all.ps1 [folder] [package ...]   every package, or only the ones named
#   r_install_all.ps1 -Yes                     without asking first
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf\rwf).
# A package in two folders (a copy of a repository) is installed once, from the first by
# name. The packages that each one needs must be installed already
# (r_install_dependencies.ps1 installs them). An R session that has loaded a package keeps
# the old version until R is restarted, and while it has loaded the DLL of a package with
# C/C++ code, Windows does not let it be replaced. The exit code is 1 if any failed.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path: a plain word is a package, as a package's name may also be a
# folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: r_install_all.ps1 -?)"; exit 1 }
  $path = $arg.Trim().Trim('"') -replace '^~', $HOME
  if (-not $Root -and ($arg -match '[\\/]|^[A-Za-z]:' -or $arg -in '~', '.', '..')) {
    $Root = $path
  } else {
    $only += $arg
  }
}

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
if (-not $Root) {
  $Root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $Root -PathType Container)) { $Root = Join-Path $HOME 'GitHub' }
}
# ask for the folder until one that exists is given (~ works, and the quotes of "Copy as path")
while (-not (Test-Path -LiteralPath $Root -PathType Container)) {
  Write-Host "Folder not found: $Root"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Root = Read-Host 'Folder with the repositories (empty to quit)' } catch { exit 1 }
  if (-not $Root) { exit 1 }
  $Root = $Root.Trim().Trim('"') -replace '^~', $HOME
}
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\', '/')

# R is needed, so without it it stops
$rscript = Find-Rscript
if (-not $rscript) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'Rscript', '(runs R)', 'RProject.R')
  Install-Program 'RProject.R'
  $rscript = Find-Rscript
  if (-not $rscript) {
    Write-Host 'Install it from https://cran.r-project.org/ or with: winget install RProject.R'; exit 1
  }
}
# R CMD runs through R.exe, which sits next to Rscript.exe
$r = Join-Path (Split-Path -Parent $rscript) 'R.exe'
if (-not (Test-Path -LiteralPath $r)) { $r = Join-Path (Split-Path -Parent $rscript) 'R' }

# the packages: every folder with a DESCRIPTION; a package already found in a folder before
# is skipped, as installing it twice would leave the copy installed last
$dirs = @(); $skipped = @(); $from = @{}
$skipDirs = '^(\.git|renv|venv|\.venv|node_modules|.*\.Rcheck)$'
$descriptions = Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter DESCRIPTION -File -ErrorAction SilentlyContinue |
  Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skipDirs }) } |
  Sort-Object FullName
foreach ($description in $descriptions) {
  $dir = $description.DirectoryName
  $name = Get-Field $description.FullName 'Package'
  if (-not $name) { continue }
  if ($only.Count -gt 0) {
    $folder = Split-Path -Leaf $dir
    if (-not ($only | Where-Object { $_ -ceq $name -or $_ -ceq $folder })) { continue }
  }
  if ($from.ContainsKey($name)) {
    $skipped += "$(Get-Relative $dir) (the same package as $($from[$name]))"; continue
  }
  $from[$name] = Get-Relative $dir
  $dirs += $dir
}
if ($dirs.Count -eq 0) {
  if ($only.Count -gt 0) { Write-Host "No R packages named $($only -join ' ') in $Root" } else { Write-Host "No R packages in $Root" }
  exit 1
}

# the library: the first one R uses, as library() looks there first; when that one is not
# yours to write (R's own, in Program Files), your own, made after the question when missing
$lib = & $rscript -e "lib<-.libPaths()[1]; if(file.access(lib,2)!=0) lib<-Sys.getenv('R_LIBS_USER'); cat(lib)"
if ($LASTEXITCODE -ne 0 -or -not $lib) { Write-Host 'R could not tell its library'; exit 1 }
$lib = [IO.Path]::GetFullPath("$lib")

$packages = $dirs | ForEach-Object { Get-Field (Join-Path $_ 'DESCRIPTION') 'Package' }
Write-Banner 'Packages'
Write-Host "$($dirs.Count) package(s) in $Root, to install into ${lib}:"
Write-Host "  $($packages -join ' ')"
foreach ($line in $skipped) { Write-Host "Skipped: $line" }
# the question before anything is installed
if (-not $Yes) {
  Write-Host 'Each one is installed from its folder, replacing the version installed now.'
  if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to install them'; exit 1 }
  if (-not (Test-Yes 'Install them?')) { Write-Host 'Nothing was installed'; exit 0 }
}
New-Item -ItemType Directory -Path $lib -Force | Out-Null

$cache = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } elseif ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.cache' }
$out = Join-Path $cache 'r_install_all'
New-Item -ItemType Directory -Path $out -Force | Out-Null

$failed = @(); $needs = @(); $locked = $false
foreach ($dir in $dirs) {
  $label = Get-Relative $dir
  $name = Get-Field (Join-Path $dir 'DESCRIPTION') 'Package'
  # the folder too, when its name is not the package's
  $shown = if ($name -ceq (Split-Path -Leaf $dir)) { $name } else { "$name ($label)" }
  $log = Join-Path $out (($label -replace '[\\/:]', '_') + '.log')
  $start = Get-Date
  Write-Host ('  {0,-36} ' -f $shown) -NoNewline
  # the output R writes to its errors comes as error records, which Windows PowerShell 5.1
  # would show as their type
  $output = & $r CMD INSTALL -l $lib $dir 2>&1 | ForEach-Object {
    if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
  $status = $LASTEXITCODE
  [IO.File]::WriteAllText($log, (@($output) -join [Environment]::NewLine) + [Environment]::NewLine)
  if ($status -eq 0) {
    Write-Host "installed $(Get-Field (Join-Path $dir 'DESCRIPTION') 'Version')" -ForegroundColor Green -NoNewline
    Write-Host " ($(Get-Duration $start))"
  } else {
    $failed += $name
    Write-Host 'failed' -ForegroundColor Red -NoNewline
    Write-Host ", the end of ${log}:"
    @($output) | Select-Object -Last 8 | ForEach-Object { Write-Host "    $_" }
    # a package that it needs is not installed
    if (@($output) -match 'not available for package') {
      $top = git -C $dir rev-parse --show-toplevel 2> $null
      $needs += if ($top) { [IO.Path]::GetFullPath($top) } else { $dir }
    }
    # the old version could not be removed: an R session has loaded its DLL
    if (@($output) -match 'cannot remove prior installation|Permission denied') { $locked = $true }
  }
}

Write-Host ''
Write-Banner 'Summary'
if ($failed.Count -gt 0) {
  Write-Host "Failed in $($failed.Count):" -ForegroundColor Red -NoNewline
  Write-Host " $($failed -join ' ')"
  foreach ($top in $needs) { Write-Host "  r_install_dependencies.ps1 $top installs the packages it needs" }
  if ($locked) { Write-Host '  Close the R sessions (RStudio too) that loaded the package, and run it again' }
}
Write-Host "Installed $($dirs.Count - $failed.Count) of $($dirs.Count) into $lib; logs in $out"
Write-Host 'An R session that had loaded one of them keeps the old version until R is restarted'
Write-Host '(in RStudio: Session > Restart R).'
Write-Host ''
# nothing was done for the copies of a package in other folders
Write-Totals 'packages' ($dirs.Count - $failed.Count) $failed.Count $skipped.Count
if ($failed.Count -gt 0) { exit 1 }
exit 0
