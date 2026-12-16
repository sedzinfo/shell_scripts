# .SYNOPSIS
# Pushes the commits of every git repository in Documents\GitHub (or the folder given) that
# are not on GitHub yet, but first runs R CMD check (r_cmd_check_all.ps1) on each R package those
# commits change, and pushes a repository only when its packages pass: no errors or warnings
# (with -Strict, no notes either). The check runs on a clean copy of the last commit (a git
# worktree), exactly what is pushed, so uncommitted or untracked files neither help nor spoil
# it. Nothing is committed. It lists the repositories with commits to push and asks before it
# checks and pushes them.
#   git_push_checked_all.ps1 [folder] [repository ...]   every repository, or only the ones named
#   git_push_checked_all.ps1 -DryRun                     checks, but pushes nothing
#   git_push_checked_all.ps1 -Strict                     notes also stop a push
#   git_push_checked_all.ps1 -Yes                        pushes without asking first
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a repository.
# Commits that change nothing that goes into a package (only its site in docs\, or other
# files in .Rbuildignore) are pushed without a check. A repository behind GitHub, or without
# an upstream branch, is skipped. Only the commit that was listed is checked and pushed:
# commits made while the checks run wait for the next run. The exit code is 1 if any
# repository with commits to push was not pushed.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$DryRun,
  [switch]$Strict,
  [switch]$Yes
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path: a plain word is a repository, as a repository's name may
# also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_push_checked_all.ps1 -?)"; exit 1 }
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

# a row of the summary: repository, branch, number of commits, the time its check and push
# took, and what happened
function Format-Line([string]$repo, [string]$branch, [string]$commits, [string]$time, [string]$result) {
  return '{0,-32} {1,-12} {2,7} {3,7} {4}' -f $repo, $branch, $commits, $time, $result
}

# the checks are those of r_cmd_check_all.ps1, in the r folder next to this git folder
$checker = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'r') 'r_cmd_check_all.ps1'
if (-not (Test-Path -LiteralPath $checker)) {
  Write-Host "r_cmd_check_all.ps1 is needed in the r folder: $checker"; exit 1
}

# the clean copies and the checks' logs; the checks get their own folder, so that they
# never clash with an r_cmd_check_all.ps1 running at the same time
$cache = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } elseif ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.cache' }
$out = Join-Path $cache 'git_push_checked_all'
New-Item -ItemType Directory -Path $out -Force | Out-Null

# the clean copy of a repository, removed after each repository and at the end, also after
# Ctrl+C. git removes it, and only as a worktree of that repository
$worktree = $null; $worktree_of = $null
function Remove-Worktree {
  if ($script:worktree) {
    git -C $script:worktree_of worktree remove --force $script:worktree 2> $null
    git -C $script:worktree_of worktree prune 2> $null
  }
  $script:worktree = $null; $script:worktree_of = $null
}

# a regular expression for the lines of a .Rbuildignore (given as lines): R CMD build leaves
# out every path that matches one of them, ignoring case
function Get-IgnoreRegex([string[]]$lines) {
  $patterns = @($lines | Where-Object { $_ -and $_.Trim() } | ForEach-Object { "(?:$_)" })
  return $patterns -join '|'
}

# whether a file (relative to its package folder) goes into the built package: neither it
# nor a folder it is in matches .Rbuildignore. .Rbuildignore itself counts, as it changes
# what is built. A line .NET cannot read as a regular expression leaves the file in
function Test-GoesIntoBuild([string]$regex, [string]$file) {
  if ($file -ceq '.Rbuildignore' -or -not $regex) { return $true }
  $path = ''
  foreach ($part in $file -split '/') {
    $path = if ($path) { "$path/$part" } else { $part }
    try {
      if ([regex]::IsMatch($path, $regex, 'IgnoreCase')) { return $false }
    } catch {
      return $true
    }
  }
  return $true
}

# the result of the check of a package just run: the Status line of its log. r_cmd_check_all.ps1
# makes the package's folder anew for each check, so an older folder means that this run
# did not check it
function Get-Status([string]$name, [datetime]$since) {
  $work = Join-Path (Join-Path (Join-Path $out 'cache') 'r_cmd_check_all') $name
  if (-not (Test-Path -LiteralPath $work) -or (Get-Item -LiteralPath $work).LastWriteTime -lt $since) {
    return 'not checked'
  }
  $log = Join-Path (Join-Path $work "$name.Rcheck") '00check.log'
  if (-not (Test-Path -LiteralPath $log)) { return 'build failed' }
  $status = Get-Content -LiteralPath $log | Where-Object { $_ -cmatch '^Status: ' } | Select-Object -Last 1
  if ($status) { return $status -creplace '^Status: ', '' }
  return 'check did not finish'
}

