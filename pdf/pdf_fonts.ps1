# .SYNOPSIS
# Lists the fonts of PDF files and flags the ones that cause trouble. For each font it shows the
# name (without the ABCDEF+ that marks a subset), whether it is embedded, whether its text can
# be searched, whether it is a subset and its type. A font that is not embedded is not in the
# file: the PDF looks different, or wrong, on a computer without that font, and print shops
# refuse such files. Text that cannot be searched is text that comes out as nonsense when it is
# copied or searched, which matters for Greek: the font has no ToUnicode map, and its encoding
# does not tell the letters either (a font in a plain Latin encoding is fine without one). A
# subset holds only the letters the file uses: that is normal, and good. It takes files and
# folders (the PDFs in a folder, not those in the folders inside it); several files get a banner
# each, and the Summary names the files with problems. From 3 files on it also lists the fonts
# that only some of the files use: in a batch made from one template that can be a fallback
# font, which typst takes for letters the main font lacks (information only). With --tsv it
# prints one line for each font instead, separated by tabs (file, font, type, embedded, subset,
# searchable), with the titles on the first line, to open in a spreadsheet.
# Uses pdffonts (Poppler), installed with winget when missing.
#   pdf_fonts.ps1 report.pdf                the fonts of one file
#   pdf_fonts.ps1 a.pdf folder              several files, a banner for each
#   pdf_fonts.ps1 --tsv *.pdf | Out-File -Encoding utf8 fonts.tsv   one line for each font, to open in a spreadsheet
#   pdf_fonts.ps1 --strict *.pdf            text that cannot be searched is an error too
# The exit code is 1 if a font is not embedded, or a file is missing, is not a PDF or cannot be
# read. Text that cannot be searched does not make it 1 (a PDF with a symbol font of its own is
# no fault of the file), unless --strict is given.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Arguments
)

$tsv = $false
$strict = $false
$args2 = @()
$optionsEnded = $false
foreach ($arg in $Arguments) {
  if ($optionsEnded) { $args2 += $arg }
  elseif ($arg -eq '--') { $optionsEnded = $true }
  elseif ($arg -eq '--tsv') { $tsv = $true }
  elseif ($arg -eq '--strict') { $strict = $true }
  elseif ($arg -like '-?*') { Write-Host "Unknown option: $arg (help: pdf_fonts.ps1 -?)"; exit 1 }
  else { $args2 += $arg }
}

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

if ($args2.Count -eq 0) { Write-Host 'Usage: pdf_fonts.ps1 [--tsv] [--strict] <pdf-file or folder> [more ...]'; exit 1 }

if (-not (Get-Command pdffonts -ErrorAction SilentlyContinue)) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'pdffonts', '(reads the fonts of PDF files)', 'oschwartz10612.Poppler')
  Install-Program 'oschwartz10612.Poppler'
}
if (-not (Get-Command pdffonts -ErrorAction SilentlyContinue)) {
  Write-Host 'pdffonts is missing: winget install oschwartz10612.Poppler, then open a new window'; exit 1
}

