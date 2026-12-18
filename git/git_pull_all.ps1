# .SYNOPSIS
# Pulls every git repository in Documents\GitHub (or the folder given).
# --ff-only: a repository is only moved forward; if it has diverged from GitHub,
# it shows what a reset to GitHub's version would delete and asks; otherwise it
# is skipped (and listed at the end), never merged or rebased.
#   git_pull_all.ps1 [folder]

param(
  [string]$Folder
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option or argument it does not take stops it here, before anything is done: PowerShell
# itself puts an unknown -h in $args and goes on, and takes --help as the folder
foreach ($arg in @($Folder) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_pull_all.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "Unknown argument: $($args[0]) (help: git_pull_all.ps1 -?)"; exit 1 }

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
$pulled = @(); $current = 0; $failed = @()

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
function Get-Branch([string]$dir) {
  $ref = git -C $dir symbolic-ref -q HEAD 2> $null
  if ($ref) { return $ref -creplace '^refs/heads/', '' }
}

# fetch first, all at once (8 at a time), the repositories the loop below would fetch: so that
# a reset is offered only when GitHub could be reached
$toFetch = @()
foreach ($dir in Get-ChildItem -LiteralPath $Folder -Directory) {
  if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName '.git'))) { continue }
  $branch = Get-Branch $dir.FullName
  if ($branch -and (git -C $dir.FullName config "branch.$branch.merge")) { $toFetch += $dir.FullName }
}
$unfetched = @(Invoke-FetchAll $toFetch)

foreach ($dir in Get-ChildItem -LiteralPath $Folder -Directory) {
  $path = $dir.FullName
  if (-not (Test-Path -LiteralPath (Join-Path $path '.git'))) { continue }
  $name = $dir.Name
  # the branch, also in a repository without commits yet
  $branch = Get-Branch $path
  if (-not $branch) { $branch = 'HEAD' }
  Write-Host ''
  Write-Banner "$name  ($branch)"

  if ($branch -eq 'HEAD') {
    Write-Host '    detached HEAD, skipped'
    $failed += "${name}: detached HEAD"
    continue
  }
  if (-not (git -C $path config "branch.$branch.merge")) {
    Write-Host '    no upstream branch, skipped'
    $failed += "${name}: no upstream branch"
    continue
  }
  # fetched above: what git said, and whether it could
  if ($script:fetchSaid[$path]) { Write-Host $script:fetchSaid[$path] }
  if ($unfetched -ccontains $path) {
    $failed += "${name}: fetch failed (no connection?)"
    continue
  }
  git -C $path rev-parse -q --verify '@{u}' *> $null
  if ($LASTEXITCODE -ne 0) {
    Write-Host '    its branch is not on GitHub (deleted there?), skipped'
    $failed += "${name}: its branch is not on GitHub"
    continue
  }

  $before = git -C $path rev-parse -q --verify HEAD 2> $null
  git -C $path -c advice.diverging=false merge --ff-only '@{u}'
  if ($LASTEXITCODE -eq 0) {
    $after = git -C $path rev-parse -q --verify HEAD 2> $null
    if ($after -eq $before) { $current++ } else { $pulled += $name }
  } else {
    # show what a reset would throw away, then ask (anything but y/yes means no)
    # (each heading only when there are any)
    $commits = @(git -C $path log --oneline '@{u}..HEAD')
    if ($commits.Count -gt 0) {
      Write-Host '    --- local commits that are not on GitHub:'
      $commits | ForEach-Object { "    $_" }
    }
    $changes = @(git -C $path status -s --untracked-files=no)
    if ($changes.Count -gt 0) {
      Write-Host '    --- uncommitted changes:'
      $changes | ForEach-Object { "    $_" }
    }
    # files git does not track here that GitHub's version has: the reset replaces them with
    # GitHub's. The other untracked files are kept
    $here = New-Object 'System.Collections.Generic.HashSet[string]'
    git -C $path -c core.quotePath=false ls-tree -r --name-only HEAD 2> $null | ForEach-Object { [void]$here.Add($_) }
    $replaced = @(git -C $path -c core.quotePath=false ls-tree -r --name-only '@{u}' |
      Where-Object { -not $here.Contains($_) -and (Test-Path -LiteralPath (Join-Path $path $_)) })
    if ($replaced.Count -gt 0) {
      Write-Host '    --- files git does not track here, which the GitHub version replaces:'
      $replaced | ForEach-Object { Write-Host "    $_" }
    }
    $upstream = git -C $path rev-parse --abbrev-ref '@{u}'
    if (Test-Yes "    git reset --hard ${upstream}? This DELETES the above") {
      git -C $path reset --hard '@{u}'
      if ($LASTEXITCODE -eq 0) { $pulled += "$name (reset --hard)" } else { $failed += $name }
    } else {
      $failed += $name
    }
  }
}

Write-Host ''
Write-Banner 'Summary'
if ($pulled.Count -gt 0) { Write-Host 'Pulled:'; $pulled | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
if ($failed.Count -gt 0) { Write-Host 'Not pulled:'; $failed | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
# nothing was done for the ones that were already up to date
Write-Totals 'repositories' $pulled.Count $failed.Count $current
if ($failed.Count -gt 0) { exit 1 }
