# .SYNOPSIS
# Searches for words or phrases in many PDF files at once and shows where they are: for each
# file with matches, the page and the line, with the match marked in color on a terminal. It
# ignores case and accents, Greek ones included, so a Greek word in capitals, in small letters,
# with its accents and without them all match one another, the sigma and the final sigma are
# the same letter, and so are e with an accent, e and E, and a ligature is read as its letters
# (the fi ligature as fi, and likewise a raised 2 as 2); -Exact turns this off. A folder means
# all the PDFs in it and in the folders inside it, so that a file in a subfolder is never
# missed. The pattern is plain text, not a regular expression (except that | separates several
# patterns), and spaces of any kind and any number match each other. A line is searched on its
# own: a phrase that the page breaks over two lines is not found, nor is a word split with a
# hyphen. Uses pdftotext (Poppler) for the text of each page; winget installs it when it is
# missing.
#   pdf_grep.ps1 report report.pdf             the lines with the word, for each page
#   pdf_grep.ps1 "annual report" reports\      the PDFs of a folder, and of its subfolders
#   pdf_grep.ps1 'report|summary' a.pdf b.pdf  several patterns, with | between: any one of them
#   pdf_grep.ps1 -Count report reports\        only how many matches each file has
#   pdf_grep.ps1 -Missing report reports\      also lists the files without matches
#   pdf_grep.ps1 -Word art reports\            whole words only: art, not part or smart
#   pdf_grep.ps1 -Exact Report reports\        the same case and accents only
#   pdf_grep.ps1 'A\|B' table.pdf              \| is a | itself: finds A|B
# The pattern is plain text, so \| stands for a | itself. With -Pattern TEXT, every other
# argument is a file or a folder (a pattern that starts with a dash needs it); a file that
# starts with a dash is given as .\name. A link to a PDF is searched like the PDF, a link to a
# folder is not followed. The short options of pdf_grep.sh work here too: -e -x -w -c -L. The files are
# searched in the order given, those of a folder sorted by name. A file that is not a PDF is an
# error, as is one that is missing or has a password. The exit code is 0 when something was
# found, 1 when nothing was found and 2 when a file could not be read or another error
# happened, even if something was found in the other files.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Arguments,
  [Alias('e')][string]$Pattern,
  [Alias('x')][switch]$Exact,
  [Alias('w')][switch]$Word,
  [Alias('c')][switch]$Count,
  [Alias('L')][switch]$Missing
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 2 }

$args2 = @()
foreach ($arg in $Arguments) {
  if ($arg.Length -gt 1 -and $arg -like '-*') { Write-Host "Unknown option: $arg (help: pdf_grep.ps1 -?)"; exit 2 }
  # (quietly, as Windows PowerShell 5.1 reports the | of a pattern: no path can have one)
  if (-not (Test-Path -LiteralPath $arg -ErrorAction SilentlyContinue)) {
    $arg = $arg.Trim().Trim('"')
    if ($arg -eq '~' -or $arg.StartsWith('~/') -or $arg.StartsWith('~\')) { $arg = $HOME + $arg.Substring(1) }
  }
  $args2 += $arg
}
# without -Pattern the first argument is the pattern
$patternText = $Pattern
if (-not $patternText -and $Arguments.Count -gt 0) {
  $patternText = $Arguments[0]
  $args2 = @($args2 | Select-Object -Skip 1)
}
if (-not $patternText -or $args2.Count -eq 0) {
  Write-Host 'Usage: pdf_grep.ps1 [-Exact] [-Word] [-Count] [-Missing] [-Pattern PATTERN] [PATTERN] <pdf-file or folder> ...'
  exit 2
}
# the patterns: the parts of the text between |; a \| is a | itself, kept aside as char 1
# while the text is split
$kept = [string][char]1
$patterns = @($patternText.Replace('\|', $kept) -split '\|' | ForEach-Object { $_.Replace($kept, '|') })
foreach ($one in $patterns) {
  if (-not $one.Trim()) { Write-Host 'Error: a pattern is empty.'; exit 2 }
}

if (-not (Get-Command pdftotext -ErrorAction SilentlyContinue)) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'pdftotext', '(reads PDF files)', 'oschwartz10612.Poppler')
  Install-Program 'oschwartz10612.Poppler'
}
if (-not (Get-Command pdftotext -ErrorAction SilentlyContinue)) {
  Write-Host 'pdftotext is missing: winget install oschwartz10612.Poppler, then open a new window'; exit 2
}

