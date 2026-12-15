# .SYNOPSIS
# Installs everything the R code of a repository needs. For an R package (a DESCRIPTION
# file) these are its Depends, Imports, LinkingTo and Suggests; for other repositories
# (analyses, Quarto sites) the packages that the .R/.Rmd/.qmd files load. It shows what is
# missing and asks before installing anything; what is already installed is left as it is.
# R packages for Windows come ready built from CRAN, so unlike on Linux there are no system
# packages to install first. The repository's own package is not installed:
# r_install_all.ps1 installs it. The exit code is 1 if a package could not be installed.
#   r_install_dependencies.ps1 ~\Documents\GitHub\rwf
#   r_install_dependencies.ps1                     the repository of the current folder

param(
  [string]$Repo = '.'
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option or argument it does not take stops it here, before anything is done: PowerShell
# itself puts an unknown -h in $args and goes on, and takes --help as the repository
foreach ($arg in @($Repo) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: r_install_dependencies.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "Unknown argument: $($args[0]) (help: r_install_dependencies.ps1 -?)"; exit 1 }

# ask for the repository until one that exists is given (~ works, and the quotes of "Copy as path")
$Repo = $Repo.Trim().Trim('"') -replace '^~', $HOME
while (-not (Test-Path -LiteralPath $Repo -PathType Container)) {
  Write-Host "Folder not found: $Repo"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Repo = Read-Host 'Repository (empty to quit)' } catch { exit 1 }
  if (-not $Repo) { exit 1 }
  $Repo = $Repo.Trim().Trim('"') -replace '^~', $HOME
}
$Repo = (Resolve-Path -LiteralPath $Repo).ProviderPath

# R itself; without R it stops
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

# R's own library in the user folder, so no administrator rights are needed for R packages
& $rscript -e "dir.create(Sys.getenv('R_LIBS_USER'), recursive = TRUE, showWarnings = FALSE)"
$library = & $rscript -e "cat(Sys.getenv('R_LIBS_USER'))"

# pak works out what to install and installs it
& $rscript -e "quit(status = !requireNamespace('pak', quietly = TRUE))" 2> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host 'The R package pak is needed to work out what to install; installing it ...'
  & $rscript -e "install.packages('pak', lib = Sys.getenv('R_LIBS_USER'), repos = sprintf('https://r-lib.github.io/p/pak/stable/%s/%s/%s', .Platform`$pkgType, R.Version()`$os, R.Version()`$arch))"
  if ($LASTEXITCODE -ne 0) { exit 1 }
}

# the R package of the repository: a DESCRIPTION at its top or one folder down (rwf\rwf)
$description = Join-Path $Repo 'DESCRIPTION'
if (-not (Test-Path -LiteralPath $description -PathType Leaf)) {
  $description = Get-ChildItem -LiteralPath $Repo -Directory |
    Where-Object { $_.Name -notin '.git', 'renv' -and $_.Name -notlike '*.Rcheck' } |
    ForEach-Object { Join-Path $_.FullName 'DESCRIPTION' } |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -First 1
}