# whether a check result lets the push through
function Test-Passes([string]$status) {
  if ($status -ceq 'OK') { return $true }
  if ($status -clike '*ERROR*' -or $status -clike '*WARNING*') { return $false }
  if ($status -clike '*NOTE*') { return -not $Strict }
  return $false
}

# runs r_cmd_check_all.ps1 on the packages of the clean copy and shows its lines for each
# package, without its summary, with their colors and with the copy shown as the repository:
# its path, and the name of its folder, which is what r_cmd_check_all.ps1 shows for a package
# at the top of the repository; all its lines go to a log
function Invoke-Checker([string]$repo, [string[]]$packages, [string]$log) {
  $saved = $env:XDG_CACHE_HOME
  $env:XDG_CACHE_HOME = Join-Path $out 'cache'
  $copy = Split-Path -Leaf $script:worktree
  $skip = $false; $pieces = @(); $logged = New-Object System.Collections.Generic.List[string]
  # Write-Host records the console's color also for a line without one; only the others
  # are shown in color (and not a color some consoles report as -1, "none")
  $default = try { $Host.UI.RawUI.ForegroundColor } catch { $null }
  try {
    # Write-Host writes to stream 6, so 6>&1 passes its lines on; a line written in parts
    # (-NoNewline) is put together before it is shown
    & $checker $script:worktree @packages 6>&1 2>&1 | ForEach-Object {
      $text = "$_"; $color = $null; $continues = $false
      if ($_ -is [System.Management.Automation.InformationRecord] -and
          $_.MessageData -is [System.Management.Automation.HostInformationMessage]) {
        $text = $_.MessageData.Message
        $color = $_.MessageData.ForegroundColor
        $continues = $_.MessageData.NoNewLine
      }
      $pieces += , @($text, $color)
      if ($continues) { return }
      $line = ($pieces | ForEach-Object { $_[0] }) -join ''
      $logged.Add($line)
      if ($line -like '*Summary*') { $skip = $true }
      if (-not $skip -and $line -and $line -notlike 'Checking*' -and $line -notlike '#*') {
        Write-Host '  ' -NoNewline
        foreach ($piece in $pieces) {
          $shown = $piece[0].Replace($script:worktree, $repo).Replace($copy, $repo)
          $color = $piece[1]
          if ($null -ne $color -and [Enum]::IsDefined([ConsoleColor], $color) -and $color -ne $default) {
            Write-Host $shown -ForegroundColor $color -NoNewline
          } else {
            Write-Host $shown -NoNewline
          }
        }
        Write-Host ''
      }
      $pieces = @()
    }
  } finally {
    if ($null -eq $saved) { Remove-Item Env:XDG_CACHE_HOME -ErrorAction SilentlyContinue } else { $env:XDG_CACHE_HOME = $saved }
  }
  [IO.File]::WriteAllText($log, ($logged -join [Environment]::NewLine) + [Environment]::NewLine)
}

Write-Host "Pushing what is not on GitHub yet in $Root, after checking the R packages it changes"
if ($Strict) { Write-Host 'Strict: notes also stop a push' }
if ($DryRun) { Write-Host 'Dry run: nothing is pushed' }

