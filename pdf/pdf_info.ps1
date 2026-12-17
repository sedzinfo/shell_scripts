# .SYNOPSIS
# Shows the facts of PDF files, a card for each: the size of the file and the number of pages;
# the page sizes (each size with the pages that have it, named when it is a standard paper such
# as A4 or Letter, in points, inches, millimeters and centimeters), the orientation and the
# rotation; the PDF version; the title, author, subject, keywords, creator (the program that
# made it), producer and the dates it was created and modified; whether it is encrypted and
# what that forbids; whether it is tagged (made for screen readers); and whether it has form
# fields, JavaScript and attached files. A folder stands for the PDF files in it. Several files
# get a banner each. With --tsv it prints one line for each file instead, separated by tabs,
# with the titles on the first line, to open in a spreadsheet. Nothing is changed.
# Uses pdfinfo and pdfdetach (Poppler), installed with winget when missing.
#   pdf_info.ps1 report.pdf              the card of one file
#   pdf_info.ps1 a.pdf b.pdf folder      several files, a banner for each
#   pdf_info.ps1 --tsv *.pdf > info.tsv  one line for each file, to open in a spreadsheet
# With several files the Summary at the end names the files that could not be read.
# The exit code is 1 if a file is missing, is not a PDF or cannot be read.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Arguments
)

$tsv = $false
$paths = @()
foreach ($arg in $Arguments) {
  if ($arg -eq '--tsv') { $tsv = $true }
  elseif ($arg -like '-*') { Write-Host "Unknown option: $arg (help: pdf_info.ps1 -?)"; exit 1 }
  else { $paths += $arg }
}

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

if ($paths.Count -eq 0) { Write-Host 'Usage: pdf_info.ps1 [--tsv] <pdf-file or folder> [more ...]'; exit 1 }

if (-not (Get-Command pdfinfo -ErrorAction SilentlyContinue)) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'pdfinfo', '(reads PDF files)', 'oschwartz10612.Poppler')
  Install-Program 'oschwartz10612.Poppler'
}
foreach ($program in 'pdfinfo', 'pdfdetach') {
  if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
    Write-Host "$program is missing: winget install oschwartz10612.Poppler, then open a new window"; exit 1
  }
}

# the standard papers, their sides in points (the shorter first), as in pdf_info.sh
$papers = @(
  @('A0', 2383.94, 3370.39), @('A1', 1683.78, 2383.94), @('A2', 1190.55, 1683.78), @('A3', 841.89, 1190.55),
  @('A4', 595.28, 841.89), @('A5', 419.53, 595.28), @('A6', 297.64, 419.53), @('B4', 708.66, 1000.63),
  @('B5', 498.90, 708.66), @('Letter', 612, 792), @('Legal', 612, 1008), @('Tabloid', 792, 1224),
  @('Executive', 522, 756)
)

# the name of a standard paper that fits the sides, within 2 points; empty when there is none
function Get-PaperName([double]$w, [double]$h) {
  $short = [math]::Min($w, $h); $long = [math]::Max($w, $h)
  foreach ($paper in $papers) {
    if ([math]::Abs($short - $paper[1]) -le 2 -and [math]::Abs($long - $paper[2]) -le 2) { return $paper[0] }
  }
  return ''
}

# a number with two decimals, a tie going up as in pdf_info.sh, and a point as the decimal mark
# in every language
function Format-Two([double]$value) {
  return [math]::Round([decimal]$value, 2, [MidpointRounding]::AwayFromZero).ToString('0.00', [cultureinfo]::InvariantCulture)
}

# the four units of a size in points: points, inches, millimeters and centimeters
function Format-Units([double]$w, [double]$h) {
  return ('{0} x {1} pt, {2} x {3} in, {4} x {5} mm, {6} x {7} cm' -f (Format-Two $w), (Format-Two $h),
    (Format-Two ($w / 72)), (Format-Two ($h / 72)), (Format-Two ($w / 72 * 25.4)), (Format-Two ($h / 72 * 25.4)),
    (Format-Two ($w / 72 * 2.54)), (Format-Two ($h / 72 * 2.54)))
}

# a list of page numbers as ranges: 1-3, 5
function Format-Ranges([int[]]$list) {
  $parts = @()
  $start = $list[0]; $prev = $list[0]
  for ($i = 1; $i -le $list.Count; $i++) {
    if ($i -lt $list.Count -and $list[$i] -eq $prev + 1) { $prev = $list[$i]; continue }
    if ($start -eq $prev) { $parts += "$start" } else { $parts += "$start-$prev" }
    if ($i -lt $list.Count) { $start = $list[$i]; $prev = $list[$i] }
  }
  return $parts -join ', '
}

