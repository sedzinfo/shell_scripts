# .SYNOPSIS
# Puts two versions of a PDF side by side, page by page, with the changed pages marked, so that
# a change can be seen at a glance. The page of the first file is on the left and the page of
# the second on the right, at the same scale, with a label above each, the file names and the
# page numbers. A changed page has a red frame and the mark "Changed". A change is found in the
# text (pdftotext) and in the look (the pages are drawn small and compared), as many changes of
# a report are only a color, a length or a legend. A page that was added or removed has an
# empty box ("no page") on the missing side: pages are lined up by their content, so that one
# inserted page does not mark all the pages after it. Uses typst (draws the output) and
# pdftotext, pdftoppm and pdfinfo (Poppler); winget installs them when they are missing.
#   pdf_compare.ps1 before.pdf after.pdf [output.pdf]
#   pdf_compare.ps1 before_folder after_folder [output_folder]
#   pdf_compare.ps1 -ChangedOnly before.pdf after.pdf    only the changed pages
#   pdf_compare.ps1 -Labels "Vorher,Nachher,Geaendert" before.pdf after.pdf
#   pdf_compare.ps1 -Yes before.pdf after.pdf            replaces an output file without asking
#   pdf_compare.ps1 -Text before.pdf after.pdf           also prints the text that changed
# The output of two files is next to the second one, as NAME_compare.pdf (NAME is its name
# without .pdf), or the output.pdf given (a folder there gets NAME_compare.pdf). Two folders
# are paired by file name (the PDFs of the folders, not of the folders inside them): the
# outputs go to the folder "compare" in the second folder, or to the output folder given, and
# the PDFs found on one side only are listed. When an output file exists, it asks before it
# replaces it (nothing is replaced without a terminal, unless -Yes is given).
# The labels are five words, in this order: Before, After, Changed, Page, no page; the first
# ones can be given alone. -ChangedOnly leaves the pages that are the same out of the output
# (and makes no output for a file without changes). -Text prints, for each page whose text
# changed, the lines removed (-) and added (+) in reading order, up to 20 a page (it says how
# many more there are), and one line for a page that was added or removed; a page that
# changed only in look is not listed. The output PDF is the same with or without it.
# Pages are lined up by content: first those with the same text and look, then, between
# those, those with the same text (a changed look); the pages still left in the same place on
# both sides are taken as one page that changed. The exit code is 1 if a file could not be
# read or an output could not be made; changes are not an error.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Paths,
  [switch]$ChangedOnly,
  [switch]$Yes,
  [switch]$Text,
  [string[]]$Labels
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$sep = [IO.Path]::DirectorySeparatorChar
$onlyChanged = $ChangedOnly.IsPresent; $assumeYes = $Yes.IsPresent; $showText = $Text.IsPresent
$pathArgs = @()
foreach ($arg in $Paths) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: pdf_compare.ps1 -?)"; exit 1 }
  $pathArgs += ($arg.Trim().Trim('"') -replace '^~', $HOME)
}
if ($pathArgs.Count -lt 2 -or $pathArgs.Count -gt 3) {
  Write-Host 'Usage: pdf_compare.ps1 [-ChangedOnly] [-Text] [-Labels "A,B,C,D,E"] [-Yes] before after [output]'
  exit 1
}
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
  Write-Host 'Error: give two PDF files or two folders.'; exit 1
}

# the words of the labels; what is not given is English
$words = @(($Labels -join ',') -split ',', 5)
function Get-Word([int]$index, [string]$default) {
  if ($index -lt $words.Count -and $words[$index]) { return $words[$index] }
  return $default
}
$labelBefore = Get-Word 0 'Before'; $labelAfter = Get-Word 1 'After'; $labelChanged = Get-Word 2 'Changed'
$labelPage = Get-Word 3 'Page'; $labelNoPage = Get-Word 4 'no page'