Write-Host "=== Working out what $(Split-Path $Repo -Leaf) needs (this takes a minute)"
# the R code in a file, and the list it writes: one R package that is not installed per line
$code = Join-Path ([IO.Path]::GetTempPath()) "r_install_dependencies_$PID.R"
$list = Join-Path ([IO.Path]::GetTempPath()) "r_install_dependencies_$PID.txt"
try {
  [IO.File]::WriteAllText($code, @'
repo <- normalizePath(Sys.getenv("REPO"), winslash = "/")
description <- Sys.getenv("DESCRIPTION_FILE")
if (nzchar(description)) {
  description <- normalizePath(description, winslash = "/")
  fields <- c("Depends", "Imports", "LinkingTo", "Suggests")
  d <- read.dcf(description, fields = fields)
  wanted <- unlist(lapply(d[!is.na(d)], function(x) trimws(sub("[(].*", "", strsplit(x, ",")[[1]]))))
  cat("From", sub(paste0(dirname(repo), "/"), "", description, fixed = TRUE), "\n")
} else {
  # pak reads the library() and :: calls itself, so nothing is installed for it
  if ("scan_deps" %in% getNamespaceExports("pak")) {
    wanted <- unique(pak::scan_deps(repo, root = repo)$package)
  } else if (requireNamespace("renv", quietly = TRUE)) {
    wanted <- unique(renv::dependencies(repo, progress = FALSE, quiet = TRUE)$Package)
  } else {
    stop("this pak is too old to read the files: pak::pak_update() updates it", call. = FALSE)
  }
  cat("From the library() and :: calls of the .R/.Rmd/.qmd files\n")
}
base <- rownames(installed.packages(priority = "base"))
own <- if (nzchar(description)) read.dcf(description, fields = "Package")[1] else character()
wanted <- setdiff(unique(wanted[nzchar(wanted)]), c("R", base, own))
missing <- wanted[!vapply(wanted, function(p) nzchar(system.file(package = p)), logical(1))]
cat(length(wanted), "R packages needed,", length(missing), "not installed\n")
writeLines(as.character(missing), Sys.getenv("OUT"))
'@)
  # put back afterwards, as a script shares its environment with the PowerShell window
  $saved = @{}
  foreach ($name in 'REPO', 'DESCRIPTION_FILE', 'OUT') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
  $env:REPO = $Repo
  $env:DESCRIPTION_FILE = if ($description) { $description } else { '' }
  $env:OUT = $list
  & $rscript $code
  if ($LASTEXITCODE -ne 0) { exit 1 }
  $missing_r = @(Get-Content -LiteralPath $list | Where-Object { $_ })
} finally {
  Remove-Temporary $code, $list
  if ($saved) { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
}

# 1. R packages
if ($missing_r.Count -eq 0) {
  Write-Host 'R packages: all installed'
} else {
  Write-Host "R packages not installed ($($missing_r.Count)):"
  # in columns, as many as fit in 80 characters
  $width = ($missing_r | Measure-Object Length -Maximum).Maximum + 2
  $columns = [math]::Max(1, [math]::Floor(78 / $width))
  for ($i = 0; $i -lt $missing_r.Count; $i += $columns) {
    $row = $missing_r[$i..([math]::Min($i + $columns, $missing_r.Count) - 1)]
    Write-Host ('  ' + (($row | ForEach-Object { $_.PadRight($width) }) -join '')).TrimEnd()
  }
  if (Test-Yes "Install them (into $library)?") {
    # pak leaves about 150 MB in R's temporary folder each time, so R gets one of its own here,
    # which is deleted afterwards
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "r_pak_$PID"
    $tmpdir = $env:TMPDIR
    try {
      $null = New-Item -ItemType Directory -Path $tmp -Force -ErrorAction Stop
      $env:TMPDIR = $tmp
      & $rscript -e "pak::pkg_install(commandArgs(TRUE), ask = FALSE, lib = Sys.getenv('R_LIBS_USER'))" @missing_r
      $status = $LASTEXITCODE
    } finally {
      $env:TMPDIR = $tmpdir
      Remove-Temporary $tmp
    }
    if ($status -ne 0) {
      Write-Host 'Installing the R packages failed; the messages above say why' -ForegroundColor Red
      exit 1
    }
  }
}

# the repository's own package is for r_install_all.ps1, which installs it again after each
# change; with the folder when the repository is not in the folder it looks in by default
if ($description) {
  $own = Get-Field $description 'Package'
  $default = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $default -PathType Container)) { $default = Join-Path $HOME 'GitHub' }
  $parent = Split-Path -Parent $Repo
  $folder = if ($parent -eq $default) { '' } else { "`"$parent`" " }
  Write-Host "Next: r_install_all.ps1 $folder$own installs $own itself"
}