# for the table at the end: $pushed counts, in a dry run, the ones that it would push, and
# $nothing the ones with nothing to push or nowhere to push to
$not_pushed = @(); $summary = @(); $pushed = 0; $nothing = 0
# first, after a fetch, the repositories with commits to push, each with its last commit,
# which is what is checked and pushed, and the branch on GitHub it goes to
$found = @(); $todo = @()
foreach ($folder in Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name) {
  $dir = $folder.FullName
  if (-not (Test-Path -LiteralPath (Join-Path $dir '.git'))) { continue }
  $repo = $folder.Name
  if ($only.Count -gt 0 -and -not ($only -contains $repo)) { continue }
  $found += $repo

  # the branch (also in a repository without commits yet) and where it is pushed to
  $branch = git -C $dir symbolic-ref -q --short HEAD 2> $null
  $remote = $null; $merge = $null
  if ($branch) {
    $remote = git -C $dir config "branch.$branch.remote"
    $merge = git -C $dir config "branch.$branch.merge"
  }
  if (-not $remote -or $remote -eq '.' -or -not $merge) {
    # without an upstream branch there is nowhere to push to
    $reason = if (-not $branch) { 'detached HEAD' } else { "no upstream branch (git push -u origin $branch the first time)" }
    $summary += Format-Line $repo $branch '' '' "skipped: $reason"; $nothing++
    continue
  }
  git -C $dir fetch -q 2> $null
  if ($LASTEXITCODE -ne 0) {
    $not_pushed += $repo; $summary += Format-Line $repo $branch '' '' 'skipped: fetch failed (no connection?)'
    continue
  }
  # after the fetch, as the branch may have been deleted on GitHub (with fetch.prune)
  $upstream = git -C $dir rev-parse -q --verify --symbolic-full-name '@{u}' 2> $null
  $sha = git -C $dir rev-parse -q --verify HEAD 2> $null
  if (-not $upstream -or -not $sha) {
    $reason = if (-not $sha) { 'no commits yet' } else { 'its branch is not on GitHub (deleted there?)' }
    $summary += Format-Line $repo $branch '' '' "skipped: $reason"; $nothing++
    continue
  }
  $ahead = [int](git -C $dir rev-list --count "$upstream..$sha")
  $behind = [int](git -C $dir rev-list --count "$sha..$upstream")
  if ($ahead -eq 0) { $nothing++; continue }
  if ($behind -gt 0) {
    $not_pushed += $repo
    $summary += Format-Line $repo $branch $ahead '' "not pushed: $(Format-Count $behind 'commit') on GitHub to pull first (git_pull_all.ps1)"
    continue
  }
  # with its uncommitted files, which stay here
  $todo += [pscustomobject]@{
    Dir = $dir; Repo = $repo; Branch = $branch; Sha = $sha; Upstream = $upstream
    Remote = $remote; Merge = $merge; Ahead = $ahead; Uncommitted = @(git -C $dir status --porcelain).Count
  }
}

# a misspelled name would otherwise check and push nothing, quietly
$missing = @($only | Where-Object { $found -notcontains $_ })
if ($missing.Count -gt 0) {
  Write-Host "No repository named $($missing -join ' ') in $Root" -ForegroundColor Red
  exit 1
}

# what is pushed, and the question before anything is
if ($todo.Count -gt 0) {
  Write-Host ''
  Write-Host 'Commits to push, once the R packages they change pass the check:'
  # the titles of the columns, in gray; "uncommitted" (the files that stay here) only when
  # there are some
  $titles = '{0,-32} {1,-12} {2,7}' -f 'repository', 'branch', 'commits'
  if (@($todo | Where-Object { $_.Uncommitted -gt 0 }).Count -gt 0) { $titles += ' {0,11}' -f 'uncommitted' }
  Write-Host "  $titles" -ForegroundColor DarkGray
  foreach ($item in $todo) {
    Write-Host ('  {0,-32} {1,-12} {2,7}' -f $item.Repo, $item.Branch, $item.Ahead) -NoNewline
    if ($item.Uncommitted -gt 0) { Write-Host (' {0,11}' -f $item.Uncommitted) -ForegroundColor DarkGray } else { Write-Host '' }
  }
  if (-not $DryRun -and -not $Yes) {
    if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to push'; exit 1 }
    if (-not (Test-Yes 'Check them and push the ones that pass?')) { Write-Host 'Nothing was pushed'; exit 0 }
  }
}