# the files to look at: a folder stands for the PDFs in it; the rest is taken as it is, also a
# missing file, which is reported when its turn comes
$items = @()
foreach ($arg in $args2) {
  $path = $arg -replace '^~', $HOME
  # PowerShell does not expand a wildcard for a script, as bash does: do it here
  if ($path -match '[*?]' -and -not (Test-Path -LiteralPath $path)) {
    $dir = [IO.Path]::GetDirectoryName($path)
    $names = [string[]]@(Get-ChildItem -Path $path -File -ErrorAction SilentlyContinue | ForEach-Object Name)
    if ($names.Count -gt 0) {
      [Array]::Sort($names, [StringComparer]::Ordinal)
      foreach ($name in $names) { if ($dir) { $items += "$dir/$name" } else { $items += $name } }
      continue
    }
  }
  if (Test-Path -LiteralPath $path -PathType Container) {
    $names = [string[]]@(Get-ChildItem -LiteralPath $path -File | Where-Object { $_.Extension -ieq '.pdf' } | ForEach-Object Name)
    [Array]::Sort($names, [StringComparer]::Ordinal)
    $found = $names
    if ($found.Count -gt 0) {
      $dir = $path.TrimEnd('/', '\')
      foreach ($name in $found) { $items += "$dir/$name" }
    } else { $items += $path }
  } else {
    $items += $path
  }
}

# reads the fonts of a file: a list of objects (Name, Type, Emb, Sub, Search), or $null when it
# fails, with the reason in $script:readError
$typePattern = 'CID Type 0C \(OT\)|CID TrueType \(OT\)|Type 1C \(OT\)|TrueType \(OT\)|CID Type 0C|CID Type 0|CID TrueType|Type 1C|Type 1|Type 3|TrueType|unknown'
$linePattern = "^(.+?)\s+($typePattern)\s+(\S+)\s+(yes|no)\s+(yes|no)\s+(yes|no)\s+\d+\s+\d+\s*$"
function Read-Fonts([string]$file) {
  $script:readError = ''
  $errFile = Join-Path ([IO.Path]::GetTempPath()) "pdf_fonts_$PID.err"
  $path = (Resolve-Path -LiteralPath $file).ProviderPath
  $out = @(& pdffonts $path 2> $errFile)
  $code = $LASTEXITCODE
  $said = ''
  if (Test-Path -LiteralPath $errFile) { $said = (Get-Content -LiteralPath $errFile -Raw); Remove-Temporary $errFile }
  if ($code -ne 0) {
    if ($said -match '(?i)password') { $script:readError = "'$file' is protected by a password." }
    else { $script:readError = "'$file' cannot be read as a PDF." }
    return $null
  }
  # the table has two title lines; a line that does not fit the table is an error, as a
  # different layout of pdffonts would otherwise look like a file without fonts
  $unexpected = "'$file' gave unexpected output of pdffonts."
  if ("$($out | Select-Object -First 1)" -notmatch '^name\s') { $script:readError = $unexpected; return $null }
  $fonts = @()
  foreach ($line in ($out | Select-Object -Skip 2)) {
    if ("$line" -notmatch '\S') { continue }
    if ("$line" -notmatch $linePattern) { $script:readError = $unexpected; return $null }
    # the next match replaces $Matches: take what is needed first
    $name = $Matches[1]; $type = $Matches[2]; $encoding = $Matches[3]
    $emb = $Matches[4]; $sub = $Matches[5]; $uni = $Matches[6]
    # without a ToUnicode map, text is only right in a font of one of the plain encodings
    $search = 'no'
    if ($uni -eq 'yes') { $search = 'yes' }
    elseif ($type -notlike 'CID*' -and $type -ne 'Type 3' -and $encoding -cmatch '^(WinAnsi|MacRoman|Standard|MacExpert|PDFDoc)$') { $search = 'yes' }
    $fonts += [pscustomobject]@{
      Name = ($name -creplace '^[A-Z]{6}\+', ''); Type = $type
      Emb = $emb; Sub = $sub; Search = $search
    }
  }
  return , $fonts
}

# the arguments as one list, such as a, b, c
function Join-List([string[]]$list) { return ($list -join ', ') }

# a table cell: the text padded to the width, then in the color
# a list of at most 5 items, then +N more
function Join-Short([string[]]$list) {
  $text = ($list | Select-Object -First 5) -join ', '
  if ($list.Count -gt 5) { $text += ", +$($list.Count - 5) more" }
  return $text
}

# with 3 or more files: the fonts that only some of them use (information only). Files made from
# one template use the same fonts: a font in only a few of them can be a fallback font that typst
# took for letters the main font lacks. It shows the files that use the font when they are fewer
# than half, otherwise the files that lack it.
function Write-FontsSomeFiles {
  $total = $fontFiles.Count
  if ($total -lt 3) { return }
  $some = @($fontOrder | Where-Object { $fontIn[$_].Count -lt $total })
  if ($some.Count -eq 0) { return }
  Write-Host '  Fonts used by only some files:'
  foreach ($name in ($some | Select-Object -First 10)) {
    $k = $fontIn[$name].Count
    $uses = (2 * $k -lt $total)
    $list = @()
    for ($i = 0; $i -lt $total; $i++) {
      if ($fontIn[$name].Contains($i) -eq $uses) { $list += $fontFiles[$i] }
    }
    if ($uses) { Write-Host "    $name ($k of $total files): $(Join-Short $list)" }
    else { Write-Host "    $name ($k of $total files), not in: $(Join-Short $list)" }
  }
  if ($some.Count -gt 10) { Write-Host "    +$($some.Count - 10) more fonts" }
}

function Write-Cell([string]$text, [int]$width, [string]$color) {
  $padded = $text.PadRight($width)
  if ($color) { Write-Host $padded -ForegroundColor $color -NoNewline } else { Write-Host $padded -NoNewline }
}

# Windows PowerShell reads what a program prints with the code page of the console, so Greek
# is garbled unless it is UTF-8; the old setting comes back at the end
$oldEncoding = $null
try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { $oldEncoding = $null }
$failed = $false
$fontIn = New-Object 'System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[int]]'
$fontOrder = New-Object 'System.Collections.Generic.List[string]'
$fontFiles = New-Object 'System.Collections.Generic.List[string]'
$filesDone = 0
$fontsTotal = 0
$badEmbedded = @()
$badSearch = @()
$badRead = @()
try {
  if ($tsv) { Write-Output "file`tfont`ttype`tembedded`tsubset`tsearchable" }
  foreach ($file in $items) {
    # with several files each one starts with its banner, also one that is missing, so that
    # its message is not taken for one about the file before it
    if (-not $tsv -and $items.Count -gt 1) { Write-Host ''; Write-Banner $file }
    $message = ''
    $fonts = @()
    if (Test-Path -LiteralPath $file -PathType Container) { $message = "Error: no PDF files in '$file'." }
    elseif (-not (Test-Path -LiteralPath $file -PathType Leaf)) { $message = "Error: File '$file' not found." }
    else {
      $fonts = Read-Fonts $file
      if ($null -eq $fonts) { $message = "Error: $script:readError" }
    }
    if ($message) {
      # in the table of --tsv an error would be a wrong line
      if ($tsv) { [Console]::Error.WriteLine($message) } else { Write-Host $message -ForegroundColor Red }
      $failed = $true
      $badRead += $file
      continue
    }
    $fonts = @($fonts)
    $filesDone++
    $fontsTotal += $fonts.Count
    # which files use which font (once for each file); a file without fonts is not counted: a
    # scan has no text, so that no font is missing from it
    if ($fonts.Count -gt 0) {
      $fontFiles.Add($file)
      foreach ($name in @($fonts | ForEach-Object Name | Select-Object -Unique)) {
        if (-not $fontIn.ContainsKey($name)) { $fontIn[$name] = New-Object 'System.Collections.Generic.List[int]'; $fontOrder.Add($name) }
        $fontIn[$name].Add($fontFiles.Count - 1)
      }
    }

    $missing = @($fonts | Where-Object { $_.Emb -eq 'no' } | ForEach-Object Name)
    $unsearchable = @($fonts | Where-Object { $_.Search -eq 'no' } | ForEach-Object Name)
    if ($missing.Count -gt 0) { $failed = $true; $badEmbedded += "$file ($(Join-List $missing))" }
    if ($unsearchable.Count -gt 0) { if ($strict) { $failed = $true }; $badSearch += $file }

    if ($tsv) {
      foreach ($font in $fonts) {
        Write-Output (($file -replace "[`t`n]", ' ') + "`t$($font.Name)`t$($font.Type)`t$($font.Emb)`t$($font.Sub)`t$($font.Search)")
      }
      continue
    }

    if ($fonts.Count -eq 0) { Write-Host "No fonts in '$file'."; continue }
    if ($items.Count -eq 1) { Write-Host "$(Format-Count $fonts.Count 'font') in '${file}':" }
    $width = 4
    foreach ($font in $fonts) { if ($font.Name.Length -gt $width) { $width = $font.Name.Length } }
    Write-Host ('{0}   {1}   {2}   {3}   {4}' -f 'font'.PadRight($width), 'embedded'.PadRight(8), 'searchable', 'subset', 'type') -ForegroundColor DarkGray
    foreach ($font in $fonts) {
      Write-Cell $font.Name $width ''
      Write-Host '   ' -NoNewline
      $color = ''; if ($font.Emb -eq 'no') { $color = 'Red' }
      Write-Cell $font.Emb 8 $color
      Write-Host '   ' -NoNewline
      $color = ''; if ($font.Search -eq 'no') { $color = 'Yellow' }
      Write-Cell $font.Search 10 $color
      Write-Host '   ' -NoNewline
      Write-Cell $font.Sub 6 ''
      Write-Host "   $($font.Type)"
    }
    if ($missing.Count -gt 0) {
      Write-Host ''
      Write-Host "Not embedded: $(Join-List $missing)" -ForegroundColor Red
      Write-Host '  The PDF looks different, or wrong, on a computer without these fonts, and print shops refuse it.'
    }
    if ($unsearchable.Count -gt 0) {
      Write-Host ''
      Write-Host "Text cannot be searched or copied correctly: $(Join-List $unsearchable)" -ForegroundColor Yellow
      Write-Host '  These fonts have no ToUnicode map.'
    }
  }

  if (-not $tsv -and $items.Count -gt 1) {
    Write-Host ''; Write-Banner 'Summary'
    Write-Host "  $(Format-Count $filesDone 'file') read, $(Format-Count $fontsTotal 'font')"
    if ($badEmbedded.Count -eq 0 -and $badSearch.Count -eq 0 -and $badRead.Count -eq 0) {
      Write-Host '  All fonts are embedded, and all text can be searched.'
    }
    if ($badEmbedded.Count -gt 0) { Write-Host '  ' -NoNewline; Write-Host 'Not embedded:' -ForegroundColor Red -NoNewline; Write-Host "       $(Join-List $badEmbedded)" }
    if ($badSearch.Count -gt 0) { Write-Host '  ' -NoNewline; Write-Host 'Not searchable:' -ForegroundColor Yellow -NoNewline; Write-Host "     $(Join-List $badSearch)" }
    if ($badRead.Count -gt 0) { Write-Host '  ' -NoNewline; Write-Host 'Cannot be read:' -ForegroundColor Red -NoNewline; Write-Host "     $(Join-List $badRead)" }
    Write-FontsSomeFiles
  }
} finally {
  if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
}
if ($failed) { exit 1 }