# the programs, installed with winget when they are missing
$packages = [ordered]@{ typst = 'Typst.Typst'; pdfinfo = 'oschwartz10612.Poppler' }
$purpose = @{ typst = '(draws the output)'; pdfinfo = '(reads PDF files)' }
$missing = @($packages.Keys | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing.Count -gt 0) {
  Write-Host 'Missing:'
  foreach ($program in $missing) { Write-Host ('  {0,-14} {1,-26} package {2}' -f $program, $purpose[$program], $packages[$program]) }
  foreach ($program in $missing) { Install-Program $packages[$program] }
}
foreach ($program in 'typst', 'pdfinfo', 'pdftotext', 'pdftoppm') {
  if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
    $package = if ($program -eq 'typst') { $packages['typst'] } else { $packages['pdfinfo'] }
    Write-Host "$program is missing: winget install $package, then open a new window"
    exit 1
  }
}

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) "pdf_compare_$PID"
$null = New-Item -ItemType Directory -Force -Path $tmpRoot
$utf8 = New-Object Text.UTF8Encoding $false

# The program that draws the output, the same in pdf_compare.sh and pdf_compare.ps1. It reads
# meta.txt (the labels and the file names, one a line), plan.csv (a line for each output page:
# the page of the first file, the page of the second (0 for none), their widths and heights
# in points, and what changed) and the two files, copied to before.pdf and after.pdf
$typstCode = @'
#let meta = read("meta.txt").split("\n").map(line => line.trim())
#let (lab-before, lab-after, lab-changed, lab-page, lab-nopage, name-before, name-after) = meta.slice(0, 7)
#let rows = csv("plan.csv")
#set text(font: ("Arial", "DejaVu Sans", "Libertinus Serif"), size: 11pt)

#let margin = 18pt
#let gap = 24pt
#let head = 16pt
#let label-height = 30pt
#let body-top = margin + head + label-height

// one side: the file name and page number, the label, and the page (or the empty box)
#let side(x, width, height, file, label, n, source) = {
  let said = if n == none { file } else { [#file, #lab-page #n] }
  place(top + left, dx: x, dy: margin,
    box(width: width, height: head, clip: true, text(fill: rgb("#555555"), said)))
  place(top + left, dx: x, dy: margin + head,
    box(width: width, height: label-height, text(size: 18pt, weight: "bold", label)))
  if n == none {
    place(top + left, dx: x, dy: body-top,
      rect(width: width, height: height, fill: rgb("#f6f6f6"),
        stroke: (paint: rgb("#999999"), thickness: 1pt, dash: "dashed")))
    place(top + left, dx: x, dy: body-top,
      box(width: width, height: height, align(center + horizon,
        text(size: 18pt, fill: rgb("#999999"), lab-nopage))))
  } else {
    place(top + left, dx: x, dy: body-top,
      rect(width: width, height: height, fill: white, stroke: 0.5pt + rgb("#999999")))
    place(top + left, dx: x, dy: body-top,
      image(source, page: n, width: width, height: height))
  }
}

#for row in rows {
  let i = int(row.at(0))
  let j = int(row.at(1))
  let (wb, hb, wa, ha) = row.slice(2, 6).map(value => float(value) * 1pt)
  let kind = row.at(6)
  let tall = calc.max(hb, ha)
  let wide = calc.max(2 * margin + wb + gap + wa, 380pt)
  let total = body-top + tall + margin
  page(width: wide, height: total, margin: 0pt, fill: rgb("#ececec"), {
    side(margin, wb, hb, name-before, lab-before, if i == 0 { none } else { i }, "before.pdf")
    side(margin + wb + gap, wa, ha, name-after, lab-after, if j == 0 { none } else { j }, "after.pdf")
    if kind != "same" {
      place(top + left, dx: 3pt, dy: 3pt,
        rect(width: wide - 6pt, height: total - 6pt, stroke: 6pt + red))
      place(top + right, dx: -margin - 6pt, dy: margin + head + 2pt,
        box(fill: red, radius: 3pt, inset: (x: 8pt, y: 4pt),
          text(fill: white, weight: "bold", size: 13pt, lab-changed)))
    }
  })
}
'@

