# .SYNOPSIS
# Compares two Excel workbooks cell by cell, or the workbooks of two folders that have the same
# name, and says what is different: the sheets that are in one of them only; for each sheet the
# cells that changed, as Sheet!B7: old -> new in reading order (up to 20 for each kind of
# difference in each sheet, and how many more); and the cells that are filled in one of them
# only. All the differences go to a report, an .xlsx file with a row for each (sheet, cell,
# before, after, kind), up to the 1048575 rows of an Excel sheet.
#   xlsx_compare.ps1 before.xlsx after.xlsx            report: after_compare.xlsx, next to after.xlsx
#   xlsx_compare.ps1 before.xlsx after.xlsx diff.xlsx  into diff.xlsx (a folder gets NAME_compare.xlsx)
#   xlsx_compare.ps1 before after                      two folders: reports into after\compare\
#   xlsx_compare.ps1 before after out                  ... or into the folder out
#   xlsx_compare.ps1 -Tolerance 1e-9 before.xlsx after.xlsx   numbers this close are the same
#   xlsx_compare.ps1 -Formulas before.xlsx after.xlsx         compare formulas, not their values
#   xlsx_compare.ps1 -Limit 50 before.xlsx after.xlsx         list 50 cells a sheet, not 20
#   xlsx_compare.ps1 -NoReport before.xlsx after.xlsx         only say it, write no report
#   xlsx_compare.ps1 -Yes before.xlsx after.xlsx              replaces a report without asking
# Cells are read as they are stored: a number is a number and a text is a text, so the text "1"
# is not the number 1. Numbers are compared exactly unless -Tolerance is given (the most they
# may be apart). A date or a time is what its format shows. An empty cell, a cell with an empty
# text and a cell that is not there are the same. Text is compared exactly, with its spaces and
# capitals. A formula has the value that Excel saved with it (a file made by a program that did
# not calculate has none: use -Formulas then). Formats and colors are not compared. Sheets are
# matched by name, not by place.
# The report of two files is next to the second one, as NAME_compare.xlsx (NAME is its name
# without .xlsx), or the output.xlsx given (a folder there gets NAME_compare.xlsx). Two folders
# are paired by file name (the .xlsx files of the folders, not of the folders inside them): the
# reports go to the folder "compare" in the second folder, or to the output folder given, and
# the files found on one side only are listed. A pair without differences gets no report (one
# of an earlier run stays, and the line says so). Reports that exist are replaced only after a
# y: for two folders it lists them and asks once, before it compares anything; for two files it
# asks after comparing, and only when they differ. Without a terminal nothing is replaced unless
# -Yes is given, and two folders with a report that exists are then not compared. Two folders
# end with a Summary and a table of the pairs; two files do not. Needs R with its openxlsx2
# package; winget installs R, and the package goes into your R library, when they are missing.
# The exit code is 1 for a file that could not be read, a report that could not be made or that
# exists without -Yes and without a terminal, and a wrong option or argument; differences
# are not an error.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Paths,
  [string]$Tolerance = '0',
  [string]$Limit = '20',
  [switch]$Formulas,
  [switch]$NoReport,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$assumeYes = $Yes.IsPresent; $makeReport = -not $NoReport.IsPresent