$exactMode = $Exact.IsPresent
$wordMode = $Word.IsPresent
$countOnly = $Count.IsPresent
$listMissing = $Missing.IsPresent
$utf8 = New-Object Text.UTF8Encoding $false

# The folding of a character, the same matches as pdf_grep.sh finds: letters with accents lose
# them, capitals become small, the final sigma becomes sigma, a ligature becomes its letters
# (FormKD, as NFKD in pdf_grep.sh). A character is a UTF-16 unit, or a pair of them. What was
# folded before is kept, by each thread of Invoke-Parallel for itself, as they run at the same time
function Get-Fold([string]$unit) {
  if ($exactMode) { return $unit }
  if ($null -eq $script:foldCache) { $script:foldCache = New-Object 'Collections.Generic.Dictionary[string,string]' }
  $folded = $null
  if ($script:foldCache.TryGetValue($unit, [ref]$folded)) { return $folded }
  try {
    $builder = New-Object Text.StringBuilder
    foreach ($ch in $unit.Normalize([Text.NormalizationForm]::FormKD).ToCharArray()) {
      if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
        [void]$builder.Append($ch)
      }
    }
    $folded = $builder.ToString().ToLowerInvariant().Replace([char]0x03C2, [char]0x03C3)
    # an accent written on its own (the Greek tonos, acute, diaeresis) is left as a space: it
    # goes, as the other accents do
    if ($unit -ne ' ' -and $folded.Length -gt 0 -and $folded.Trim(' ').Length -eq 0) { $folded = '' }
  } catch {
    $folded = $unit
  }
  $script:foldCache[$unit] = $folded
  return $folded
}

# the line with its spaces of any kind squeezed, as one space
function Compress-Spaces([string]$line) {
  return [regex]::Replace($line, '[\t\r\p{Zs}]+', ' ').Trim(' ')
}

# whether a character (a place in a line) is a letter, a digit or a mark; the second unit of a
# pair is read with the first, as perl reads the whole character
function Test-Letter([string]$line, [int]$index) {
  if ($index -gt 0 -and [char]::IsLowSurrogate($line[$index]) -and [char]::IsHighSurrogate($line[$index - 1])) { $index-- }
  $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($line, $index).ToString()
  return $category -match '^(Uppercase|Lowercase|Titlecase|Modifier|Other)Letter$|Number$|Mark$'
}

# the folded line, the place in the original of each character of it, and which characters of
# the original disappeared (the accents)
function Get-FoldedLine([string]$line) {
  $builder = New-Object Text.StringBuilder
  $where = New-Object 'Collections.Generic.List[int]'
  $gone = New-Object 'bool[]' ($line.Length + 1)
  $i = 0
  while ($i -lt $line.Length) {
    $size = 1
    if ([char]::IsHighSurrogate($line[$i]) -and $i + 1 -lt $line.Length -and [char]::IsLowSurrogate($line[$i + 1])) { $size = 2 }
    $folded = Get-Fold $line.Substring($i, $size)
    if ($folded.Length -eq 0) { $gone[$i] = $true } else {
      [void]$builder.Append($folded)
      for ($k = 0; $k -lt $folded.Length; $k++) { [void]$where.Add($i) }
    }
    # the second unit of a pair belongs to the character before it
    if ($size -eq 2) { $gone[$i + 1] = $true }
    $i += $size
  }
  return , @($builder.ToString(), $where, $gone)
}