# a number of bytes as KB, MB or GB
function Format-Bytes([double]$b) {
  $c = [cultureinfo]::InvariantCulture
  if ($b -lt 1024) { return ('{0} bytes' -f [int64]$b) }
  if ($b -lt 1048576) { return ($b / 1024).ToString('0.0', $c) + ' KB' }
  if ($b -lt 1073741824) { return ($b / 1048576).ToString('0.0', $c) + ' MB' }
  return ($b / 1073741824).ToString('0.0', $c) + ' GB'
}

# the text after "Name:" in what pdfinfo printed, without the spaces around it
function Get-InfoField([string[]]$info, [string]$name) {
  foreach ($line in $info) {
    if ($line.StartsWith($name + ':')) { return $line.Substring($name.Length + 1).Trim() }
  }
  return ''
}

# a PDF date, as pdfinfo -isodates gives it, 2026-12-10T14:30:00+02, with a space for the T
function Get-DateText([string]$text) { return $text -creplace '^(\d{4}-\d{2}-\d{2})T', '$1 ' }

# the pages of a file by size, as pdf_info.sh: the sizes (label, units, pages, how many) and the
# rotations (angle, pages). A page turned by 90 or 270 degrees counts with its sides swapped,
# as it shows on the screen. A page whose sides are within a point of the first page of a size
# is of that size.
function Get-PageSizes([string]$path, [int]$pages) {
  $c = [cultureinfo]::InvariantCulture
  $widths = @{}; $heights = @{}; $rotations = @{}
  foreach ($line in @(pdfinfo -enc UTF-8 -f 1 -l $pages $path 2> $null)) {
    if ($line -match '^Page\s+(\d+) size:\s+(\S+) x (\S+) pts') {
      $widths[[int]$Matches[1]] = [double]::Parse($Matches[2], $c)
      $heights[[int]$Matches[1]] = [double]::Parse($Matches[3], $c)
    } elseif ($line -match '^Page\s+(\d+) rot:\s+(-?\d+)') {
      $rotations[[int]$Matches[1]] = ((([int]$Matches[2]) % 360) + 360) % 360
    }
  }
  $order = @(); $pageLists = @{}; $labels = @{}; $unitTexts = @{}; $turned = @{}; $groupW = @{}; $groupH = @{}
  for ($p = 1; $p -le $pages; $p++) {
    if (-not $widths.ContainsKey($p)) { continue }
    $dw = $widths[$p]; $dh = $heights[$p]
    $angle = 0
    if ($rotations.ContainsKey($p)) { $angle = $rotations[$p] }
    if ($angle -eq 90 -or $angle -eq 270) { $dw = $heights[$p]; $dh = $widths[$p] }
    $key = $null
    foreach ($k in $order) {
      if ([math]::Abs($dw - $groupW[$k]) -le 1 -and [math]::Abs($dh - $groupH[$k]) -le 1) { $key = $k; break }
    }
    if ($null -eq $key) {
      $key = $p
      $order += $key
      $groupW[$key] = $dw; $groupH[$key] = $dh
      $pageLists[$key] = @()
      $orientation = 'square'
      if ($dw -lt $dh) { $orientation = 'portrait' } elseif ($dw -gt $dh) { $orientation = 'landscape' }
      $name = Get-PaperName $dw $dh
      if ($name) { $labels[$key] = "$name $orientation" } else { $labels[$key] = $orientation }
      $unitTexts[$key] = Format-Units $dw $dh
    }
    $pageLists[$key] += $p
    if ($angle -ne 0) {
      if (-not $turned.ContainsKey($angle)) { $turned[$angle] = @() }
      $turned[$angle] += $p
    }
  }
  $sizes = @()
  foreach ($key in $order) {
    $sizes += , @($labels[$key], $unitTexts[$key], (Format-Ranges $pageLists[$key]), $pageLists[$key].Count)
  }
  $rots = @()
  foreach ($angle in 90, 180, 270) {
    if ($turned.ContainsKey($angle)) { $rots += , @($angle, (Format-Ranges $turned[$angle])) }
  }
  return @{ sizes = $sizes; rots = $rots }
}

# one line of a card: the title in grey, padded to 15 characters, and the text
function Write-Line([string]$title, [string]$text) {
  Write-Host ('  ' + $title.PadRight(15)) -ForegroundColor DarkGray -NoNewline
  Write-Host (' ' + $text)
}

# an error message; in the table of --tsv it would be a wrong line
function Write-Problem([string]$message) {
  if ($tsv) { [Console]::Error.WriteLine($message) } else { Write-Host $message }
}

