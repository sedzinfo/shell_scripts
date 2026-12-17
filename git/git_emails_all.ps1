# .SYNOPSIS
# Finds the email addresses in the tracked files of every git repository in Documents\GitHub (or the
# folder given), so that none of your own addresses is in a public repository by mistake.
# Nothing is changed. It looks in every file that git tracks (git ls-files):
#   - text files, line by line
#   - PDF files: the text of each page, the targets of links (mailto:), the text of comments,
#     and the metadata (Author, Creator ...). Their text is compressed, so mutool (MuPDF)
#     reads them; it is installed with winget when missing
#   - Office and OpenDocument files (docx, xlsx, pptx, odt, ods, odp), part by part
# It skips other binary files and Git LFS pointer files, and says how many. An address is
# something like name@example.com: after the @ comes a domain with a dot and a top-level domain
# of letters, so ssh logins such as pi@192.168.2.17 or user@host are not addresses. Not
# addresses either: git@github.com (ssh), and what ends like a file, such as logo@2x.png.
# Each repository shows:
#   - Must not appear: your addresses that are in a tracked file (the problems), with the file
#     and line, the page of a PDF, or the part of an Office file
#   - Other addresses in files, with where they are (the addresses of others, noreply
#     addresses and the like): for information
#   - Commit addresses: the addresses of the authors and committers of git log --all, with
#     counts, and the effective user.email: for information. Changing them means rewriting the
#     history, which is your decision, so they are never problems
# Only repositories whose origin is on your own GitHub account are looked at; the others, such
# as those of an organization, are listed as skipped.
# Your addresses are never in this script: they are in a file outside the repositories,
# ~/.config/shell_scripts/emails.txt, one entry on a line, # starts a comment:
#   ok anna@example.com       the one address that may appear in a repository
#   anna@example.org          any other address of yours: it must not appear
#   skip some_repository      a repository that is not looked at
#   owner anna                the GitHub account (default sedzinfo)
# Without that file every address found is listed, and nothing is a problem.
#   git_emails_all.ps1 [folder] [repository ...]   every repository, or only the ones named
# The exit code is 1 if one of the addresses that must not appear is in a tracked file, or a
# file could not be read (or not searched, as mutool is missing).

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a
# repository, as a repository's name may also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_emails_all.ps1 -?)"; exit 1 }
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

# git is needed, so without it it stops
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Install-Program 'Git.Git' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host 'git is needed: winget install Git.Git'; exit 1
}

# your addresses, from the private file
$emails_file = [IO.Path]::Combine($HOME, '.config', 'shell_scripts', 'emails.txt')
$owner = 'sedzinfo'; $have_config = $false
$skip_repo = @{}; $bad = @{}; $good = @{}
if (Test-Path -LiteralPath $emails_file -PathType Leaf) {
  $have_config = $true; $number = 0
  foreach ($line in [IO.File]::ReadAllLines($emails_file)) {
    $number++
    $line = ($line -replace '#.*$', '').Trim()
    if (-not $line) { continue }
    $word, $rest = $line -split '\s+', 2
    if ($null -eq $rest) { $rest = '' }
    $rest = $rest.Trim()
    switch -Wildcard ($word.ToLowerInvariant()) {
      'ok' {
        if ($rest -notlike '*@*') { Write-Host "$emails_file, line ${number}: ok needs an address"; exit 1 }
        $good[$rest.ToLowerInvariant()] = $true
      }
      'skip' {
        if (-not $rest) { Write-Host "$emails_file, line ${number}: skip needs a repository"; exit 1 }
        $skip_repo[$rest] = $true
      }
      'owner' {
        if (-not $rest) { Write-Host "$emails_file, line ${number}: owner needs a name"; exit 1 }
        $owner = $rest
      }
      '*@*' {
        if ($rest) { Write-Host "$emails_file, line ${number}: one address on a line, not: $line"; exit 1 }
        $bad[$word.ToLowerInvariant()] = $true
      }
      default { Write-Host "$emails_file, line ${number}: not an address, ok, skip or owner: $word"; exit 1 }
    }
  }
}