# a whole text folded at once, as Get-FoldedLine, letter by letter, is slow: each different
# character in it is replaced by what it folds to (which folds to itself). Also a regular
# expression for the characters in it whose folded form is shorter or longer, $null without any:
# in a line that has none of them, the places in the folded line are those in the line
function Get-FoldedText([string]$text) {
  $units = New-Object 'Collections.Generic.HashSet[string]'
  foreach ($pair in [regex]::Matches($text, '[\uD800-\uDBFF][\uDC00-\uDFFF]')) { $null = $units.Add($pair.Value) }
  foreach ($ch in [Collections.Generic.HashSet[char]]::new([char[]]$text)) { $null = $units.Add([string]$ch) }
  $moving = @()
  foreach ($unit in $units) {
    $folded = Get-Fold $unit
    # (not with -eq, for which a letter with an accent and the same in two characters are equal)
    if ([string]::Equals($folded, $unit)) { continue }
    $text = $text.Replace($unit, $folded)
    if ($folded.Length -ne $unit.Length) { $moving += [regex]::Escape($unit) }
  }
  $regex = if ($moving.Count -gt 0) { [regex]($moving -join '|') } else { $null }
  return , @($text, $regex)
}

# the number of matches in the text of one file, and the lines to show. Patterns are folded
# like the lines, and each is found on its own; those that overlap one that starts before
# are left out
$foldedPatterns = @()
foreach ($one in $patterns) {
  $folded = (Get-FoldedLine (Compress-Spaces $one))[0]
  if (-not $folded) { Write-Host 'Error: a pattern is empty.'; exit 2 }
  $foldedPatterns += $folded
}
function Search-Text([string]$text) {
  $text = Compress-Spaces $text
  $result = Get-FoldedText $text
  $foldedText = $result[0]; $moving = $result[1]
  $wanted = [regex](($foldedPatterns | ForEach-Object { [regex]::Escape($_) }) -join '|')
  $pages = $text.Split([char]12); $foldedPages = $foldedText.Split([char]12)
  $pageCount = $pages.Length
  if ($pageCount -gt 0 -and $pages[$pageCount - 1] -eq '') { $pageCount-- }
  $width = "$pageCount".Length
  $total = 0
  $shown = New-Object 'Collections.Generic.List[object]'
  for ($n = 1; $n -le $pageCount; $n++) {
    if (-not $wanted.IsMatch($foldedPages[$n - 1])) { continue }
    $lines = $pages[$n - 1].Split("`n"); $foldedLines = $foldedPages[$n - 1].Split("`n")
    for ($l = 0; $l -lt $lines.Length; $l++) {
      # most lines have no match, and end here
      if (-not $wanted.IsMatch($foldedLines[$l])) { continue }
      $line = $lines[$l].Trim(' '); $folded = $foldedLines[$l].Trim(' '); $where = $null
      if ($moving -and $moving.IsMatch($line)) {
        $result = Get-FoldedLine $line
        $folded = $result[0]; $where = $result[1]; $gone = $result[2]
      }
      $found = New-Object 'Collections.Generic.List[int[]]'
      foreach ($p in $foldedPatterns) {
        $at = 0
        while ($at -lt $folded.Length) {
          $i = $folded.IndexOf($p, $at, [StringComparison]::Ordinal)
          if ($i -lt 0) { break }
          $at = $i + 1
          $start = $i
          $end = $i + $p.Length
          if ($null -ne $where) {
            $start = $where[$i]
            $end = $where[$i + $p.Length - 1] + 1
            # the second unit of a pair of a character that was found is part of it
            while ($end -lt $line.Length -and $gone[$end]) { $end++ }
          }
          if ($wordMode) {
            if ($start -gt 0 -and (Test-Letter $line ($start - 1))) { continue }
            if ($end -lt $line.Length -and (Test-Letter $line $end)) { continue }
            # a match inside a character that folds to several letters (the f of the fi
            # ligature) is no word
            if ($i -gt 0 -and (Test-Letter $folded ($i - 1))) { continue }
            if ($i + $p.Length -lt $folded.Length -and (Test-Letter $folded ($i + $p.Length))) { continue }
          }
          [void]$found.Add([int[]]@($start, $end))
        }
      }
      if ($found.Count -eq 0) { continue }
      $last = 0
      $parts = New-Object 'Collections.Generic.List[string]'
      $kept = 0
      # from the left, the longest first
      $found.Sort([Comparison[int[]]]{ param($a, $b) if ($a[0] -ne $b[0]) { return $a[0] - $b[0] }; return $b[1] - $a[1] })
      foreach ($m in $found) {
        if ($m[0] -lt $last) { continue }
        [void]$parts.Add($line.Substring($last, $m[0] - $last))
        [void]$parts.Add($line.Substring($m[0], $m[1] - $m[0]))
        $last = $m[1]
        $kept++
      }
      if ($kept -eq 0) { continue }
      [void]$parts.Add($line.Substring($last))
      $total += $kept
      [void]$shown.Add(@{ label = ('Page {0}:' -f "$n".PadLeft($width)); parts = $parts })
    }
  }
  return @{ total = $total; lines = $shown }
}

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) "pdf_grep_$PID"
$null = New-Item -ItemType Directory -Force -Path $tmpRoot

