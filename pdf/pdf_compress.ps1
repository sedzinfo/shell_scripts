# .SYNOPSIS
# Makes PDF files smaller, so that they can be sent by e-mail, and shows the size before and
# after for each file, such as "4.8 MB -> 1.1 MB (-77%)". The original is never touched: the
# smaller copy is written next to it as NAME_compressed.pdf, or into the folder given with
# -Folder. Uses ghostscript (gs) to rewrite the file with smaller images, mutool (MuPDF) to
# count the comments and links, and pdfinfo, pdftotext and pdffonts (Poppler) to check the
# result; winget installs the last two when they are missing (ghostscript has no winget
# package: install it from ghostscript.com).
#   pdf_compress.ps1 report.pdf                   makes report_compressed.pdf next to it
#   pdf_compress.ps1 a.pdf b.pdf folder           files and folders (the PDFs in them) together
#   pdf_compress.ps1 -Quality screen report.pdf   smaller still, for the screen only
#   pdf_compress.ps1 -Folder small *.pdf          the copies go into the folder small
#   pdf_compress.ps1 -Yes report.pdf              replaces an existing copy without asking
# The quality is how much the images lose: screen (72 dpi, the smallest), ebook (150 dpi, the
# default: good on a screen and in a print for the office), printer (300 dpi) or prepress
# (300 dpi, colors kept). Text and drawings are not changed at any level. The PDFs found in a
# folder are those directly in it, without the *_compressed.pdf of an earlier run and without
# links (a link and its file would give two copies).
# Every result is checked against the original: the same number of pages, the same words (so
# the text can still be searched, in Greek too), the same number of comments, links and form
# fields, and no more fonts left out of the file. A copy that fails a check is not kept. A copy
# is kept only when it is at least 10% smaller than the original: otherwise the file counts
# as nothing done ("only 4% smaller: not kept"). When a copy exists, it asks before it
# replaces it (nothing is replaced without a terminal, unless -Yes is given). With several
# files, each gets a banner and the end is a Summary with a table of how many files were made
# smaller, failed or needed nothing. The exit code is 1 if a file could not be compressed (a
# file that does not get smaller is not an error).

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Paths,
  [string]$Quality = 'ebook',
  [string]$Folder = '',
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$assumeYes = $Yes.IsPresent
$pathArgs = @()
foreach ($arg in $Paths) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: pdf_compress.ps1 -?)"; exit 1 }
  $pathArgs += ($arg.Trim().Trim('"') -replace '^~', $HOME)
}
if ($Quality -cnotin 'screen', 'ebook', 'printer', 'prepress') {
  Write-Host "Unknown quality: $Quality (screen, ebook, printer or prepress)"; exit 1
}
if ($pathArgs.Count -eq 0) {
  Write-Host 'Usage: pdf_compress.ps1 [-Quality LEVEL] [-Folder FOLDER] [-Yes] file.pdf|folder ...'
  exit 1
}
$Folder = ($Folder -replace '^~', $HOME)
if ($Folder -and (Test-Path -LiteralPath $Folder) -and -not (Test-Path -LiteralPath $Folder -PathType Container)) {
  Write-Host "Error: '$Folder' is not a folder."; exit 1
}