# a full path, for what the rest of the script does after it moves to another folder
function Get-FullPath([string]$path) {
  return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)
}

# the number of pages of a PDF; 0 when pdfinfo cannot read it
function Get-PageCount([string]$file) {
  $line = pdfinfo $file 2> $null | Where-Object { $_ -match '^Pages:\s+\d+' } | Select-Object -First 1
  if ($line -match '^Pages:\s+(\d+)') { return [int]$Matches[1] }
  return 0
}

# the width and height of each page in points, as pdfinfo prints them (index 1 is the first page)
function Get-PageSizes([string]$file, [int]$n) {
  $widths = New-Object string[] ($n + 1); $heights = New-Object string[] ($n + 1)
  foreach ($line in @(pdfinfo -f 1 -l $n $file 2> $null)) {
    if ("$line" -match '^Page\s+(\d+)\s+size:\s+(\S+) x (\S+)') {
      $widths[[int]$Matches[1]] = $Matches[2]; $heights[[int]$Matches[1]] = $Matches[3]
    }
  }
  return , @($widths, $heights)
}

# the text of each page of a PDF as pdftotext writes it (index 1 is the first page). pdftotext
# writes a file, as what a program prints to PowerShell is not read as UTF-8 in Windows
# PowerShell 5.1
function Get-PageParts([string]$file, [int]$n) {
  $raw = Join-Path (Get-Location).ProviderPath "$file.txt"
  pdftotext -layout $file "$file.txt" 2> $null
  $text = ''
  if (Test-Path -LiteralPath $raw) { $text = [IO.File]::ReadAllText($raw, [Text.Encoding]::UTF8) }
  $parts = $text.Split([char]12)
  $pages = New-Object string[] ($n + 1)
  for ($i = 1; $i -le $n; $i++) {
    if ($i - 1 -lt $parts.Length) { $pages[$i] = $parts[$i - 1] } else { $pages[$i] = '' }
  }
  return , $pages
}

# the text of each page of a PDF, spaces squeezed, so that only words count
function Get-PageTexts([string]$file, [int]$n) {
  $parts = Get-PageParts $file $n
  $texts = New-Object string[] ($n + 1)
  for ($i = 1; $i -le $n; $i++) { $texts[$i] = ($parts[$i] -replace '[ \t\r\n]+', ' ').Trim(' ') }
  return , $texts
}

# the lines of each page of a PDF, for -Text: spaces squeezed as in Get-PageTexts; lines with
# nothing in them are left out (index 1 is the first page)
function Get-PageLines([string]$file, [int]$n) {
  $parts = Get-PageParts $file $n
  $pages = New-Object object[] ($n + 1)
  for ($i = 1; $i -le $n; $i++) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($row in $parts[$i].Split("`n")) {
      $row = ($row -replace '[ \t\r]+', ' ').Trim(' ')
      if ($row.Length -gt 0) { $lines.Add($row) }
    }
    $pages[$i] = $lines.ToArray()
  }
  return , $pages
}

# the md5 of the drawing of each page in a folder: pdftoppm numbers the files to the width of
# the last page number. Nothing when a page is missing
function Get-PageHashes([string]$folder, [int]$n) {
  $hashes = New-Object string[] ($n + 1)
  $md5 = [Security.Cryptography.MD5]::Create()
  for ($i = 1; $i -le $n; $i++) {
    $file = Join-Path (Join-Path (Get-Location).ProviderPath $folder) ('p-{0}.ppm' -f "$i".PadLeft("$n".Length, '0'))
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $hashes[$i] = [BitConverter]::ToString($md5.ComputeHash([IO.File]::ReadAllBytes($file))).Replace('-', '').ToLower()
  }
  return , $hashes
}