# the repositories to look at: those named, whose origin is on the owner's GitHub account
$repos = @(); $skipped = @(); $checked = 0
foreach ($repository in Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name) {
  $dir = $repository.FullName
  $repo = $repository.Name
  if (-not (Test-Path -LiteralPath (Join-Path $dir '.git'))) { continue }
  if ($only.Count -gt 0 -and $only -notcontains $repo) { continue }
  $checked++
  if ($skip_repo.ContainsKey($repo)) { $skipped += [pscustomobject]@{ Name = $repo; Why = 'named in emails.txt' }; continue }
  $url = git -C $dir remote get-url origin 2> $null
  if ($LASTEXITCODE -ne 0) { $skipped += [pscustomobject]@{ Name = $repo; Why = 'no origin' }; continue }
  # the account after the host (a login, a port or a www. may come first), never a credential
  if ("$url" -notmatch '^([a-z][a-z0-9+.-]*://)?([^/@]*@)?(www\.)?github\.com(:[0-9]+)?[:/]+([^/@:]+)/') {
    $skipped += [pscustomobject]@{ Name = $repo; Why = 'origin is not on GitHub' }
  } elseif ($Matches[5] -ne $owner) {
    $skipped += [pscustomobject]@{ Name = $repo; Why = "origin is $($Matches[5])'s" }
  } else {
    $repos += $dir
  }
}
if ($checked -eq 0) {
  if ($only.Count -gt 0) { Write-Host "No git repositories named $($only -join ' ') in $Root" } else { Write-Host "No git repositories in $Root" }
  exit 1
}

# the output of git with -z: its entries, which end in a NUL character
function Split-Nul($output) {
  return @((@($output) -join "`n") -split "`0" | Where-Object { $_ })
}

# mutool reads the PDF files; without it they are skipped. It is installed when missing
$need_pdf = $false
foreach ($dir in $repos) {
  $pdfs = @(Split-Nul (git -C $dir ls-files -z -- '*.[pP][dD][fF]' 2> $null))
  if ($pdfs.Count -gt 0) { $need_pdf = $true; break }
}
if ($need_pdf -and -not (Get-Command mutool -ErrorAction SilentlyContinue)) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'mutool', '(reads PDF files)', 'ArtifexSoftware.mutool')
  Install-Program 'ArtifexSoftware.mutool'
}
$have_mutool = [bool](Get-Command mutool -ErrorAction SilentlyContinue)
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# the pattern of an address: for .NET, and for git grep, which has no (?: )
$email = '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
$emailEre = '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'

# The program that mutool runs, the same in git_emails_all.sh and git_emails_all.ps1, so that
# both find the same on Linux and Windows. It prints where, a tab and an address for each
# address in a PDF file: its pages, links, comments and metadata
$jsCode = @'
// The reader of the addresses, the same in git_emails_all.sh and git_emails_all.ps1.
// Argument: the file.
var pattern = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/g;

function scan(where, text) {
  var found = (text || "").match(pattern);
  if (found) found.forEach(function (address) { print(where + "\t" + address); });
}

var doc;
try {
  doc = Document.openDocument(scriptArgs[0]);
} catch (e) {
  print("Error: it cannot be read as a PDF.");
  quit(1);
}
if (!doc.isPDF()) { print("Error: it is not a PDF."); quit(1); }
if (doc.needsPassword()) { print("Error: it is protected by a password."); quit(1); }

// the metadata: every text of the Info dictionary
try {
  doc.getTrailer().get("Info").forEach(function (value, key) {
    if (value.isString()) scan("metadata " + key, value.asString());
  });
} catch (e) { /* no Info dictionary */ }

for (var p = 0; p < doc.countPages(); p++) {
  var page = doc.loadPage(p);
  var where = "page " + (p + 1);
  var text = "";
  page.toStructuredText().walk({
    endLine: function () { text += "\n"; },
    onChar: function (c) { text += c; }
  });
  scan(where, text);
  page.getLinks().forEach(function (link) { scan(where + ", link", link.getURI()); });
  page.getAnnotations().forEach(function (annot) {
    scan(where + ", comment", annot.getContents());
    scan(where + ", comment", annot.getAuthor());
  });
}
'@