# the files to compress: the files given, and the PDFs directly in the folders given
$files = @()
foreach ($arg in $pathArgs) {
  if (Test-Path -LiteralPath $arg -PathType Container) {
    $names = @(Get-PdfNames $arg | Where-Object { $_ -notlike '*_compressed.pdf' })
    foreach ($name in $names) {
      # links are left out, as in the bash script: a link and its file would give two copies
      $path = Join-Name $arg $name
      if ((Get-Item -LiteralPath $path -Force).LinkType -ne 'SymbolicLink') { $files += $path }
    }
  } elseif (Test-Path -LiteralPath $arg -PathType Leaf) {
    $files += $arg
  } elseif ($arg -match '[*?]') {
    # PowerShell does not expand *.pdf for a script, as the shell does for pdf_compress.sh
    $parent = Split-Path $arg -Parent
    $found = [string[]]@(Get-ChildItem -Path $arg -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    if ($found.Count -eq 0) { Write-Host "Error: '$arg' not found."; exit 1 }
    [Array]::Sort($found, [StringComparer]::Ordinal)
    foreach ($name in $found) { $files += Join-Name $parent $name }
  } else {
    Write-Host "Error: '$arg' not found."; exit 1
  }
}
if ($files.Count -eq 0) { Write-Host 'No PDF file found.'; exit 1 }

# the copy of a file: NAME_compressed.pdf, next to it or in the folder given
$outputs = @()
foreach ($file in $files) {
  $name = ((Split-Path $file -Leaf) -replace '\.[Pp][Dd][Ff]$', '') + '_compressed.pdf'
  if ($Folder) {
    $outputs += Join-Name $Folder $name
  } else {
    $parent = Split-Path $file -Parent
    if ($parent -eq '.') { $parent = '' }
    $outputs += Join-Name $parent $name
  }
}
# compared as full paths: x.pdf and ./x.pdf are the same file; a name differs by case only
# where the file system tells them apart (not on Windows)
$caseSensitive = ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows)
$duplicates = @($outputs | ForEach-Object { Get-FullPath $_ } | Group-Object -CaseSensitive:$caseSensitive |
    Where-Object { $_.Count -gt 1 } | ForEach-Object Name)
if ($duplicates.Count -gt 0) {
  [Array]::Sort($duplicates, [StringComparer]::Ordinal)
  Write-Host 'Error: two files would get the same copy (give them one at a time):'
  foreach ($name in $duplicates) { Write-Host "  $name" }
  exit 1
}

# ghostscript: on the PATH, or where its installer put it, as it does not add it to the PATH
function Find-Ghostscript {
  foreach ($name in 'gswin64c', 'gswin32c', 'gs') {
    $command = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
  }
  # the newest in Program Files
  Get-ChildItem "$env:ProgramFiles\gs\gs*\bin\gswin64c.exe", "${env:ProgramFiles(x86)}\gs\gs*\bin\gswin32c.exe" -ErrorAction SilentlyContinue |
    Sort-Object { [version]($_.Directory.Parent.Name -replace '^gs', '' -replace '[^0-9.]', '') } |
    Select-Object -Last 1 -ExpandProperty FullName
}

# the programs, installed with winget when they are missing (ghostscript has no winget package)
$packages = [ordered]@{ mutool = 'ArtifexSoftware.mutool'; pdfinfo = 'oschwartz10612.Poppler' }
$purpose = @{ mutool = '(counts links and comments)'; pdfinfo = '(checks the result)' }
$gs = Find-Ghostscript
$missing = @($packages.Keys | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing.Count -gt 0) {
  Write-Host 'Missing:'
  foreach ($program in $missing) { Write-Host ('  {0,-14} {1,-26} package {2}' -f $program, $purpose[$program], $packages[$program]) }
  foreach ($program in $missing) { Install-Program $packages[$program] }
}
if (-not $gs) {
  Write-Host 'gs is missing: install Ghostscript from https://ghostscript.com/releases/gsdnld.html (winget has no package for it), then open a new window'
  exit 1
}
foreach ($program in 'mutool', 'pdfinfo', 'pdftotext', 'pdffonts') {
  if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
    $package = if ($packages.Contains($program)) { $packages[$program] } else { $packages['pdfinfo'] }
    Write-Host "$program is missing: winget install $package, then open a new window"
    exit 1
  }
}

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) "pdf_compress_$PID"
$null = New-Item -ItemType Directory -Force -Path $tmpRoot
$utf8 = New-Object Text.UTF8Encoding $false

# The program that mutool runs, the same in pdf_compress.sh and pdf_compress.ps1. It prints
# the number of comments, links and form fields of a PDF, in this order. A popup only displays
# another comment, so it is not counted.
$counterCode = @'
var doc = new PDFDocument(scriptArgs[0]);
var comments = 0, links = 0, fields = 0;
for (var i = 0; i < doc.countPages(); i++) {
  var page = doc.loadPage(i);
  links += page.getLinks().length;
  var annots = page.getAnnotations();
  for (var k = 0; k < annots.length; k++) {
    var type = annots[k].getType();
    if (type === "Widget") fields++;
    else if (type !== "Popup" && type !== "Link") comments++;
  }
}
print(comments + " " + links + " " + fields);
'@
[IO.File]::WriteAllText((Join-Path $tmpRoot 'count.js'), $counterCode, $utf8)

