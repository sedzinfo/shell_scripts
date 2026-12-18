# .SYNOPSIS
# Pushes the commits of every git repository in Documents\GitHub (or the folder given) that are
# not on GitHub yet, as git push in each one would, without checking anything first
# (git_push_prepared_all.ps1 prepares the R packages and runs R CMD check before it pushes).
# Nothing is committed: uncommitted changes stay here. It lists the repositories with commits
# to push, with their commits, and asks first.
#   git_push_all.ps1 [folder] [repository ...]   every repository, or only the ones named
#   git_push_all.ps1 -DryRun                     only shows what it would push
#   git_push_all.ps1 -Yes                        pushes without asking first
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a repository.
# A repository behind GitHub (pull first, with git_pull_all.ps1), on a detached HEAD or without
# an upstream branch is skipped. Only the commit that was listed is pushed, to the branch's
# upstream. The exit code is 1 if any repository with commits to push was not pushed.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$DryRun,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path: a plain word is a repository, as a repository's name may
# also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_push_all.ps1 -?)"; exit 1 }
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

# the repositories, and a misspelled name, which would otherwise push nothing, quietly
$folders = @(Get-ChildItem -LiteralPath $Root -Directory -Force | Sort-Object Name |
    Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName '.git')) -and ($only.Count -eq 0 -or $only -ccontains $_.Name) })
$missing = @($only | Where-Object { @($folders | ForEach-Object { $_.Name }) -cnotcontains $_ })
if ($missing.Count -gt 0) { Write-Host "No repository named $($missing -join ' ') in $Root" -ForegroundColor Red; exit 1 }
if ($folders.Count -eq 0) { Write-Host "No git repositories in $Root"; exit 1 }

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
function Get-Branch([string]$dir) {
  $ref = git -C $dir symbolic-ref -q HEAD 2> $null
  if ($ref) { return $ref -creplace '^refs/heads/', '' }
}

# the repositories that have a branch on GitHub to push to, fetched first, 8 at a time, so that
# a repository behind GitHub is seen
$toFetch = @()
foreach ($folder in $folders) {
  $branch = Get-Branch $folder.FullName
  if ($branch -and (git -C $folder.FullName config "branch.$branch.merge")) { $toFetch += $folder.FullName }
}
$unfetched = @(Invoke-FetchAll $toFetch)

# a row of the summary: repository, branch, number of commits, and what happened, whose first
# words may have a color of their own
function Format-Row([string]$repo, [string]$branch, [string]$commits, [string]$rest, [string]$lead = '', [string]$color = '') {
  return [pscustomobject]@{ Cells = '{0,-32} {1,-12} {2,7} ' -f $repo, $branch, $commits; Lead = $lead; Color = $color; Rest = $rest }
}

# for the table at the end: $pushed counts, in a dry run, the ones that it would push, and
# $nothing the ones with nothing to push or nowhere to push to
$notPushed = @(); $summary = @(); $pushed = 0; $nothing = 0; $toPush = @()
foreach ($folder in $folders) {
  $dir = $folder.FullName; $repo = $folder.Name
  # the branch (also in a repository without commits yet) and where it is pushed to
  $branch = Get-Branch $dir
  $remote = ''; $merge = ''
  if ($branch) {
    $remote = git -C $dir config "branch.$branch.remote"; $merge = git -C $dir config "branch.$branch.merge"
  }
  if (-not $remote -or $remote -eq '.' -or -not $merge) {
    # without an upstream branch there is nowhere to push to
    if ($branch) { $reason = "no upstream branch (git push -u origin $branch the first time)" } else { $reason = 'detached HEAD' }
    $summary += Format-Row $repo $branch '' "skipped: $reason"; $nothing++
    continue
  }
  if ($unfetched -ccontains $dir) {
    $notPushed += $repo; $summary += Format-Row $repo $branch '' 'skipped: fetch failed (no connection?)'
    continue
  }
  # after the fetch, as the branch may have been deleted on GitHub (with fetch.prune)
  $upstream = git -C $dir rev-parse -q --verify --symbolic-full-name '@{u}' 2> $null
  $sha = git -C $dir rev-parse -q --verify HEAD 2> $null
  if (-not $upstream -or -not $sha) {
    if (-not $sha) { $reason = 'no commits yet' } else { $reason = 'its branch is not on GitHub (deleted there?)' }
    $summary += Format-Row $repo $branch '' "skipped: $reason"; $nothing++
    continue
  }
  $ahead = [int](git -C $dir rev-list --count "$upstream..$sha")
  $behind = [int](git -C $dir rev-list --count "$sha..$upstream")
  if ($ahead -eq 0) { $nothing++; continue }
  if ($behind -gt 0) {
    $notPushed += $repo
    $summary += Format-Row $repo $branch $ahead "not pushed: $(Format-Count $behind 'commit') on GitHub to pull first (git_pull_all.ps1)"
    continue
  }
  # with its uncommitted files, which stay here
  $toPush += [pscustomobject]@{ Dir = $dir; Repo = $repo; Branch = $branch; Sha = $sha; Upstream = $upstream
    Remote = $remote; Merge = $merge; Ahead = $ahead; Uncommitted = @(git -C $dir status --porcelain).Count }
}