try {
  foreach ($item in $todo) {
    $dir = $item.Dir; $repo = $item.Repo; $sha = $item.Sha; $upstream = $item.Upstream
    Write-Host ''
    $commits = if ($item.Ahead -eq 1) { '1 commit' } else { "$($item.Ahead) commits" }
    Write-Banner "$repo  ($($item.Branch), $commits to push)"
    git -C $dir log -n 5 --format='  %h %s' "$upstream..$sha"
    if ($item.Ahead -gt 5) { Write-Host '  ...' }
    $start = Get-Date
    $head = git -C $dir rev-parse -q --verify HEAD 2> $null
    if ($head -ne $sha) {
      Write-Host "  HEAD has moved since the list: only $($sha.Substring(0, 7)), as listed, is checked and pushed" -ForegroundColor Yellow
    }
    $uncommitted = @(git -C $dir status --porcelain).Count
    if ($uncommitted -gt 0) { Write-Host "  $(Format-Count $uncommitted 'uncommitted file') left here, neither checked nor pushed" }

    # the R packages in the commit whose built package the new commits change; with
    # core.quotePath off, git writes a name with letters such as o-umlaut as it is
    $changed = @(git -C $dir -c core.quotePath=false diff --name-only --no-renames $upstream $sha)
    $packages = @()
    foreach ($description in @(git -C $dir -c core.quotePath=false ls-tree -r --name-only $sha | Where-Object { $_ -cmatch '^([^/]+/)?DESCRIPTION$' })) {
      $prefix = $description.Substring(0, $description.Length - 'DESCRIPTION'.Length)
      $name = git -C $dir show "${sha}:$description" | Where-Object { $_ -match '^Package:\s*(.*?)\s*$' } |
        Select-Object -First 1 | ForEach-Object { $_ -replace '^Package:\s*(.*?)\s*$', '$1' }
      if (-not $name) { continue }
      $regex = Get-IgnoreRegex @(git -C $dir show "${sha}:${prefix}.Rbuildignore" 2> $null)
      foreach ($file in $changed) {
        if (-not ($file.StartsWith($prefix) -and $file.Length -gt $prefix.Length)) { continue }
        if (Test-GoesIntoBuild $regex $file.Substring($prefix.Length)) { $packages += $name; break }
      }
    }

    $checked = ''
    if ($packages.Count -gt 0) {
      Write-Host "  checking $($packages -join ' ') on a clean copy of the last commit"
      $suffix = -join ((48..57) + (97..122) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
      $worktree = Join-Path $out "$repo.$suffix"; $worktree_of = $dir
      $worktree_log = Join-Path $out "$repo.worktree.log"
      $output = git -C $dir worktree add --detach -q $worktree $sha 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
      if ($LASTEXITCODE -ne 0) {
        [IO.File]::WriteAllText($worktree_log, (@($output) -join [Environment]::NewLine) + [Environment]::NewLine)
        $result = "not pushed: could not make a clean copy ($worktree_log)"
        Write-Host "  $result" -ForegroundColor Red
        Remove-Worktree
        $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $item.Ahead (Get-Duration $start) $result
        continue
      }
      # the copy has a .git file where a repository has a .git folder. R CMD build always
      # leaves the folder out, but not the file, which R CMD check then notes as a hidden
      # file; the copy's .Rbuildignore leaves it out
      $ignore = Join-Path $worktree '.Rbuildignore'
      if ((Test-Path -LiteralPath $ignore) -and -not ([IO.File]::ReadAllText($ignore)).EndsWith("`n") -and (Get-Item -LiteralPath $ignore).Length -gt 0) {
        [IO.File]::AppendAllText($ignore, "`n")
      }
      [IO.File]::AppendAllText($ignore, "^\.git`$`n")
      # r_cmd_check_all.ps1's lines for each package, without its summary
      $check_start = Get-Date
      Invoke-Checker $repo $packages (Join-Path $out "$repo.check.log")
      Remove-Worktree
      $failing = @(); $results = @()
      foreach ($name in $packages) {
        $status = Get-Status $name $check_start
        $results += "$name $status"
        if (-not (Test-Passes $status)) { $failing += "$name $status" }
      }
      $checked = " (checked: $($results -join ', '))"
      if ($failing.Count -gt 0) {
        $result = "not pushed: $($failing -join ', ')"
        Write-Host "  $result" -ForegroundColor Red
        $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $item.Ahead (Get-Duration $start) $result
        continue
      }
    } else {
      $checked = ' (no R package changed)'
    }

    $push_log = Join-Path $out "$repo.push.log"
    if ($DryRun) {
      $result = "would push$checked"; $pushed++
      Write-Host "  $result" -ForegroundColor Green
    } else {
      $output = git -C $dir push -q $item.Remote "${sha}:$($item.Merge)" 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
      $status = $LASTEXITCODE
      [IO.File]::WriteAllText($push_log, (@($output) -join [Environment]::NewLine) + [Environment]::NewLine)
      if ($status -eq 0) {
        $result = "pushed$checked"; $pushed++
        Write-Host "  $result" -ForegroundColor Green
      } else {
        $result = "push failed (see $push_log)"
        Write-Host "  $result" -ForegroundColor Red
        @($output) | Select-Object -Last 5 | ForEach-Object { Write-Host "    $_" }
        $not_pushed += $repo
      }
    }
    $summary += Format-Line $repo $item.Branch $item.Ahead (Get-Duration $start) $result
  }
} finally {
  Remove-Worktree
}

Write-Host ''
Write-Banner 'Summary'
if ($summary.Count -gt 0) {
  Write-Host ('  {0,-32} {1,-12} {2,7} {3,7} {4}' -f 'repository', 'branch', 'commits', 'time', 'result') -ForegroundColor DarkGray
  $summary | ForEach-Object { Write-Host "  $_" }
  if ($not_pushed.Count -gt 0) { Write-Host "Not pushed: $($not_pushed -join ' ')" -ForegroundColor Red }
  Write-Host ''
}
$would = if ($DryRun) { 'would push' } else { '' }
Write-Totals 'repositories' $pushed $not_pushed.Count $nothing $would
if ($not_pushed.Count -gt 0) { exit 1 }
exit 0