# a size in bytes as KB or MB: 512 KB, 4.8 MB
function Get-SizeText([double]$bytes) {
  $invariant = [Globalization.CultureInfo]::InvariantCulture
  # ties round to even, as printf does in the .sh (these divisions and the times 10 are exact)
  if ($bytes -ge 1048576) {
    return ([math]::Round($bytes / 1048576 * 10, 0, [MidpointRounding]::ToEven) / 10).ToString('0.0', $invariant) + ' MB'
  }
  if ($bytes -ge 1024) { return [math]::Round($bytes / 1024, 0, [MidpointRounding]::ToEven).ToString('0', $invariant) + ' KB' }
  return ([int]$bytes).ToString($invariant) + ' B'
}

# the change from the first size to the second, in percent: -77%, +3%
function Get-PercentText([double]$first, [double]$second) {
  $p = [int][math]::Truncate(($second - $first) / $first * 100)
  if ($p -eq 0) { return '0%' }
  if ($p -gt 0) { return "+$p%" }
  return "-$(-$p)%"
}

# the number of pages of a PDF; 0 when pdfinfo cannot read it
function Get-PageCount([string]$file) {
  $line = pdfinfo $file 2> $null | Where-Object { $_ -match '^Pages:\s+\d+' } | Select-Object -First 1
  if ($line -match '^Pages:\s+(\d+)') { return [int]$Matches[1] }
  return 0
}

# the words of a PDF, sorted: the order they are read in can change when the file is written
# again, the words must not
# (nothing when pdftotext cannot read the file)
function Get-Words([string]$file, [string]$textFile) {
  pdftotext -q $file $textFile 2> $null
  if ($LASTEXITCODE -ne 0) { return $null }
  $text = ''
  if (Test-Path -LiteralPath $textFile) { $text = [IO.File]::ReadAllText((Get-FullPath $textFile), $utf8) }
  $words = [string[]]@($text -split '[ \t\r\n\f\v]+' | Where-Object { $_ })
  [Array]::Sort($words, [StringComparer]::Ordinal)
  return , $words
}

# the number of fonts that are not embedded in a PDF; -1 when pdffonts cannot read it
function Get-FontsLeftOut([string]$file) {
  $n = 0
  $lines = @(pdffonts $file 2> $null)
  if ($LASTEXITCODE -ne 0) { return -1 }
  for ($i = 2; $i -lt $lines.Count; $i++) {
    $field = @("$($lines[$i])".Trim() -split '\s+')
    if ($field.Count -ge 5 -and $field[$field.Count - 5] -ceq 'no') { $n++ }
  }
  return $n
}

# the numbers that mutool prints: comments, links and form fields; nothing when it cannot read
# the file
function Get-Counts([string]$file) {
  $line = @(& mutool run count.js $file 2> $null) | Select-Object -Last 1
  if ($line -match '^\d+ \d+ \d+$') { return "$line" }
  return ''
}