# the files that have their own reader below, so that git grep leaves them out (otherwise an
# uncompressed PDF is found twice, and a pointer with such a name is counted twice)
$special = foreach ($e in 'pdf', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp') { ":(exclude,icase)*.$e" }

# whether a file is a Git LFS pointer, the few lines that stand for a file kept in LFS
function Test-Pointer([string]$path) {
  $stream = $null
  try {
    $stream = [IO.File]::OpenRead($path)
    $bytes = New-Object byte[] 23
    $count = $stream.Read($bytes, 0, 23)
    return [Text.Encoding]::ASCII.GetString($bytes, 0, $count) -ceq 'version https://git-lfs'
  } catch { return $false } finally { if ($stream) { $stream.Dispose() } }
}

# the text of an Office file's parts, one by one: name and text of each XML part. Nothing, and
# $null in $zipError, when it is not a zip archive of XML parts
function Read-Office([string]$path) {
  $script:zipError = $null
  $zip = $null
  try {
    $zip = [IO.Compression.ZipFile]::OpenRead($path)
    $parts = @($zip.Entries | Where-Object { $_.FullName -match '\.(xml|rels)$' })
    if ($parts.Count -eq 0) { $script:zipError = $true; return }
    foreach ($entry in $parts) {
      $reader = New-Object IO.StreamReader($entry.Open(), [Text.Encoding]::UTF8)
      try { [pscustomobject]@{ Name = $entry.FullName; Text = $reader.ReadToEnd() } } finally { $reader.Dispose() }
    }
  } catch { $script:zipError = $true } finally { if ($zip) { $zip.Dispose() } }
}

# what is not searched, such as 2 binary files, 1 Git LFS pointer file
function Format-NotSearched([int]$binary, [int]$pointers) {
  $parts = @()
  if ($binary -gt 0) { $parts += Format-Count $binary 'binary file' }
  if ($pointers -gt 0) { $parts += Format-Count $pointers 'Git LFS pointer file' }
  return $parts -join ', '
}

# the lines of an ordinal sort: C locale order, as sort does in the bash script
function Get-OrdinalSorted([string[]]$lines) {
  $copy = [string[]]@($lines)
  [Array]::Sort($copy, [StringComparer]::Ordinal)
  return $copy
}

# the tld of files, and the hosts of ssh logins, that are no addresses
$notAddress = @{}
foreach ($tld in 'png jpg jpeg gif svg webp ico bmp css js json map ts md txt html htm xml yml yaml rds rda csv pdf' -split ' ') { $notAddress[$tld] = $true }
$sshHosts = @{ 'github.com' = $true; 'gitlab.com' = $true; 'bitbucket.org' = $true }

$jsFile = Join-Path ([IO.Path]::GetTempPath()) "git_emails_all_$PID.js"
# Windows PowerShell reads what a program prints with the code page of the console, so Greek
# is garbled unless it is UTF-8 (what git and mutool print); the old setting comes back at the end
$oldEncoding = $null
try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { $oldEncoding = $null }
$oldLocale = $env:LC_ALL
$problem_repos = @(); $problem_count = 0; $read_failed = 0
$total_binary = 0; $total_pointers = 0; $tool_missing = 0

try {
  [IO.File]::WriteAllText($jsFile, $jsCode)
  # git grep and the matching are the same as in the bash script
  $env:LC_ALL = 'C'
  foreach ($dir in $repos) {
    $repo = Split-Path $dir -Leaf
    $records = New-Object Collections.Generic.List[object]
    $unreadable = @(); $binary = 0

    # the text files: git grep reads the files of the working tree that git tracks, and not the
    # binary ones. With -z a line is the file, the line number and the match, each ended by NUL
    foreach ($line in git -C $dir grep -I -n -o -z -E $emailEre -- . @special 2> $null) {
      $file, $at, $match = "$line" -split "`0", 3
      if ($null -eq $match) { continue }
      $records.Add([pscustomobject]@{ Where = "${file}:$at"; Address = $match })
    }
    $pointers = @(git -C $dir grep -I -l -e '^version https://git-lfs.github.com/spec/v1$' -- . @special 2> $null).Count
    $is_text = @{}
    foreach ($file in Split-Nul (git -C $dir grep -I -l -z -e '' 2> $null)) { $is_text[$file] = $true }

    # the PDF and Office files, and a count of the binary files that are skipped
    foreach ($file in Split-Nul (git -C $dir ls-files -z 2> $null)) {
      $path = Join-Path $dir $file
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
      if ((Get-Item -LiteralPath $path -Force).LinkType) { continue }
      $ext = ''
      if ($file -like '*.*') { $ext = $file.Substring($file.LastIndexOf('.') + 1).ToLowerInvariant() }
      if ($ext -in 'pdf', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp') {
        if (Test-Pointer $path) { $pointers++; continue }
        if ($ext -eq 'pdf') {
          if (-not $have_mutool) { $tool_missing++; continue }
          $output = @(& mutool run $jsFile $path 2> $null)
          if ($LASTEXITCODE -ne 0) {
            $unreadable += "${file}: $((($output -join ' ') -replace '^Error: ', ''))"
            continue
          }
          foreach ($line in $output) {
            if (-not "$line") { continue }
            $where, $address = "$line" -split "`t", 2
            $records.Add([pscustomobject]@{ Where = "$file, $where"; Address = $address })
          }
          # the metadata that XMP keeps (no such object in many files: no error then)
          foreach ($line in @(& mutool show -b $path trailer/Root/Metadata 2> $null)) {
            foreach ($m in [regex]::Matches("$line", $email)) {
              $records.Add([pscustomobject]@{ Where = "$file, XMP metadata"; Address = $m.Value })
            }
          }
        } else {
          $parts = @(Read-Office $path)
          if ($script:zipError) { $unreadable += "${file}: it is not a zip archive of XML parts"; continue }
          foreach ($part in $parts) {
            foreach ($m in [regex]::Matches($part.Text, $email)) {
              $records.Add([pscustomobject]@{ Where = "$file, $($part.Name)"; Address = $m.Value })
            }
          }
        }
      } elseif (-not $is_text.ContainsKey($file) -and (Get-Item -LiteralPath $path -Force).Length -gt 0) {
        $binary++
      }
    }

    # one line for each address and place, the addresses that are no addresses left out, the
    # allowed one too: kind (bad or other), address, where
    $found = New-Object Collections.Generic.List[object]
    $seen = @{}
    foreach ($record in $records) {
      $address = $record.Address.ToLowerInvariant() -replace '^[._%+-]+', ''
      $local, $domain = $address -split '@', 2
      $tld = $domain.Substring($domain.LastIndexOf('.') + 1)
      if ($notAddress.ContainsKey($tld)) { continue }
      if ($local -ceq 'git' -and $sshHosts.ContainsKey($domain)) { continue }
      if ($good.ContainsKey($address)) { continue }
      $kind = if ($bad.ContainsKey($address)) { 'bad' } else { 'other' }
      $key = "$kind`t$address`t$($record.Where)"
      if (-not $seen.ContainsKey($key)) { $seen[$key] = $true; $found.Add([pscustomobject]@{ Kind = $kind; Address = $address; Where = $record.Where }) }
    }
    $problems = @($found | Where-Object { $_.Kind -eq 'bad' })
    # the other addresses, once each, with the number of places and the first three
    $count = @{}; $where = @{}
    foreach ($item in $found | Where-Object { $_.Kind -eq 'other' }) {
      $a = $item.Address
      if (-not $count.ContainsKey($a)) { $count[$a] = 0; $where[$a] = '' }
      $count[$a]++
      if ($count[$a] -le 3) { $where[$a] += $(if ($count[$a] -gt 1) { '; ' } else { '' }) + $item.Where }
    }
    $others = @(Get-OrdinalSorted @($count.Keys | ForEach-Object { '{0:D9}' -f (999999999 - $count[$_]) + "`t$_" }) | ForEach-Object {
      $a = ($_ -split "`t", 2)[1]
      $more = if ($count[$a] -gt 3) { " and $($count[$a] - 3) more" } else { '' }
      [pscustomobject]@{ Count = $count[$a]; Address = $a; Where = $where[$a] + $more }
    })

    Write-Host ''
    Write-Banner $repo
    if ($problems.Count -gt 0) {
      $problem_repos += $repo; $problem_count += $problems.Count
      $width = [math]::Max(5, ($problems | ForEach-Object { $_.Where.Length } | Measure-Object -Maximum).Maximum)
      Write-Host '  Must not appear:'
      Write-Host "    $('Where'.PadRight($width))  Address" -ForegroundColor DarkGray
      foreach ($item in $problems) {
        Write-Host "    $($item.Where.PadRight($width))  " -NoNewline
        Write-Host $item.Address -ForegroundColor Red
      }
    }
    if ($others.Count -gt 0) {
      if ($have_config) { Write-Host '  Other addresses in files:' } else { Write-Host '  Addresses in files:' }
      $width = [math]::Max(7, ($others | ForEach-Object { $_.Address.Length } | Measure-Object -Maximum).Maximum)
      Write-Host "    Places  $('Address'.PadRight($width))  Where" -ForegroundColor DarkGray
      foreach ($item in $others) {
        Write-Host ('    {0,6}  {1}  {2}' -f $item.Count, $item.Address.PadRight($width), $item.Where)
      }
    }
    if ($problems.Count -eq 0 -and $others.Count -eq 0) { Write-Host '  No addresses in files' }

    # the addresses of the commits: authors and committers of every branch and tag
    $authored = @{}; $committed = @{}
    foreach ($line in git -C $dir log --all '--format=%ae%x09%ce' 2> $null) {
      $a, $c = "$line".ToLowerInvariant() -split "`t", 2
      if (-not $a) { $a = '(empty)' }
      if (-not $c) { $c = '(empty)' }
      $authored[$a] = 1 + [int]$authored[$a]; $committed[$c] = 1 + [int]$committed[$c]
    }
    $everyone = @($authored.Keys) + @($committed.Keys) | Select-Object -Unique
    $email_now = git -C $dir config user.email 2> $null
    if ($everyone.Count -gt 0) {
      $keys = Get-OrdinalSorted @($everyone | ForEach-Object { '{0:D9}' -f (999999999 - [int]$authored[$_] - [int]$committed[$_]) + "`t$_" })
      $width = [math]::Max(7, ($everyone | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum)
      Write-Host '  Commit addresses (git log --all):'
      Write-Host '    Authored  Committed  Address' -ForegroundColor DarkGray
      foreach ($entry in $keys) {
        $address = ($entry -split "`t", 2)[1]
        $note = ''
        if ($bad.ContainsKey($address)) { $note = '(on your list: must not appear)' }
        elseif ($good.ContainsKey($address)) { $note = '(your allowed address)' }
        Write-Host ('    {0,8}  {1,9}  ' -f [int]$authored[$address], [int]$committed[$address]) -NoNewline
        if ($note) {
          Write-Host $address.PadRight($width) -NoNewline
          Write-Host "  $note" -ForegroundColor DarkGray
        } else {
          Write-Host $address
        }
      }
    } else {
      Write-Host '  No commits'
    }
    $shown = if ($email_now) { $email_now } else { 'not set' }
    Write-Host "  user.email for new commits: $shown"

    if ($binary -gt 0 -or $pointers -gt 0) { Write-Host "  Not searched: $(Format-NotSearched $binary $pointers)" }
    foreach ($item in $unreadable) {
      Write-Host "  Could not be read: $item" -ForegroundColor Yellow
      $read_failed++
    }
    $total_binary += $binary; $total_pointers += $pointers
  }
} finally {
  $env:LC_ALL = $oldLocale
  if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
  Remove-Temporary $jsFile
}

Write-Host ''
Write-Banner 'Summary'
Write-Host "Looked at $(Format-Count $repos.Count 'repository') of $Root"
if ($skipped.Count -gt 0) {
  Write-Host "Skipped $(Format-Count $skipped.Count 'repository'), as only the GitHub account $owner is looked at:"
  foreach ($entry in $skipped) {
    Write-Host "  $($entry.Name)  " -NoNewline
    Write-Host "($($entry.Why))" -ForegroundColor DarkGray
  }
}
if ($total_binary -gt 0 -or $total_pointers -gt 0) { Write-Host "Not searched: $(Format-NotSearched $total_binary $total_pointers)" }
if (-not $have_mutool -and $need_pdf) { Write-Host 'mutool is missing: PDF files were not searched' -ForegroundColor Yellow }
if ($tool_missing -gt 0) { Write-Host "Incomplete: $(Format-Count $tool_missing 'PDF or Office file') not searched" -ForegroundColor Yellow }
if (-not $have_config) {
  $shown = $emails_file
  if ($shown.StartsWith($HOME)) { $shown = '~' + $shown.Substring($HOME.Length) }
  Write-Host 'No list of your addresses, so every address found is shown, and none is a problem.'
  Write-Host "To have your own reported, make $shown, outside any repository:"
  Write-Host '  ok anna@example.com       the one address that may appear in a repository'
  Write-Host '  anna@example.org          another address of yours: it must not appear'
} elseif ($problem_count -gt 0) {
  Write-Host "Addresses that must not appear: $(Format-Count $problem_count 'place') in $($problem_repos -join ', ')" -ForegroundColor Red
} elseif ($repos.Count -eq 0) {
  Write-Host 'No repository was looked at, so nothing was checked'
} elseif ($bad.Count -eq 0) {
  Write-Host 'emails.txt lists no address that must not appear, so nothing was checked'
} elseif ($tool_missing -gt 0) {
  Write-Host 'Not complete: no address that must not appear was found, but some files were not searched' -ForegroundColor Yellow
} else {
  Write-Host 'None of your addresses that must not appear is in a tracked file' -ForegroundColor Green
}
if ($read_failed -gt 0) { Write-Host "$(Format-Count $read_failed 'file') could not be read" -ForegroundColor Yellow }
if ($problem_count -gt 0 -or $read_failed -gt 0 -or $tool_missing -gt 0) { exit 1 }
exit 0