$mode = 'values'
if ($Formulas.IsPresent) { $mode = 'formulas' }
$pathArgs = @()
foreach ($arg in $Paths) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: xlsx_compare.ps1 -?)"; exit 1 }
  $pathArgs += ($arg.Trim().Trim('"') -replace '^~', $HOME)
}
if ($pathArgs.Count -lt 2 -or $pathArgs.Count -gt 3) {
  Write-Host 'Usage: xlsx_compare.ps1 [-Tolerance N] [-Formulas] [-Limit N] [-NoReport] [-Yes] before after [output]'
  exit 1
}
if ($Tolerance -notmatch '^([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$') {
  Write-Host "The tolerance must be a number that is not negative: $Tolerance"; exit 1
}
if ($Limit -notmatch '^[0-9]{1,9}$') { Write-Host "The limit must be a whole number: $Limit"; exit 1 }
# a folder without the slash at its end (but not a drive: C:\)
function Remove-Slash([string]$path) {
  $trimmed = $path.TrimEnd('/', '\')
  if ($trimmed -and $trimmed -notmatch ':$') { return $trimmed }
  return $path
}
$beforeArg = $pathArgs[0]; $afterArg = $pathArgs[1]; $outputArg = ''
if ($pathArgs.Count -eq 3) { $outputArg = $pathArgs[2] }
foreach ($arg in $beforeArg, $afterArg) {
  if (-not (Test-Path -LiteralPath $arg)) { Write-Host "Error: '$arg' not found."; exit 1 }
}
$folders = $false
if ((Test-Path -LiteralPath $beforeArg -PathType Container) -and (Test-Path -LiteralPath $afterArg -PathType Container)) {
  $folders = $true
  $beforeArg = Remove-Slash $beforeArg; $afterArg = Remove-Slash $afterArg
} elseif (-not ((Test-Path -LiteralPath $beforeArg -PathType Leaf) -and (Test-Path -LiteralPath $afterArg -PathType Leaf))) {
  Write-Host 'Error: give two .xlsx files or two folders.'; exit 1
}

# R runs the comparison, with the code in lib/xlsx_compare.R, the same as for the .sh
$rCode = Join-Path $PSScriptRoot '../lib/xlsx_compare.R'
if (-not (Test-Path -LiteralPath $rCode)) { Write-Host 'lib/xlsx_compare.R is not there: the script needs all of its folder'; exit 1 }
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
# the R package it needs, installed into your R library when it is missing. Only single quotes
# in the R code, as Windows PowerShell 5.1 drops the double quotes of an argument
& $rscript -e "quit(status = !requireNamespace('openxlsx2', quietly = TRUE))" 2> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} {2}' -f 'openxlsx2', '(reads Excel files)', 'R package')
  Write-Host 'Installing openxlsx2 into your R library ...'
  & $rscript -e "lib <- Sys.getenv('R_LIBS_USER'); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages('openxlsx2', lib = lib, repos = 'https://cloud.r-project.org')"
  & $rscript -e "quit(status = !requireNamespace('openxlsx2', quietly = TRUE))" 2> $null
  if ($LASTEXITCODE -ne 0) { Write-Host 'The R package openxlsx2 is missing; in R: install.packages("openxlsx2")'; exit 1 }
}

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) "xlsx_compare_$PID"
$null = New-Item -ItemType Directory -Force -Path $tmpRoot