# The lining up of the pages, the same as in pdf_compare.sh. The pages are lined up three times:
# a longest common subsequence of the pages that have the same text and look; in each gap
# between those, one of the pages with the same text; in each gap that is left, the pages by
# their places. Get-Lcs puts the pairs it finds in $script:oi and $script:oj and returns how
# many; Add-Page adds a line to the plan
function Get-Lcs($k1, $k2, [int]$lo1, [int]$hi1, [int]$lo2, [int]$hi2) {
  $table = New-Object 'int[,]' ($hi1 + 2), ($hi2 + 2)
  for ($i = $hi1; $i -ge $lo1; $i--) {
    for ($j = $hi2; $j -ge $lo2; $j--) {
      if ([string]::Equals($k1[$i], $k2[$j])) { $table[$i, $j] = $table[($i + 1), ($j + 1)] + 1 }
      elseif ($table[($i + 1), $j] -ge $table[$i, ($j + 1)]) { $table[$i, $j] = $table[($i + 1), $j] }
      else { $table[$i, $j] = $table[$i, ($j + 1)] }
    }
  }
  $script:oi = New-Object System.Collections.Generic.List[int]
  $script:oj = New-Object System.Collections.Generic.List[int]
  $i = $lo1; $j = $lo2
  while ($i -le $hi1 -and $j -le $hi2) {
    if ([string]::Equals($k1[$i], $k2[$j])) { $script:oi.Add($i); $script:oj.Add($j); $i++; $j++ }
    elseif ($table[($i + 1), $j] -ge $table[$i, ($j + 1)]) { $i++ }
    else { $j++ }
  }
  return $script:oi.Count
}

function Add-Page([int]$i, [int]$j) {
  if ($i -eq 0) {
    $kind = 'added'
  } elseif ($j -eq 0) {
    $kind = 'removed'
  } else {
    $t = -not [string]::Equals($script:t1[$i], $script:t2[$j])
    $l = -not [string]::Equals($script:h1[$i], $script:h2[$j])
    if ($t -and $l) { $kind = 'both' } elseif ($t) { $kind = 'text' } elseif ($l) { $kind = 'look' } else { $kind = 'same' }
  }
  if ($i) { $wb = $script:bw[$i]; $hb = $script:bh[$i] } else { $wb = $script:aw[$j]; $hb = $script:ah[$j] }
  if ($j) { $wa = $script:aw[$j]; $ha = $script:ah[$j] } else { $wa = $script:bw[$i]; $ha = $script:bh[$i] }
  $script:plan.Add("$i,$j,$wb,$hb,$wa,$ha,$kind")
}

function Add-Gap([int]$lo1, [int]$hi1, [int]$lo2, [int]$hi2) {
  if ($lo1 -gt $hi1 -and $lo2 -gt $hi2) { return }
  $m = 0
  if ($lo1 -le $hi1 -and $lo2 -le $hi2) { $m = Get-Lcs $script:t1 $script:t2 $lo1 $hi1 $lo2 $hi2 }
  $g1 = @($script:oi); $g2 = @($script:oj)
  $x = $lo1; $y = $lo2
  for ($k = 1; $k -le $m + 1; $k++) {
    if ($k -le $m) { $a = $g1[$k - 1]; $b = $g2[$k - 1] } else { $a = $hi1 + 1; $b = $hi2 + 1 }
    while ($x -lt $a -and $y -lt $b) { Add-Page $x $y; $x++; $y++ }
    while ($x -lt $a) { Add-Page $x 0; $x++ }
    while ($y -lt $b) { Add-Page 0 $y; $y++ }
    if ($k -le $m) { Add-Page $a $b; $x = $a + 1; $y = $b + 1 }
  }
}