$failedNames = @()
$without = @()
$searched = 0; $withMatches = 0; $totalMatches = 0
$printed = $false
$numberWidth = 5

# a file that could not be read: its message, or its line in the counts
function Write-Cannot([string]$file, [string]$message, [string]$reason) {
  $script:failedNames += "$file ($reason)"
  if ($countOnly) {
    Write-Host ('  ' + 'error'.PadLeft($numberWidth)) -ForegroundColor Red -NoNewline
    Write-Host "  $file"
  } else {
    if ($script:printed) { Write-Host '' }
    Write-Banner $file
    Write-Host $message -ForegroundColor Red
    $script:printed = $true
  }
}

# the files to search, in the order they are shown: those given, and for a folder the PDFs in it,
# sorted by name: the folder as it was given, then the path inside it. A folder that has none is
# in the list itself, with Empty
function Get-FilesToSearch {
  foreach ($arg in $args2) {
    if (-not (Test-Path -LiteralPath $arg -PathType Container)) { [pscustomobject]@{ File = $arg; Empty = $false }; continue }
    $dir = $arg
    if ($dir.Length -gt 1) { $dir = $dir.TrimEnd('/', '\') }
    $root = (Resolve-Path -LiteralPath $dir).ProviderPath.TrimEnd('/', '\')
    $names = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue |
      Where-Object { $_.Extension -ieq '.pdf' } |
      ForEach-Object { $dir + [IO.Path]::DirectorySeparatorChar + $_.FullName.Substring($root.Length).TrimStart('/', '\') })
    if ($names.Count -eq 0) { [pscustomobject]@{ File = $dir; Empty = $true }; continue }
    [Array]::Sort($names, [StringComparer]::Ordinal)
    foreach ($name in $names) { [pscustomobject]@{ File = $name; Empty = $false } }
  }
}

# searches one of those files, on a thread of its own for Invoke-Parallel. Returns the File with
# its Total of matches and its Lines, or with the Reason and the Message when it cannot be read
function Search-File($entry) {
  $file = $entry.File
  $answer = [pscustomobject]@{ File = $file; Total = 0; Lines = @(); Reason = ''; Message = '' }
  if ($entry.Empty) {
    $answer.Reason = 'no PDF files'; $answer.Message = "Error: '$file' has no PDF files."; return $answer
  }
  # a link whose target is missing is not found, as in pdf_grep.sh
  $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  $dangling = $false
  if ($item -and $item.LinkType) {
    $target = [string]($item.Target | Select-Object -First 1)
    if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path -Parent $item.FullName) $target }
    $dangling = -not (Test-Path -LiteralPath $target)
  }
  if ($dangling -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
    $answer.Reason = 'not found'; $answer.Message = "Error: File '$file' not found."; return $answer
  }
  # pdftotext writes a file, as what a program prints to PowerShell is not read as UTF-8 in
  # Windows PowerShell 5.1
  $textFile = Join-Path $tmpRoot ([IO.Path]::GetRandomFileName())
  $path = (Resolve-Path -LiteralPath $file).ProviderPath
  pdftotext -layout -enc UTF-8 $path $textFile 2> $null
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $textFile)) {
    $answer.Reason = 'not a PDF, or it has a password'; $answer.Message = "Error: '$file' cannot be read as a PDF."
    return $answer
  }
  $text = [IO.File]::ReadAllText($textFile, $utf8)
  [IO.File]::Delete($textFile)
  $result = Search-Text $text
  $answer.Total = $result.total; $answer.Lines = $result.lines
  return $answer
}

# shows what Search-File found in a file, and adds it to the totals
function Show-File($answer) {
  $file = $answer.File
  if ($answer.Reason) { Write-Cannot $file $answer.Message $answer.Reason; return }
  $script:searched++
  if ($answer.Total -eq 0) {
    $script:without += $file
    if ($countOnly) { Write-Host ('  ' + '0'.PadLeft($numberWidth) + "  $file") }
    return
  }
  $script:withMatches++
  $script:totalMatches += $answer.Total
  if ($countOnly) {
    Write-Host '  ' -NoNewline
    Write-Number $answer.Total $numberWidth 'Green'
    Write-Host "  $file"
    return
  }
  if ($script:printed) { Write-Host '' }
  Write-Banner $file
  foreach ($item in $answer.Lines) {
    Write-Host '  ' -NoNewline
    Write-Host $item.label -ForegroundColor DarkGray -NoNewline
    Write-Host '  ' -NoNewline
    for ($k = 0; $k -lt $item.parts.Count; $k++) {
      if ($k % 2 -eq 1) { Write-Host $item.parts[$k] -ForegroundColor Red -NoNewline } else { Write-Host $item.parts[$k] -NoNewline }
    }
    Write-Host ''
  }
  $script:printed = $true
}

$oldEncoding = $null
try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = $utf8 } catch { $oldEncoding = $null }
try {
  if ($countOnly) { Write-Banner 'Matches in each file'; $printed = $true }
  Invoke-Parallel 'Search-File' @(Get-FilesToSearch) 'tmpRoot', 'utf8', 'exactMode', 'wordMode', 'foldedPatterns' |
    ForEach-Object { Show-File $_ }

  if ($listMissing -and -not $countOnly) {
    if ($printed) { Write-Host '' }
    Write-Banner 'Files without matches'
    foreach ($name in $without) { Write-Host "  $name" }
    if ($without.Count -eq 0) { Write-Host '  none' }
    $printed = $true
  }

  function Format-Plural([int]$n, [string]$noun) {
    if ($n -eq 1) { return "1 $noun" }
    return "$n ${noun}es"
  }
  if ($printed) { Write-Host '' }
  Write-Banner 'Summary'
  Write-Host ('  {0,-17}{1}' -f 'Searched:', (Format-Count $searched 'file'))
  Write-Host ('  {0,-17}{1} ({2})' -f 'With matches:', (Format-Count $withMatches 'file'), (Format-Plural $totalMatches 'match'))
  Write-Host ('  {0,-17}{1}' -f 'Without matches:', (Format-Count $without.Count 'file'))
  if ($failedNames.Count -gt 0) {
    Write-Host ('  {0,-17}{1}' -f 'Could not read:', ($failedNames -join ', ')) -ForegroundColor Red
  }
} finally {
  if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
  Remove-Temporary $tmpRoot
}
if ($failedNames.Count -gt 0) { exit 2 }
if ($totalMatches -gt 0) { exit 0 }
exit 1