# compares two workbooks and writes the report. Returns Failed, whether there are Differences
# and whether a report was Made
function Compare-Pair([string]$before, [string]$after, [string]$output) {
  $result = [pscustomobject]@{ Failed = $true; Differences = $false; Made = 0 }
  $work = Join-Path $tmpRoot ([guid]::NewGuid().ToString('N'))
  $outputFull = Get-FullPath $output
  # the files are copied under names of ASCII letters: R reads them whatever their names are,
  # and no Greek letter or other is then in what is passed to R
  try {
    $null = New-Item -ItemType Directory -Path $work
    Copy-Item -LiteralPath $before -Destination (Join-Path $work 'before.xlsx')
    Copy-Item -LiteralPath $after -Destination (Join-Path $work 'after.xlsx')
    Copy-Item -LiteralPath $rCode -Destination (Join-Path $work 'compare.R')
  } catch {
    Write-Host "Error: cannot copy the files to $work" -ForegroundColor Red; return $result
  }
  $reportFile = '-'
  if ($makeReport) { $reportFile = 'report.xlsx' }
  Push-Location $work
  $savedFolder = [Environment]::CurrentDirectory
  [Environment]::CurrentDirectory = $work
  try {
    # stderr as plain strings: Windows PowerShell 5.1 would make error records of the lines
    $errorLines = @(& $rscript compare.R before.xlsx after.xlsx $reportFile text.txt $Tolerance $Limit $mode 2>&1 | ForEach-Object { "$_" })
    $status = $LASTEXITCODE
    $text = @()
    if (Test-Path -LiteralPath 'text.txt') { $text = @(Get-Content -LiteralPath 'text.txt' -Encoding UTF8) }
    if ($status -ne 0 -and $status -ne 10) {
      foreach ($line in $text) { Write-Host $line -ForegroundColor Red }
      foreach ($line in $errorLines) { if ($line) { Write-Host "  $line" } }
      if ($text.Count -eq 0) { Write-Host "Error: R failed on '$before' and '$after'." -ForegroundColor Red }
      return $result
    }
    foreach ($line in $text) { Write-Host $line }
  } finally {
    [Environment]::CurrentDirectory = $savedFolder
    Pop-Location
  }
  if ($status -eq 0) {
    # the report of an earlier run is not touched, so the line says that it is old
    $old = ''
    if ($makeReport -and (Test-Path -LiteralPath $outputFull)) { $old = "; the old report stays: $output" }
    Write-Host ('  {0,-16}none (no differences){1}' -f 'Output:', $old)
    $result.Failed = $false
    return $result
  }
  $result.Failed = $false; $result.Differences = $true
  if (-not $makeReport) { return $result }
  # a report that exists is replaced only when asked, or with -Yes; for two folders that was
  # asked before comparing
  if ((Test-Path -LiteralPath $outputFull) -and -not $assumeYes) {
    Write-Host ('  {0,-16}{1}' -f 'Already there:', $output)
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to replace it' -ForegroundColor Red
      $result.Failed = $true; return $result
    }
    if (-not (Test-Yes 'Replace it?')) { Write-Host 'Nothing was changed'; return $result }
  }
  try {
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $outputFull -Parent)
    Move-Item -LiteralPath (Join-Path $work 'report.xlsx') -Destination $outputFull -Force
  } catch {
    Write-Host "Error: cannot write '$output'." -ForegroundColor Red
    $result.Failed = $true; return $result
  }
  $result.Made = 1
  Write-Host ('  {0,-16}{1}' -f 'Output:', $output)
  return $result
}

# the report of a pair, from the name of the second file: NAME_compare.xlsx
function Get-OutputName([string]$file) {
  return ((Split-Path $file -Leaf) -replace '\.[Xx][Ll][Ss][Xx]$', '') + '_compare.xlsx'
}

# the .xlsx files of a folder (not those of the folders inside it, and not the temporary files
# that Excel keeps while a workbook is open), sorted by letter code
function Get-WorkbookNames([string]$folder) {
  $names = @(Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -ieq '.xlsx' -and -not $_.Name.StartsWith('~$') } | ForEach-Object Name)
  [Array]::Sort($names, [StringComparer]::Ordinal)
  return $names
}