# what is pushed, and the question before anything is
if ($toPush.Count -gt 0) {
  Write-Banner 'Repositories'
  Write-Host "Commits to push in ${Root}:"
  # the titles of the columns, in gray; "uncommitted" (the files that stay here) only when
  # there are some
  $titles = '{0,-32} {1,-12} {2,7}' -f 'repository', 'branch', 'commits'
  if (@($toPush | Where-Object { $_.Uncommitted -gt 0 }).Count -gt 0) { $titles += ' {0,11}' -f 'uncommitted' }
  Write-Host "  $titles" -ForegroundColor DarkGray
  foreach ($item in $toPush) {
    Write-Host ('  {0,-32} {1,-12} {2,7}' -f $item.Repo, $item.Branch, $item.Ahead) -NoNewline
    if ($item.Uncommitted -gt 0) { Write-Host (' {0,11}' -f $item.Uncommitted) -ForegroundColor DarkGray } else { Write-Host '' }
    git -C $item.Dir log --format='    %h %s' "$($item.Upstream)..$($item.Sha)" | Select-Object -First 5 | ForEach-Object { Write-Host $_ }
    if ($item.Ahead -gt 5) { Write-Host '    ...' }
  }
  if (-not $DryRun -and -not $Yes) {
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to push'; exit 1
    }
    if (-not (Test-Yes 'Push them?')) { Write-Host 'Nothing was pushed'; exit 0 }
  }
}

foreach ($item in $toPush) {
  $target = "$($item.Remote)/$($item.Merge -replace '^refs/heads/', '')"
  if ($DryRun) {
    $summary += Format-Row $item.Repo $item.Branch $item.Ahead "would push to $target"
    $pushed++; continue
  }
  # the commit that was listed, to the branch on GitHub; git prints why when it fails. On
  # Windows through cmd, so that what git writes to stderr is text, not errors of PowerShell
  # 5.1; elsewhere (PowerShell 7, with no cmd) its errors are turned into text, as in
  # git_push_prepared_all.ps1
  if ($env:OS -eq 'Windows_NT') {
    $output = @(cmd /c "git -C `"$($item.Dir)`" push -q $($item.Remote) $($item.Sha):$($item.Merge) 2>&1")
  } else {
    $output = @(git -C $item.Dir push -q $item.Remote "$($item.Sha):$($item.Merge)" 2>&1 |
        ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } })
  }
  if ($LASTEXITCODE -eq 0) {
    $summary += Format-Row $item.Repo $item.Branch $item.Ahead " to $target" 'pushed' 'Green'
    $pushed++
  } else {
    $notPushed += $item.Repo
    # why, without the lines of git that say only that it failed (To ..., hints)
    $why = @($output | ForEach-Object { "$_".Trim() } |
        Where-Object { $_ -and $_ -notmatch '^To |^hint:|failed to push some refs' }) -join '; '
    if (-not $why) { $why = $output | Select-Object -Last 1 }
    $summary += Format-Row $item.Repo $item.Branch $item.Ahead " $why" 'push failed:' 'Red'
  }
}

Write-Host ''
Write-Banner 'Summary'
if ($summary.Count -gt 0) {
  Write-Host ('  {0,-32} {1,-12} {2,7} {3}' -f 'repository', 'branch', 'commits', 'result') -ForegroundColor DarkGray
  foreach ($row in $summary) {
    Write-Host "  $($row.Cells)" -NoNewline
    if ($row.Lead) { Write-Host $row.Lead -ForegroundColor $row.Color -NoNewline }
    Write-Host $row.Rest
  }
  if ($DryRun) { Write-Host 'Dry run: nothing was pushed' }
  if ($notPushed.Count -gt 0) { Write-Host "Not pushed: $($notPushed -join ' ')" -ForegroundColor Red }
  Write-Host ''
}
$would = if ($DryRun) { 'would push' } else { '' }
Write-Totals 'repositories' $pushed $notPushed.Count $nothing $would
if ($notPushed.Count -gt 0) { exit 1 }
exit 0