# the plan: a line for each output page, from the texts, the drawings and the sizes of both files
function Get-Plan([int]$nb, [int]$na) {
  $script:plan = New-Object System.Collections.Generic.List[string]
  $f1 = New-Object string[] ($nb + 1); $f2 = New-Object string[] ($na + 1)
  for ($i = 1; $i -le $nb; $i++) { $f1[$i] = $script:t1[$i] + [char]28 + $script:h1[$i] }
  for ($j = 1; $j -le $na; $j++) { $f2[$j] = $script:t2[$j] + [char]28 + $script:h2[$j] }
  $n = Get-Lcs $f1 $f2 1 $nb 1 $na
  $a1 = @($script:oi) + ($nb + 1); $a2 = @($script:oj) + ($na + 1)
  $p = 1; $q = 1
  for ($k = 1; $k -le $n + 1; $k++) {
    Add-Gap $p ($a1[$k - 1] - 1) $q ($a2[$k - 1] - 1)
    if ($k -le $n) { Add-Page $a1[$k - 1] $a2[$k - 1] }
    $p = $a1[$k - 1] + 1; $q = $a2[$k - 1] + 1
  }
}

# the text that changed, for -Text, the same as in pdf_compare.sh: for each page whose text
# changed, the lines removed and added, from the longest common subsequence of the lines (the
# lines that are the same at the start and at the end of a page are left out of it first).
# $script:plan, $script:l1 and $script:l2 (the lines of each page) are the input
function Write-PageDiff([string[]]$x, [string[]]$y, [int]$cap) {
  $n1 = $x.Count; $n2 = $y.Count
  $lo = 0
  while ($lo -lt $n1 -and $lo -lt $n2 -and [string]::Equals($x[$lo], $y[$lo])) { $lo++ }
  $h1 = $n1 - 1; $h2 = $n2 - 1
  while ($h1 -ge $lo -and $h2 -ge $lo -and [string]::Equals($x[$h1], $y[$h2])) { $h1--; $h2-- }
  $m = 0
  # a block above 1000000 cells is not lined up (the same limit in pdf_compare.sh): all its
  # lines are shown as removed and added
  if ($lo -le $h1 -and $lo -le $h2 -and ($h1 - $lo + 1) * ($h2 - $lo + 1) -le 1000000) { $m = Get-Lcs $x $y $lo $h1 $lo $h2 }
  $g1 = @($script:oi); $g2 = @($script:oj)
  $total = 0; $p = $lo; $q = $lo
  $shown = New-Object System.Collections.Generic.List[string]
  for ($k = 1; $k -le $m + 1; $k++) {
    if ($k -le $m) { $a = $g1[$k - 1]; $b = $g2[$k - 1] } else { $a = $h1 + 1; $b = $h2 + 1 }
    while ($p -lt $a) { $total++; if ($total -le $cap) { $shown.Add("    - $($x[$p])") }; $p++ }
    while ($q -lt $b) { $total++; if ($total -le $cap) { $shown.Add("    + $($y[$q])") }; $q++ }
    $p = $a + 1; $q = $b + 1
  }
  foreach ($line in $shown) { Write-Host $line }
  if ($total -gt $cap) {
    $more = $total - $cap
    $word = if ($more -eq 1) { 'line' } else { 'lines' }
    Write-Host "    ... and $more more $word"
  }
}

function Write-TextChanges {
  $started = $false
  foreach ($row in $script:plan) {
    $field = $row.Split(',')
    $i = [int]$field[0]; $j = [int]$field[1]; $kind = $field[6]
    if ($kind -ne 'text' -and $kind -ne 'both' -and $kind -ne 'added' -and $kind -ne 'removed') { continue }
    if (-not $started) { Write-Host ''; $started = $true }
    if ($kind -eq 'added') { Write-Host "  Page ${j}: added"; continue }
    if ($kind -eq 'removed') { Write-Host "  Before page ${i}: removed"; continue }
    $head = "  Page $j"
    if ($i -ne $j) { $head += " (before $i)" }
    Write-Host "${head}:"
    Write-PageDiff @($script:l1[$i]) @($script:l2[$j]) 20
  }
}

