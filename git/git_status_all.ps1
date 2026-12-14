# .SYNOPSIS
# One line per git repository in Documents\GitHub (or the folder given): its branch, how
# many files are uncommitted, what is not yet on GitHub, and the date and time of the newest
# uncommitted change. Nothing is changed; the remote branches are fetched first so the counts
# are up to date (add -NoFetch to skip that, e.g. without internet).
#   git_status_all.ps1 [folder] [-NoFetch]

param(
  [string]$Folder,
  [switch]$NoFetch
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option or argument it does not take stops it here, before anything is done: PowerShell
# itself puts an unknown -h in $args and goes on, and takes --help as the folder
foreach ($arg in @($Folder) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_status_all.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "Unknown argument: $($args[0]) (help: git_status_all.ps1 -?)"; exit 1 }

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
if (-not $Folder) {
  $Folder = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { $Folder = Join-Path $HOME 'GitHub' }
}
# ask for the folder until one that exists is given (~ works, and the quotes of "Copy as path")
while (-not (Test-Path -LiteralPath $Folder -PathType Container)) {
  Write-Host "Folder not found: $Folder"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Folder = Read-Host 'Folder with the repositories (empty to quit)' } catch { exit 1 }
  if (-not $Folder) { exit 1 }
  $Folder = $Folder.Trim().Trim('"') -replace '^~', $HOME
}

# git is needed, so without it it stops
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Install-Program 'Git.Git' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host 'git is needed: winget install Git.Git'; exit 1
}

$attention = 0
# the columns of each repository, printed once all are known, so that the dates and times line
# up after the notes, the longest of which sets their width
$rows = @()

foreach ($dir in Get-ChildItem -LiteralPath $Folder -Directory) {
  $path = $dir.FullName
  if (-not (Test-Path -LiteralPath (Join-Path $path '.git'))) { continue }
  # nothing is printed until the end, so show which repository is being looked at
  Write-Progress -Activity 'Looking at the repositories' -Status $dir.Name
  # the branch, also in a repository without commits yet
  $branch = git -C $path symbolic-ref -q --short HEAD 2> $null
  if (-not $branch) { $branch = 'HEAD' }

  # each note is its text and its color
  $notes = @()
  # the uncommitted files: their number, "uncommitted" first among the notes, and the date and
  # time of the file changed last: the files inside new folders too, not deleted files (they
  # have no date), and the new name of a renamed file. All empty when everything is committed.
  # Read as UTF-8, so that names with Greek or other letters are found
  $number = ''; $day = ''; $clock = ''
  $changed = @(git -C $path status --porcelain).Count
  if ($changed -gt 0) {
    $number = $changed
    $notes += , @('uncommitted', 'Red')
    $encoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $raw = (git -C $path status --porcelain -z --untracked-files=all) -join ''
    [Console]::OutputEncoding = $encoding
    $entries = $raw -split "`0"
    $latest = $null
    for ($i = 0; $i -lt $entries.Count; $i++) {
      $entry = $entries[$i]
      if ($entry.Length -lt 4) { continue }
      $state = $entry.Substring(0, 2)
      $file = Join-Path $path $entry.Substring(3)
      if ($state -match '^[RC]') { $i++ } # the next entry is the old name of a rename
      $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
      if ($item -and (-not $latest -or $item.LastWriteTime -gt $latest)) { $latest = $item.LastWriteTime }
    }
    if ($latest) { $day = $latest.ToString('dd/MM/yyyy'); $clock = $latest.ToString('HH:mm') }
  }
  if (-not $NoFetch) {
    git -C $path fetch -q 2> $null
    if ($LASTEXITCODE -ne 0) { $notes += , @('not fetched', 'Yellow') }
  }
  git -C $path rev-parse --verify -q '@{u}' *> $null
  if ($LASTEXITCODE -eq 0) {
    $ahead = [int](git -C $path rev-list --count '@{u}..HEAD')
    $behind = [int](git -C $path rev-list --count 'HEAD..@{u}')
    if ($ahead -gt 0) { $notes += , @("$ahead to push", 'Red') }
    if ($behind -gt 0) { $notes += , @("$behind to pull", 'Yellow') }
  } elseif ($branch -eq 'HEAD') {
    $notes += , @('detached HEAD', 'Yellow')
  } else {
    $notes += , @('no upstream branch', 'Yellow')
  }
  # the other branches with commits that are on no branch of GitHub, and the stashes
  $others = 0
  foreach ($ref in @(git -C $path for-each-ref --format='%(refname)' refs/heads)) {
    if ($ref -ceq "refs/heads/$branch") { continue }
    if ([int](git -C $path rev-list --count $ref --not --remotes) -gt 0) { $others++ }
  }
  if ($others -eq 1) { $notes += , @('1 other branch not on GitHub', 'Red') }
  if ($others -gt 1) { $notes += , @("$others other branches not on GitHub", 'Red') }
  $stashes = @(git -C $path stash list).Count
  if ($stashes -gt 0) { $notes += , @("$stashes stashed", 'Red') }

  if ($notes.Count -eq 0) { $notes += , @('clean', 'Green') } else { $attention++ }
  $rows += [pscustomobject]@{
    Name = $dir.Name; Branch = $branch; Number = $number; Notes = $notes; Day = $day; Clock = $clock
    # the notes without their colors, for their width
    Plain = @($notes | ForEach-Object { $_[0] }) -join ', '
  }
}
Write-Progress -Activity 'Looking at the repositories' -Completed

# the notes are as wide as the longest of those followed by a date (the others end the line)
$width = 0
foreach ($row in $rows) {
  if ($row.Day -and $row.Plain.Length -gt $width) { $width = $row.Plain.Length }
}
# the titles of the columns, in gray; "last change" only when there are dates under it
if ($rows.Count -gt 0) {
  $titles = '{0,-32} {1,-12} {2,5} ' -f 'repository', 'branch', 'files'
  if ($width -gt 0) { $titles += 'status'.PadRight($width) + '  last change' } else { $titles += 'status' }
  Write-Host $titles -ForegroundColor DarkGray
}
foreach ($row in $rows) {
  Write-Host ('{0,-32} {1,-12} ' -f $row.Name, $row.Branch) -NoNewline
  # the number right-aligned, in red
  Write-Host ('{0,5}' -f $row.Number) -ForegroundColor Red -NoNewline
  Write-Host ' ' -NoNewline
  for ($i = 0; $i -lt $row.Notes.Count; $i++) {
    if ($i -gt 0) { Write-Host ', ' -NoNewline }
    Write-Host $row.Notes[$i][0] -ForegroundColor $row.Notes[$i][1] -NoNewline
  }
  if ($row.Day) { Write-Host ((' ' * ($width - $row.Plain.Length)) + "  $($row.Day)  $($row.Clock)") -NoNewline }
  Write-Host ''
}

Write-Host ''
if ($attention -eq 0) {
  Write-Host 'Everything is on GitHub' -ForegroundColor Green
} elseif ($attention -eq 1) {
  Write-Host '1 repository needs attention'
} else {
  Write-Host "$attention repositories need attention"
}