# compresses one PDF and checks the result. Returns Failed, whether a copy was Made and the
# sizes Before and After
function Compress-One([string]$file, [string]$output) {
  $result = [pscustomobject]@{ Failed = $true; Made = 0; Before = 0; After = 0 }
  $work = Join-Path $tmpRoot ([guid]::NewGuid().ToString('N'))
  $outputFull = Get-FullPath $output
  # the file is copied under a name of ASCII letters, so that no program sees a name with
  # Greek or other letters or a space (the file can be on another drive)
  try {
    $null = New-Item -ItemType Directory -Path $work -ErrorAction Stop
    Copy-Item -LiteralPath $file -Destination (Join-Path $work 'in.pdf') -ErrorAction Stop
    Copy-Item -LiteralPath (Join-Path $tmpRoot 'count.js') -Destination (Join-Path $work 'count.js') -ErrorAction Stop
  } catch {
    Write-Host "Error: cannot copy '$file'." -ForegroundColor Red; return $result
  }
  Push-Location $work
  $savedFolder = [Environment]::CurrentDirectory
  [Environment]::CurrentDirectory = $work
  try {
    $pages = Get-PageCount 'in.pdf'
    if ($pages -lt 1) { Write-Host "Error: pdfinfo cannot read '$file' as a PDF." -ForegroundColor Red; return $result }

    # -dAutoRotatePages=/None keeps every page as it is (ghostscript turns a page by the
    # direction of its text otherwise)
    $gsArguments = @('-q', '-dNOPAUSE', '-dBATCH', '-dSAFER', '-sDEVICE=pdfwrite', "-dPDFSETTINGS=/$Quality",
      '-dAutoRotatePages=/None', '-sOutputFile=out.pdf', 'in.pdf')
    $log = @(& $gs @gsArguments 2>&1 | ForEach-Object { "$_" })
    $status = $LASTEXITCODE
    if ($status -ne 0 -or -not (Test-Path -LiteralPath 'out.pdf') -or (Get-Item -LiteralPath 'out.pdf').Length -eq 0 -or
        @($log | Where-Object { $_ -cmatch '\*\*\*\* Error' }).Count -gt 0) {
      Write-Host 'Error: ghostscript could not rewrite the file without errors:' -ForegroundColor Red
      $errors = @($log | Where-Object { $_ -match 'error' } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
      [Array]::Sort($errors, [StringComparer]::Ordinal)
      foreach ($line in ($errors | Select-Object -First 3)) { Write-Host "  $line" }
      return $result
    }

    $before = (Get-Item -LiteralPath 'in.pdf').Length; $after = (Get-Item -LiteralPath 'out.pdf').Length
    $result.Before = $before; $result.After = $after
    $change = "$(Get-SizeText $before) -> $(Get-SizeText $after) ($(Get-PercentText $before $after))"
    # a copy is kept only when it is at least 10% smaller
    if ($after * 10 -gt $before * 9) {
      Write-Host "  Size:          $change"
      if ($after -ge $before) {
        Write-Host '  Output:        none (not smaller)'
      } else {
        $saved = [int][math]::Floor(($before - $after) * 100 / $before)
        $savedText = if ($saved -lt 1) { 'less than 1%' } else { "only $saved%" }
        Write-Host "  Output:        none ($savedText smaller: not kept)"
      }
      $result.Failed = $false
      return $result
    }

    # the checks: what is different from the original is told, and the copy is not kept
    $problems = @()
    $pagesAfter = Get-PageCount 'out.pdf'
    if ($pagesAfter -ne $pages) { $problems += "pages: $pages before, $pagesAfter after" }
    $wordsBefore = Get-Words 'in.pdf' 'in.txt'; $wordsAfter = Get-Words 'out.pdf' 'out.txt'
    if ($null -eq $wordsBefore -or $null -eq $wordsAfter) {
      $problems += 'pdftotext cannot read the file, so the text was not compared'
    } elseif (-not [string]::Equals(($wordsBefore -join "`n"), ($wordsAfter -join "`n"), [StringComparison]::Ordinal)) {
      $problems += "text: $(Format-Count $wordsBefore.Count 'word') before, $($wordsAfter.Count) after"
    }
    $countsBefore = Get-Counts 'in.pdf'; $countsAfter = Get-Counts 'out.pdf'
    $numbersBefore = @(0, 0, 0)
    if (-not $countsAfter -or -not $countsBefore) {
      $problems += 'mutool cannot read the file, so comments and links were not counted'
    } else {
      $numbersBefore = @($countsBefore -split ' ' | ForEach-Object { [int]$_ })
      $numbersAfter = @($countsAfter -split ' ' | ForEach-Object { [int]$_ })
      $titles = 'comments', 'links', 'form fields'
      for ($k = 0; $k -lt 3; $k++) {
        if ($numbersBefore[$k] -ne $numbersAfter[$k]) {
          $problems += "$($titles[$k]): $($numbersBefore[$k]) before, $($numbersAfter[$k]) after"
        }
      }
    }
    $leftBefore = Get-FontsLeftOut 'in.pdf'; $leftAfter = Get-FontsLeftOut 'out.pdf'
    if ($leftBefore -lt 0 -or $leftAfter -lt 0) {
      $problems += 'pdffonts cannot read the file, so the fonts were not compared'
    } elseif ($leftAfter -gt $leftBefore) {
      $problems += "fonts: $leftBefore not embedded before, $leftAfter after"
    }

    Write-Host "  Size:          $change"
    if ($problems.Count -gt 0) {
      foreach ($problem in $problems) { Write-Host "  Failed:        $problem" -ForegroundColor Red }
      Write-Host '  Output:        none (a check failed)'
      return $result
    }
    $checked = Format-Count $pages 'page'
    if ($wordsBefore.Count -gt 0) { $checked += ', text' }
    if ($numbersBefore[0] -gt 0) { $checked += ", $(Format-Count $numbersBefore[0] 'comment')" }
    if ($numbersBefore[1] -gt 0) { $checked += ", $(Format-Count $numbersBefore[1] 'link')" }
    if ($numbersBefore[2] -gt 0) { $checked += ", $(Format-Count $numbersBefore[2] 'form field')" }
    Write-Host "  Checked:       $checked, same as before"
    try {
      $outDir = Split-Path $outputFull -Parent
      if ($outDir) { $null = New-Item -ItemType Directory -Force -Path $outDir -ErrorAction Stop }
      Move-Item -LiteralPath (Join-Path $work 'out.pdf') -Destination $outputFull -Force -ErrorAction Stop
    } catch {
      Write-Host "Error: cannot write '$output'." -ForegroundColor Red; return $result
    }
    $result.Failed = $false; $result.Made = 1
    Write-Host "  Output:        $output"
    return $result
  } finally {
    [Environment]::CurrentDirectory = $savedFolder
    Pop-Location
  }
}

function Compress-All {
  # a copy that exists is replaced only when asked, or with -Yes
  $exists = @($outputs | Where-Object { Test-Path -LiteralPath $_ })
  if ($exists.Count -gt 0 -and -not $assumeYes) {
    Write-Host 'Already there:'
    foreach ($file in $exists) { Write-Host "  $file" }
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to replace them'; return 1
    }
    if (-not (Test-Yes "Replace $(Format-Count $exists.Count 'file')?")) { Write-Host 'Nothing was changed'; return 0 }
  }

  # one file: no banner and no Summary, the exit code is the file's
  if ($files.Count -eq 1) {
    $one = @(Compress-One $files[0] $outputs[0])[-1]
    if ($one.Failed) { return 1 }
    return 0
  }

  $made = 0; $failed = 0; $nothing = 0; $failedNames = @(); $savedBefore = [double]0; $savedAfter = [double]0
  for ($i = 0; $i -lt $files.Count; $i++) {
    if ($i -gt 0) { Write-Host '' }
    Write-Banner $files[$i]
    $one = @(Compress-One $files[$i] $outputs[$i])[-1]
    if ($one.Failed) {
      $failed++; $failedNames += $files[$i]
    } elseif ($one.Made -eq 1) {
      $made++; $savedBefore += $one.Before; $savedAfter += $one.After
    } else {
      $nothing++
    }
  }

  Write-Host ''
  Write-Banner 'Summary'
  if ($made -gt 0) {
    Write-Host ('  {0,-9}{1}' -f 'Sizes:', "$(Get-SizeText $savedBefore) -> $(Get-SizeText $savedAfter) ($(Get-PercentText $savedBefore $savedAfter))")
  }
  if ($failed -gt 0) { Write-Host ('  {0,-9}{1}' -f 'Failed:', ($failedNames -join ', ')) -ForegroundColor Red }
  if ($made -gt 0 -or $failed -gt 0) { Write-Host '' }
  Write-Totals 'files' $made $failed $nothing
  if ($failed -gt 0) { return 1 }
  return 0
}

$status = 1
try { $status = Compress-All } finally { Remove-Temporary $tmpRoot }
exit $status