# compares two PDFs and writes the output. Returns Failed, the number of pages that Changed and
# whether an output file was Made
function Compare-Pair([string]$before, [string]$after, [string]$output) {
  $result = [pscustomobject]@{ Failed = $true; Changed = 0; Made = 0 }
  $work = Join-Path $tmpRoot ([guid]::NewGuid().ToString('N'))
  $outputFull = Get-FullPath $output
  # the files are copied under names of ASCII letters, as typst reads only files inside its
  # root folder, which is this one (the files can be on other drives, or have any name); and
  # no Greek letter or other is then in what is passed to the programs
  try {
    $null = New-Item -ItemType Directory -Path $work -ErrorAction Stop
    Copy-Item -LiteralPath $before -Destination (Join-Path $work 'before.pdf') -ErrorAction Stop
    Copy-Item -LiteralPath $after -Destination (Join-Path $work 'after.pdf') -ErrorAction Stop
  } catch {
    Write-Host "Error: cannot copy the files to $work" -ForegroundColor Red; return $result
  }
  Push-Location $work
  $savedFolder = [Environment]::CurrentDirectory
  [Environment]::CurrentDirectory = $work
  try {
    $nb = Get-PageCount 'before.pdf'; $na = Get-PageCount 'after.pdf'
    if ($nb -lt 1) { Write-Host "Error: pdfinfo cannot read '$before' as a PDF." -ForegroundColor Red; return $result }
    if ($na -lt 1) { Write-Host "Error: pdfinfo cannot read '$after' as a PDF." -ForegroundColor Red; return $result }

    # the texts and the drawings (60 dots to the inch: a thin line and a color still show)
    $null = New-Item -ItemType Directory -Path 'b', 'a'
    $script:t1 = Get-PageTexts 'before.pdf' $nb; $script:t2 = Get-PageTexts 'after.pdf' $na
    if ($showText) { $script:l1 = Get-PageLines 'before.pdf' $nb; $script:l2 = Get-PageLines 'after.pdf' $na }
    pdftoppm -r 60 before.pdf b/p 2> $null
    pdftoppm -r 60 after.pdf a/p 2> $null
    $script:h1 = Get-PageHashes 'b' $nb
    if (-not $script:h1) { Write-Host "Error: poppler cannot draw all the pages of '$before'." -ForegroundColor Red; return $result }
    $script:h2 = Get-PageHashes 'a' $na
    if (-not $script:h2) { Write-Host "Error: poppler cannot draw all the pages of '$after'." -ForegroundColor Red; return $result }
    $sizes = Get-PageSizes 'before.pdf' $nb; $script:bw = $sizes[0]; $script:bh = $sizes[1]
    $sizes = Get-PageSizes 'after.pdf' $na; $script:aw = $sizes[0]; $script:ah = $sizes[1]
    Get-Plan $nb $na

    # what the summary says: the pages of each kind of change (a page that moved is i>j: its
    # number before and after)
    $sheets = $script:plan.Count; $same = 0
    $lists = @{}
    foreach ($line in $script:plan) {
      $field = $line.Split(',')
      $kind = $field[6]
      if ($kind -eq 'same') { $same++; continue }
      if ($kind -eq 'added') { $page = $field[1] }
      elseif ($kind -eq 'removed') { $page = $field[0] }
      elseif ($field[0] -eq $field[1]) { $page = $field[0] }
      else { $page = "$($field[0])>$($field[1])" }
      if ($lists.ContainsKey($kind)) { $lists[$kind] += ", $page" } else { $lists[$kind] = $page }
    }
    $changed = $sheets - $same
    Write-Host "  Pages:         $nb before, $na after"
    if ($changed -eq 0) {
      Write-Host "  Compared:      $(Format-Count $sheets 'page'), none changed"
    } else {
      Write-Host "  Compared:      $(Format-Count $sheets 'page'), $changed changed"
      $titles = [ordered]@{ text = 'Text'; look = 'Look'; both = 'Text and look'; added = 'Added'; removed = 'Removed' }
      foreach ($kind in $titles.Keys) {
        if ($lists.ContainsKey($kind)) { Write-Host ('  {0,-15}{1}' -f "$($titles[$kind]):", $lists[$kind]) }
      }
    }

    $rows = @($script:plan)
    if ($onlyChanged) {
      $rows = @($rows | Where-Object { -not $_.EndsWith(',same') })
      if ($rows.Count -eq 0) { Write-Host '  Output:        none (no changes)'; $result.Failed = $false; return $result }
    }
    [IO.File]::WriteAllText((Join-Path $work 'plan.csv'), (($rows -join "`n") + "`n"), $utf8)
    $meta = $labelBefore, $labelAfter, $labelChanged, $labelPage, $labelNoPage, (Split-Path $before -Leaf), (Split-Path $after -Leaf)
    [IO.File]::WriteAllText((Join-Path $work 'meta.txt'), (($meta -join "`n") + "`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $work 'compare.typ'), $typstCode, $utf8)
    # On Windows through cmd, so that what typst writes to stderr is text, not errors of
    # PowerShell 5.1
    if ($env:OS -eq 'Windows_NT') {
      cmd /c 'typst compile --root . compare.typ out.pdf 2> typst.log'
    } else {
      typst compile --root . compare.typ out.pdf 2> typst.log
    }
    if ($LASTEXITCODE -ne 0) {
      Write-Host 'Error: typst could not make the output:' -ForegroundColor Red
      if (Test-Path -LiteralPath 'typst.log') { Get-Content -LiteralPath 'typst.log' | ForEach-Object { Write-Host "  $_" } }
      return $result
    }
  } finally {
    [Environment]::CurrentDirectory = $savedFolder
    Pop-Location
  }
  try {
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $outputFull -Parent) -ErrorAction Stop
    Move-Item -LiteralPath (Join-Path $work 'out.pdf') -Destination $outputFull -Force -ErrorAction Stop
  } catch {
    Write-Host "Error: cannot write '$output'." -ForegroundColor Red; return $result
  }
  $result.Failed = $false; $result.Changed = $changed; $result.Made = 1
  Write-Host "  Output:        $output"
  if ($showText) { Write-TextChanges }
  return $result
}

# the output file of a pair, from the name of the second file: NAME_compare.pdf
function Get-OutputName([string]$file) {
  return ((Split-Path $file -Leaf) -replace '\.[Pp][Dd][Ff]$', '') + '_compare.pdf'
}

# a path made of a folder and a name, without a second slash after a folder such as /
function Join-Name([string]$folder, [string]$name) {
  if (-not $folder) { return $name }
  if ($folder.EndsWith('/') -or $folder.EndsWith('\')) { return "$folder$name" }
  return "$folder$sep$name"
}

function Compare-All {
  # what is compared: the files of each pair, how they are called, and the output of each
  $befores = @(); $afters = @(); $outputs = @(); $titles = @(); $onlyBefore = @(); $onlyAfter = @()
  if ($folders) {
    # typed string[], so that Sort uses the ordinal comparer (an object[] is sorted without it)
    [string[]]$listBefore = @(Get-ChildItem -LiteralPath $beforeArg -File | Where-Object { $_.Extension -ieq '.pdf' } | ForEach-Object Name)
    [string[]]$listAfter = @(Get-ChildItem -LiteralPath $afterArg -File | Where-Object { $_.Extension -ieq '.pdf' } | ForEach-Object Name)
    [Array]::Sort($listBefore, [StringComparer]::Ordinal); [Array]::Sort($listAfter, [StringComparer]::Ordinal)
    $outDir = $outputArg
    if (-not $outDir) { $outDir = Join-Name $afterArg 'compare' }
    foreach ($name in $listBefore) {
      if ($listAfter -ccontains $name) {
        $befores += Join-Name $beforeArg $name; $afters += Join-Name $afterArg $name
        $outputs += Join-Name $outDir (Get-OutputName $name); $titles += $name
      } else {
        $onlyBefore += $name
      }
    }
    foreach ($name in $listAfter) {
      if (-not ($listBefore -ccontains $name)) { $onlyAfter += $name }
    }
    if ($befores.Count -eq 0) {
      Write-Host 'No PDF has the same name in both folders.'
      if ($onlyBefore.Count -gt 0) { Write-Host "Only in ${beforeArg}: $($onlyBefore -join ' ')" }
      if ($onlyAfter.Count -gt 0) { Write-Host "Only in ${afterArg}: $($onlyAfter -join ' ')" }
      return 1
    }
  } else {
    $befores = @($beforeArg); $afters = @($afterArg)
    $outName = Get-OutputName $afterArg
    if (-not $outputArg) {
      $outputs = @(Join-Name (Split-Path $afterArg -Parent) $outName)
    } elseif (Test-Path -LiteralPath $outputArg -PathType Container) {
      $outputs = @(Join-Name $outputArg $outName)
    } else {
      $outputs = @($outputArg)
    }
    $nameBefore = Split-Path $beforeArg -Leaf; $nameAfter = Split-Path $afterArg -Leaf
    if ($nameBefore -ceq $nameAfter) { $titles = @($nameAfter) } else { $titles = @("$nameBefore -> $nameAfter") }
  }

  # an output file is never one of the files that are compared
  $compare = if ($env:OS -eq 'Windows_NT') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
  for ($i = 0; $i -lt $outputs.Count; $i++) {
    $out = Get-FullPath $outputs[$i]
    foreach ($file in $befores[$i], $afters[$i]) {
      if ((Test-Path -LiteralPath $out) -and [string]::Equals($out, (Get-FullPath $file), $compare)) {
        Write-Host "Error: the output '$($outputs[$i])' is one of the files that are compared."; return 1
      }
    }
  }

  # an output file that exists is replaced only when asked, or with -Yes
  $exists = @($outputs | Where-Object { Test-Path -LiteralPath $_ })
  if ($exists.Count -gt 0 -and -not $assumeYes) {
    Write-Host 'Already there:'
    foreach ($file in $exists) { Write-Host "  $file" }
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to replace them'; return 1
    }
    if (-not (Test-Yes "Replace $(Format-Count $exists.Count 'file')?")) { Write-Host 'Nothing was changed'; return 0 }
  }

  $made = 0; $failed = 0; $nothing = 0
  $withChanges = @(); $withoutChanges = @(); $failedNames = @()
  for ($i = 0; $i -lt $befores.Count; $i++) {
    if ($i -gt 0) { Write-Host '' }
    Write-Banner $titles[$i]
    $pair = @(Compare-Pair $befores[$i] $afters[$i] $outputs[$i])[-1]
    if ($pair.Failed) {
      $failed++; $failedNames += $titles[$i]
      continue
    }
    if ($pair.Made -eq 1) { $made++ } else { $nothing++ }
    if ($pair.Changed -gt 0) { $withChanges += $titles[$i] } else { $withoutChanges += $titles[$i] }
  }

  if ($folders) {
    Write-Host ''
    Write-Banner 'Summary'
    foreach ($row in @(
        @('With changes', $withChanges), @('Without changes', $withoutChanges),
        @('Only in before', $onlyBefore), @('Only in after', $onlyAfter))) {
      if ($row[1].Count -gt 0) { Write-Host ('  {0,-18}{1}' -f "$($row[0]):", ($row[1] -join ', ')) }
    }
    if ($failedNames.Count -gt 0) { Write-Host ('  {0,-18}{1}' -f 'Failed:', ($failedNames -join ', ')) -ForegroundColor Red }
    Write-Host ''
    Write-Totals 'pairs' $made $failed $nothing
  }
  if ($failed -gt 0) { return 1 }
  return 0
}

$status = 1
# Greek and other letters of the PDF text and of the names are shown as they are
$oldEncoding = $null
try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = $utf8 } catch { $oldEncoding = $null }
try { $status = Compare-All } finally {
  if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
  Remove-Temporary $tmpRoot
}
exit $status