function Compare-All {
  # file names are the same in any case on Windows, not on Linux
  $sameName = { param($list, $name) if ($env:OS -eq 'Windows_NT') { return $list -contains $name } else { return $list -ccontains $name } }
  # what is compared: the files of each pair, how they are called, and the report of each
  $befores = @(); $afters = @(); $outputs = @(); $titles = @(); $onlyBefore = @(); $onlyAfter = @()
  if ($folders) {
    $listBefore = @(Get-WorkbookNames $beforeArg); $listAfter = @(Get-WorkbookNames $afterArg)
    $outDir = Remove-Slash $outputArg
    if (-not $outDir) { $outDir = Join-Name $afterArg 'compare' }
    foreach ($name in $listBefore) {
      if (& $sameName $listAfter $name) {
        $befores += Join-Name $beforeArg $name; $afters += Join-Name $afterArg $name
        $outputs += Join-Name $outDir (Get-OutputName $name); $titles += $name
      } else {
        $onlyBefore += $name
      }
    }
    foreach ($name in $listAfter) {
      if (-not (& $sameName $listBefore $name)) { $onlyAfter += $name }
    }
    if ($befores.Count -eq 0) {
      Write-Host 'No .xlsx file has the same name in both folders.'
      if ($onlyBefore.Count -gt 0) { Write-Host "Only in ${beforeArg}: $($onlyBefore -join ' ')" }
      if ($onlyAfter.Count -gt 0) { Write-Host "Only in ${afterArg}: $($onlyAfter -join ' ')" }
      return 1
    }
  } else {
    $befores = @($beforeArg); $afters = @($afterArg)
    $outName = Get-OutputName $afterArg
    if (-not $outputArg) {
      $outputs = @(Join-Name (Split-Path $afterArg -Parent) $outName)
    } elseif ((Test-Path -LiteralPath $outputArg -PathType Container) -or $outputArg.EndsWith('/') -or $outputArg.EndsWith('\')) {
      $outputs = @(Join-Name (Remove-Slash $outputArg) $outName)
    } else {
      $outputs = @($outputArg)
    }
    $nameBefore = Split-Path $beforeArg -Leaf; $nameAfter = Split-Path $afterArg -Leaf
    if ($nameBefore -ceq $nameAfter) { $titles = @($nameAfter) } else { $titles = @("$nameBefore -> $nameAfter") }
  }

  if ($makeReport) {
    # a report is never one of the files that are compared
    $compare = if ($env:OS -eq 'Windows_NT') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    for ($i = 0; $i -lt $outputs.Count; $i++) {
      $out = Get-FullPath $outputs[$i]
      foreach ($file in $befores[$i], $afters[$i]) {
        if ((Test-Path -LiteralPath $out) -and [string]::Equals($out, (Get-FullPath $file), $compare)) {
          Write-Host "Error: the output '$($outputs[$i])' is one of the files that are compared."; return 1
        }
      }
    }

    # the folder of the reports can be made
    if ($folders -and (Test-Path -LiteralPath $outDir) -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
      Write-Host "Error: cannot write to '$outDir': it is not a folder."; return 1
    }

    # two folders: the reports that exist are listed and asked about once, before comparing
    if ($folders -and -not $assumeYes) {
      $exists = @($outputs | Where-Object { Test-Path -LiteralPath $_ })
      if ($exists.Count -gt 0) {
        Write-Host 'Already there:'
        foreach ($file in $exists) { Write-Host "  $file" }
        if ([Console]::IsInputRedirected) {
          Write-Host 'Not a terminal, so nothing can be asked: add -Yes to replace them' -ForegroundColor Red
          return 1
        }
        if (-not (Test-Yes 'Replace them where the workbooks differ?')) {
          Write-Host 'Nothing was changed (-NoReport compares without writing reports)'; return 0
        }
        $script:assumeYes = $true
      }
    }
  }

  $made = 0; $failed = 0; $nothing = 0
  $withDifferences = @(); $withoutDifferences = @(); $failedNames = @()
  for ($i = 0; $i -lt $befores.Count; $i++) {
    if ($folders) {
      if ($i -gt 0) { Write-Host '' }
      Write-Banner $titles[$i]
    }
    $pair = @(Compare-Pair $befores[$i] $afters[$i] $outputs[$i])[-1]
    if ($pair.Failed) {
      $failed++; $failedNames += $titles[$i]
      continue
    }
    if ($pair.Made -eq 1) { $made++ } else { $nothing++ }
    if ($pair.Differences) { $withDifferences += $titles[$i] } else { $withoutDifferences += $titles[$i] }
  }

  if (-not $folders) {
    if ($failed -gt 0) { return 1 }
    return 0
  }
  Write-Host ''
  Write-Banner 'Summary'
  foreach ($row in @(
      @('With differences', $withDifferences), @('Without differences', $withoutDifferences),
      @('Only in before', $onlyBefore), @('Only in after', $onlyAfter))) {
    if ($row[1].Count -gt 0) { Write-Host ('  {0,-22}{1}' -f "$($row[0]):", ($row[1] -join ', ')) }
  }
  if ($failedNames.Count -gt 0) { Write-Host ('  {0,-22}{1}' -f 'Failed:', ($failedNames -join ', ')) -ForegroundColor Red }
  Write-Host ''
  Write-Totals 'pairs' $made $failed $nothing
  if ($failed -gt 0) { return 1 }
  return 0
}

$status = 1
try { $status = Compare-All } finally { Remove-Temporary $tmpRoot }
exit $status
