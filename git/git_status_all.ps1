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

Write-Banner 'Repositories'
# the repositories; unless -NoFetch, all fetched first, 8 at a time
$repos = @(Get-ChildItem -LiteralPath $Folder -Directory |
  Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.git') } | ForEach-Object { $_.FullName })
$unfetched = @(if (-not $NoFetch) { Invoke-FetchAll $repos })

# what git says of all of them, also 8 at a time, with as few commands as possible, as starting
# git is what takes the time: the branch with the uncommitted files, then the names of the
# branches and of the stash. Nothing is printed until the end, so show what is going on
Write-Progress -Activity 'Looking at the repositories'
$states = @(Invoke-GitAll $repos 'status --porcelain=v2 --branch')
$refs = @(Invoke-GitAll $repos 'for-each-ref --format=%(refname) refs/heads refs/stash')
# where there are uncommitted files, their names too, also of those inside new folders
$dirty = @($states | Where-Object { $_.Output -match '(?m)^[^#]' } | ForEach-Object { $_.Folder })
$files = @{}
foreach ($list in Invoke-GitAll $dirty 'status --porcelain -z --untracked-files=all') {
  $files[$list.Folder] = $list.Output -split "`0"
}

# the columns of each repository, printed once all are known, so that the dates and times line
# up after the notes, the longest of which sets their width
$rows = @()
for ($r = 0; $r -lt $repos.Count; $r++) {
  $path = $repos[$r]
  # what is wrong with a repository that git cannot read
  if ($states[$r].Said) { Write-Host $states[$r].Said.TrimEnd() }
  # the branch, also in a repository without commits yet; the commits to push and to pull, when
  # it has an upstream branch; and the number of uncommitted files
  $branch = 'HEAD'; $ahead = $null; $behind = $null; $changed = 0
  switch -Regex ($states[$r].Output -split "`n") {
    '^# branch\.head (?!\(detached\)$)(.+)' { $branch = $Matches[1] }
    '^# branch\.ab \+(\d+) -(\d+)' { $ahead = [int]$Matches[1]; $behind = [int]$Matches[2] }
    '^[^#]' { $changed++ }
  }

  # each note is its text and its color
  $notes = @()
  # the uncommitted files: their number, "uncommitted" first among the notes, and the date and
  # time of the file changed last: the files inside new folders too, not deleted files (they
  # have no date), and the new name of a renamed file. All empty when everything is committed
  $number = ''; $day = ''; $clock = ''
  if ($changed -gt 0) {
    $number = $changed
    $notes += , @('uncommitted', 'Red')
    $entries = $files[$path]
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
  if ($unfetched -contains $path) { $notes += , @('not fetched', 'Yellow') }
  # on a detached HEAD git can count the commits of the branch it was on, so that comes first
  if ($branch -ceq 'HEAD') {
    $notes += , @('detached HEAD', 'Yellow')
  } elseif ($null -ne $ahead) {
    if ($ahead -gt 0) { $notes += , @("$ahead to push", 'Red') }
    if ($behind -gt 0) { $notes += , @("$behind to pull", 'Yellow') }
  } else {
    $notes += , @('no upstream branch', 'Yellow')
  }
  # the other branches with commits that are on no branch of GitHub, and the stashes
  $others = 0; $stashes = 0
  foreach ($ref in $refs[$r].Output -split "`n") {
    if (-not $ref -or $ref -ceq "refs/heads/$branch") { continue }
    if ($ref -ceq 'refs/stash') { $stashes = @(git -C $path stash list).Count; continue }
    if ([int](git -C $path rev-list --count $ref --not --remotes) -gt 0) { $others++ }
  }
  if ($others -eq 1) { $notes += , @('1 other branch not on GitHub', 'Red') }
  if ($others -gt 1) { $notes += , @("$others other branches not on GitHub", 'Red') }
  if ($stashes -gt 0) { $notes += , @("$stashes stashed", 'Red') }

  if ($notes.Count -eq 0) { $notes += , @('clean', 'Green') } else { $attention++ }
  $rows += [pscustomobject]@{
    Name = Split-Path $path -Leaf; Branch = $branch; Number = $number; Notes = $notes; Day = $day; Clock = $clock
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
Write-Banner 'Summary'
if ($attention -eq 0) {
  Write-Host 'Everything is on GitHub' -ForegroundColor Green
} elseif ($attention -eq 1) {
  Write-Host '1 repository needs attention'
} else {
  Write-Host "$attention repositories need attention"
}