# the facts of a file, as a hashtable; $null, after saying why, when the file cannot be read
function Read-PdfFile([string]$file) {
  $path = (Resolve-Path -LiteralPath $file).ProviderPath
  $head = New-Object byte[] 1024
  $stream = [IO.File]::OpenRead($path)
  try { $got = $stream.Read($head, 0, 1024) } finally { $stream.Dispose() }
  if ([Text.Encoding]::GetEncoding(28591).GetString($head, 0, $got) -notmatch '%PDF-') {
    Write-Problem "Error: '$file' is not a PDF."
    return $null
  }
  $info = @(pdfinfo -enc UTF-8 -isodates $path 2> $null)
  if (-not ($info | Where-Object { $_ -like 'Pages:*' })) {
    $said = (& pdfinfo $path 2>&1 | Out-String)
    if ($said -match 'Incorrect password') { Write-Problem "Error: '$file' needs a password to open." }
    else { Write-Problem "Error: pdfinfo cannot read '$file' as a PDF." }
    return $null
  }
  $facts = @{}
  $facts.bytes = (Get-InfoField $info 'File size') -replace '\s.*', ''
  $facts.pages = [int](Get-InfoField $info 'Pages')
  $facts.version = Get-InfoField $info 'PDF version'
  foreach ($name in 'Title', 'Author', 'Subject', 'Keywords', 'Creator', 'Producer') { $facts[$name] = Get-InfoField $info $name }
  $facts.created = Get-DateText (Get-InfoField $info 'CreationDate')
  $facts.modified = Get-DateText (Get-InfoField $info 'ModDate')
  $facts.tagged = Get-InfoField $info 'Tagged'
  $facts.javascript = Get-InfoField $info 'JavaScript'
  $form = Get-InfoField $info 'Form'
  if ($form -eq 'none') { $facts.form = 'no' } else { $facts.form = "yes ($form)" }
  # Encrypted: yes (print:yes copy:no change:no addNotes:no algorithm:AES)
  $encrypted = Get-InfoField $info 'Encrypted'
  $facts.algorithm = ''; $facts.forbidden = ''
  if ($encrypted -like 'yes*') {
    if ($encrypted -match 'algorithm:([^ )]*)') { $facts.algorithm = $Matches[1] }
    $forbidden = @()
    foreach ($pair in @('print', 'printing'), @('copy', 'copying'), @('change', 'changing'), @('addNotes', 'adding notes')) {
      if ($encrypted -like "*$($pair[0]):no*") { $forbidden += $pair[1] }
    }
    $facts.forbidden = $forbidden -join ', '
    $encrypted = 'yes'
  }
  $facts.encrypted = $encrypted
  $names = @()
  foreach ($line in @(pdfdetach -enc UTF-8 -list $path 2> $null)) {
    if ($line -match '^\d+: (.*)$') { $names += $Matches[1] }
  }
  $facts.attached = $names -join ', '
  $facts.nAttached = 0
  $listing = @(pdfdetach -list $path 2> $null)
  if ($LASTEXITCODE -ne 0) {
    # "none" would be a claim about a file that could not be asked
    Write-Problem "Error: pdfdetach cannot list the attached files of '$file'."
    return $null
  }
  foreach ($line in $listing) {
    if ($line -match '^(\d+) embedded files?') { $facts.nAttached = [int]$Matches[1] }
  }
  $sizes = Get-PageSizes $path $facts.pages
  $facts.sizes = $sizes.sizes
  $facts.rots = $sizes.rots
  return $facts
}

# the card of one file
function Write-Card([string]$file, [hashtable]$f, [bool]$several) {
  # with several files the banner has the name
  if (-not $several) { Write-Line 'File:' $file }
  Write-Line 'Size:' ("$(Format-Bytes $f.bytes) ($($f.bytes) bytes)")
  Write-Line 'Pages:' "$($f.pages)"
  $kind = 'Page size:'
  if ($f.sizes.Count -gt 1) { $kind = 'Page sizes:' }
  foreach ($size in $f.sizes) {
    $where = ''
    if ($size[3] -eq $f.pages) { if ($f.pages -ne 1) { $where = ' (all pages)' } }
    elseif ($size[3] -eq 1) { $where = " (page $($size[2]))" }
    else { $where = " (pages $($size[2]))" }
    Write-Line $kind ($size[0] + $where)
    Write-Line '' ('  ' + $size[1])
    $kind = ''
  }
  $sentence = @()
  foreach ($rot in $f.rots) { $sentence += "$($rot[0]) degrees: pages $($rot[1])" }
  if ($sentence.Count -eq 0) { $sentence = @('none') }
  Write-Line 'Rotation:' ($sentence -join '; ')
  Write-Line 'PDF version:' $f.version
  foreach ($name in 'Title', 'Author', 'Subject', 'Keywords', 'Creator', 'Producer') {
    $text = $f[$name]; if (-not $text) { $text = '-' }
    Write-Line "${name}:" $text
  }
  $created = $f.created; if (-not $created) { $created = '-' }
  $modified = $f.modified; if (-not $modified) { $modified = '-' }
  Write-Line 'Created:' $created
  Write-Line 'Modified:' $modified
  if ($f.encrypted -eq 'yes') {
    $text = 'yes'; if ($f.algorithm) { $text = "yes ($($f.algorithm))" }
    Write-Line 'Encrypted:' $text
    $forbidden = $f.forbidden; if (-not $forbidden) { $forbidden = 'nothing' }
    Write-Line 'Forbidden:' $forbidden
  } else {
    Write-Line 'Encrypted:' 'no'
  }
  Write-Line 'Tagged:' $f.tagged
  Write-Line 'Form fields:' $f.form
  Write-Line 'JavaScript:' $f.javascript
  if ($f.nAttached -gt 0) { Write-Line 'Attached files:' "$($f.nAttached) ($($f.attached))" } else { Write-Line 'Attached files:' 'none' }
}

# the line of one file for --tsv: the same facts, tabs and line breaks in them turned into spaces
function Write-Row([string]$file, [hashtable]$f) {
  $sizes = @(); foreach ($size in $f.sizes) { $sizes += $size[0] }
  $turned = @(); foreach ($rot in $f.rots) { $turned += "$($rot[0]) degrees: pages $($rot[1])" }
  $rotation = 'none'; if ($turned.Count -gt 0) { $rotation = $turned -join '; ' }
  $cells = @($file, $f.bytes, $f.pages, ($sizes -join '; '), $rotation, $f.version, $f.Title, $f.Author, $f.Subject,
    $f.Keywords, $f.Creator, $f.Producer, $f.created, $f.modified, $f.encrypted, $f.forbidden, $f.tagged, $f.form,
    $f.javascript, $f.nAttached)
  $out = @()
  foreach ($cell in $cells) { $out += ("$cell" -replace "[`t`r`n]", ' ') }
  Write-Host ($out -join "`t")
}

# the files: a folder stands for the PDF files in it, by name
$files = @()
$failed = $false
$bad = @()
$readOk = 0
foreach ($arg in $paths) {
  if (Test-Path -LiteralPath $arg -PathType Container) {
    $names = [string[]]@(Get-ChildItem -LiteralPath $arg -File | Where-Object { $_.Extension -ieq '.pdf' } | ForEach-Object { $_.Name })
    if ($names.Count -eq 0) {
      Write-Problem "Error: no PDF files in '$arg'."
      $failed = $true; $bad += $arg
    }
    [Array]::Sort($names, [StringComparer]::Ordinal)
    foreach ($name in $names) { $files += Join-Path $arg $name }
  } elseif ($arg -match '[*?]' -and -not (Test-Path -LiteralPath $arg)) {
    # PowerShell does not expand *.pdf for a script, as the shell does for pdf_info.sh
    $found = [string[]]@(Get-ChildItem -Path $arg -File | ForEach-Object { $_.FullName })
    [Array]::Sort($found, [StringComparer]::Ordinal)
    if ($found.Count -eq 0) { $files += $arg } else { $files += $found }
  } else {
    $files += $arg
  }
}

# Windows PowerShell reads what a program prints with the code page of the console, so Greek
# is garbled unless it is UTF-8 (what pdfinfo prints with -enc UTF-8); the old setting comes
# back at the end
$oldEncoding = $null
try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { $oldEncoding = $null }
$several = $files.Count -gt 1
$first = $true
try {
  foreach ($file in $files) {
    # with several files each one starts with its banner, also one that is missing, so that
    # its message is not taken for one about the file before it
    if (-not $tsv -and $several) { Write-Host ''; Write-Banner $file }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
      Write-Problem "Error: File '$file' not found."
      $failed = $true; $bad += $file
      continue
    }
    $facts = Read-PdfFile $file
    if (-not $facts) { $failed = $true; $bad += $file; continue }
    $readOk++
    if ($tsv) {
      if ($first) {
        Write-Host (@('file', 'bytes', 'pages', 'page_sizes', 'rotation', 'pdf_version', 'title', 'author', 'subject', 'keywords',
          'creator', 'producer', 'created', 'modified', 'encrypted', 'forbidden', 'tagged', 'form_fields', 'javascript',
          'attached_files') -join "`t")
        $first = $false
      }
      Write-Row $file $facts
    } else {
      Write-Card $file $facts $several
    }
  }
  if (-not $tsv -and $several) {
    Write-Host ''; Write-Banner 'Summary'
    Write-Host "  $(Format-Count $readOk 'file') read"
    if ($bad.Count -eq 0) { Write-Host '  All files could be read.' }
    else { Write-Host '  ' -NoNewline; Write-Host 'Cannot be read:' -ForegroundColor Red -NoNewline; Write-Host (' ' + ($bad -join ', ')) }
  }
} finally {
  if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
}
if ($failed) { exit 1 }
