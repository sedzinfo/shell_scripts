# .SYNOPSIS
# Pushes the commits of every git repository in Documents\GitHub (or the folder given) that
# are not on GitHub yet, after it has prepared the R packages those commits change: their help
# pages and NAMESPACE (r_document_all.ps1), their pkgdown website when the repository keeps it
# (r_pkgdown_all.ps1) and the manifest.json of a Shiny app that has one
# (r_manifest_update_all.ps1). It commits what these change, runs R CMD check
# (r_cmd_check_all.ps1) on that commit, and pushes a repository only when its packages pass:
# no errors or warnings (with -Strict, no notes either). It lists the repositories with commits
# to push and asks before it changes anything.
#   git_push_prepared_all.ps1 [folder] [repository ...]   every repository, or only the ones named
#   git_push_prepared_all.ps1 -DryRun                     only shows what it would do
#   git_push_prepared_all.ps1 -Strict                     notes also stop a push
#   git_push_prepared_all.ps1 -Yes                        without asking first
#   git_push_prepared_all.ps1 -AsIs                       pushes the commits as they are, as git
#                                                         push would: nothing is prepared,
#                                                         committed or checked, and uncommitted
#                                                         changes stay here
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a repository.
# The help pages, website and manifest are made from the files on disk, so a package with
# uncommitted changes is not prepared, and its repository is not pushed: commit or stash them
# first. Only what preparing makes anew (man\, NAMESPACE, the website, manifest.json) may be
# uncommitted, and the commit has these files only. Before the website is built, the stale
# caches of its articles are deleted. The check runs on a clean copy of that commit (a git
# worktree), exactly what is pushed. Commits that change nothing that goes into
# a package (only its website, or other files in .Rbuildignore) are pushed without a check. The
# PDF manual and the tarball are not made here: the build-tarball workflow makes them on
# GitHub. A repository behind GitHub, on a detached HEAD or without an upstream branch is
# skipped. The exit code is 1 if any repository with commits to push was not pushed.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$DryRun,
  [switch]$Strict,
  [switch]$Yes,
  [switch]$AsIs
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path: a plain word is a repository, as a repository's name may
# also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_push_prepared_all.ps1 -?)"; exit 1 }
  $path = $arg.Trim().Trim('"') -replace '^~', $HOME
  if (-not $Root -and ($arg -match '[\\/]|^[A-Za-z]:' -or $arg -in '~', '.', '..')) {
    $Root = $path
  } else {
    $only += $arg
  }
}

if ($AsIs -and $Strict) {
  Write-Host '-Strict is about the check, which -AsIs leaves out: give one of them'; exit 1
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

# the scripts that do the work, in the r folder next to this git folder
$rdir = Join-Path (Split-Path -Parent $PSScriptRoot) 'r'
foreach ($script in 'r_document_all.ps1', 'r_pkgdown_all.ps1', 'r_manifest_update_all.ps1', 'r_cmd_check_all.ps1') {
  if (-not (Test-Path -LiteralPath (Join-Path $rdir $script))) {
    Write-Host "$script is needed in the r folder: $(Join-Path $rdir $script)"; exit 1
  }
}

# what the steps said, and the clean copies the checks run on; the checks get their own
# folder, so that they never clash with an r_cmd_check_all.ps1 running at the same time
$cache = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } elseif ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.cache' }
$out = Join-Path $cache 'git_push_prepared_all'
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

# what git prints, as lines of text (its errors too)
function ConvertTo-Text {
  process { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
}

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
function Get-Branch([string]$dir) {
  $ref = git -C $dir symbolic-ref -q HEAD 2> $null
  if ($ref) { return $ref -creplace '^refs/heads/', '' }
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

# the folder of the package in folder $prefix of repository $dir (relative to it, as rwf/rwf/,
# or empty at its top)
function Get-PackageFolder([string]$dir, [string]$prefix) {
  if ($prefix) { return Join-Path $dir $prefix.TrimEnd('/') }
  return $dir
}

# the pkgdown website of the package in folder $prefix of repository $dir, relative to the
# repository (with /, as git writes paths), when the repository keeps it: it is inside the
# repository and git has files in it. Nothing for a package without one, or whose website
# GitHub Actions builds (its folder is then ignored by git)
function Get-Site([string]$dir, [string]$prefix) {
  $site = Get-PkgdownSite (Get-PackageFolder $dir $prefix)
  if (-not $site) { return '' }
  $top = [IO.Path]::GetFullPath($dir).TrimEnd('\', '/')
  if (-not $site.StartsWith($top + [IO.Path]::DirectorySeparatorChar)) { return '' }
  $site = $site.Substring($top.Length + 1) -replace '\\', '/'
  if (-not (git -C $dir ls-files -- $site | Select-Object -First 1)) { return '' }
  return $site
}

# the R packages of commit $to of repository $dir that the commits after $from change, each with
# its Prefix (its folder in the repository, as rwf/rwf/, or empty at the top), Name and Site
# (Get-Site). With build, only the packages whose built package changes: a file that
# .Rbuildignore leaves out does not count. Otherwise every file of the package counts but its
# website, which preparing makes
function Get-ChangedPackages([string]$dir, [string]$from, [string]$to, [string]$mode) {
  # with core.quotePath off, git writes a name with letters such as o-umlaut as it is
  $changed = @(git -C $dir -c core.quotePath=false diff --name-only --no-renames $from $to)
  foreach ($description in @(git -C $dir -c core.quotePath=false ls-tree -r --name-only $to | Where-Object { $_ -cmatch '^([^/]+/)?DESCRIPTION$' })) {
    $prefix = $description.Substring(0, $description.Length - 'DESCRIPTION'.Length)
    $name = git -C $dir show "${to}:$description" | Where-Object { $_ -cmatch '^Package:\s*(.*?)\s*$' } |
      Select-Object -First 1 | ForEach-Object { $_ -creplace '^Package:\s*(.*?)\s*$', '$1' }
    if (-not $name) { continue }
    $regex = ''; $site = ''
    if ($mode -eq 'build') {
      $regex = Get-IgnoreRegex @(git -C $dir show "${to}:${prefix}.Rbuildignore" 2> $null)
    } else {
      $site = Get-Site $dir $prefix
    }
    foreach ($file in $changed) {
      if (-not ($file.StartsWith($prefix) -and $file.Length -gt $prefix.Length)) { continue }
      if ($mode -eq 'build') {
        if (-not (Test-GoesIntoBuild $regex $file.Substring($prefix.Length))) { continue }
      } elseif ($site -and $file.StartsWith("$site/")) {
        continue
      }
      [pscustomobject]@{ Prefix = $prefix; Name = $name; Site = $site }
      break
    }
  }
}

# the uncommitted files (changed, staged or new) of the packages given (as Get-ChangedPackages
# gives them) in repository $dir: all but what preparing makes anew, the help pages, NAMESPACE,
# website and manifest.json. These are made from the others, which must therefore be committed
# first
function Get-UncommittedSources([string]$dir, [object[]]$packages) {
  foreach ($package in $packages) {
    $prefix = $package.Prefix
    $made = @(":(exclude,literal)${prefix}man", ":(exclude,literal)${prefix}NAMESPACE", ":(exclude,literal)${prefix}manifest.json")
    if ($package.Site) { $made += ":(exclude,literal)$($package.Site)" }
    $folder = if ($prefix) { $prefix } else { '.' }
    git -C $dir -c core.quotePath=false status --porcelain --no-renames --untracked-files=normal -- $folder @made |
      ForEach-Object { $_.Substring(3) }
  }
}

# files on one line: the first five, and how many there are in all
function Format-OneLine([string[]]$files) {
  $line = ($files | Select-Object -First 5) -join ' '
  if ($files.Count -gt 5) { $line += " ... ($($files.Count) in all)" }
  return $line
}

# what preparing the package in folder $prefix of repository $dir, whose website is $site,
# makes: its help pages when it uses roxygen, its website when the repository keeps it, and its
# manifest when it is a Shiny app with a manifest.json
function Get-Steps([string]$dir, [string]$prefix, [string]$site) {
  $folder = Get-PackageFolder $dir $prefix
  if (Test-UsesRoxygen $folder) { 'help pages' }
  if ($site) { 'website' }
  if ((Test-Path -LiteralPath (Join-Path $folder 'manifest.json')) -and (Test-Path -LiteralPath (Join-Path $folder 'app.R'))) { 'manifest' }
}

# runs a step of preparing a package (a script of the r folder), with its lines in a log, and
# shows what it says about the package after the step's name: what it did, and below what it
# warns about (all of its lines when it stopped before it came to the package). The script gets
# $positional as they are and $named as its options, such as @{ Yes = $true }. Returns the
# step's exit code
function Invoke-Step([string]$label, [string]$log, [string]$script, [string[]]$positional, [hashtable]$named) {
  $console = -not [Console]::IsOutputRedirected
  if ($console) { Write-Host "  $label ..." -NoNewline }
  $lines = New-Object System.Collections.Generic.List[string]
  $piece = ''
  # Write-Host writes to stream 6, so *>&1 passes its lines on, with the errors; a line
  # written in parts (-NoNewline) is put together first
  & $script @positional @named *>&1 | ForEach-Object {
    if ($_ -is [System.Management.Automation.InformationRecord] -and
        $_.MessageData -is [System.Management.Automation.HostInformationMessage]) {
      $piece += $_.MessageData.Message
      if ($_.MessageData.NoNewLine) { return }
    } elseif ($_ -is [System.Management.Automation.ErrorRecord]) {
      $piece += $_.Exception.Message
    } else {
      $piece += "$_"
    }
    foreach ($part in ($piece -split "`r?`n")) { $lines.Add($part) }
    $piece = ''
  }
  $status = $LASTEXITCODE
  if ($piece) { $lines.Add($piece) }
  [IO.File]::WriteAllText($log, ($lines -join [Environment]::NewLine) + [Environment]::NewLine)
  if ($console) { Write-Host ("`r" + (' ' * ($label.Length + 6)) + "`r") -NoNewline }

  # the lines from the one under the package's title to the next line of #, the summary's
  $banner = '#' * 80
  $seen = $false; $title = $false; $kept = @(); $early = @()
  foreach ($text in $lines) {
    if ($text -ceq $banner) {
      if ($seen) { break }
      $seen = $true; $title = $true; continue
    }
    if ($title) { $title = $false; continue }
    if (-not $text.Trim()) { continue }
    if ($seen) { $kept += $text } else { $early += $text }
  }
  if (-not $seen) { $kept = $early }
  # the lines under the first keep their own indentation, less what they all have
  $least = -1
  for ($i = 1; $i -lt $kept.Count; $i++) {
    $indent = $kept[$i].Length - $kept[$i].TrimStart().Length
    if ($least -lt 0 -or $indent -lt $least) { $least = $indent }
  }
  $first = if ($kept.Count -gt 0) { $kept[0].Trim() } else { '' }
  if ($status -eq 0) {
    if (-not $first) { $first = 'done' }
    Write-Host "  ${label}: $first"
  } else {
    if (-not $first) { $first = "failed, see $log" }
    Write-Host "  ${label}: " -NoNewline
    Write-Host $first -ForegroundColor Red
  }
  for ($i = 1; $i -lt $kept.Count; $i++) { Write-Host ('    ' + $kept[$i].Substring($least).TrimEnd()) }
  return $status
}

# prepares the package in folder $prefix of repository $dir, named $name, whose website is
# $site, each step by the script of the r folder that does it. Stops at the first step that
# fails, which it puts in $script:failedStep
function Invoke-Prepare([string]$dir, [string]$prefix, [string]$name, [string]$site) {
  $folder = Get-PackageFolder $dir $prefix
  $steps = @(Get-Steps $dir $prefix $site)
  if ($steps.Count -eq 0) {
    Write-Host "  ${name}: nothing to prepare (no roxygen, website or manifest)"
    return
  }
  Write-Host "  preparing ${name}: $($steps -join ', ')"
  foreach ($step in $steps) {
    $status = switch ($step) {
      'help pages' {
        Invoke-Step $step (Join-Path $out "$name.document.log") (Join-Path $rdir 'r_document_all.ps1') @($dir, $name) @{ Yes = $true }
      }
      'website' {
        Invoke-Step $step (Join-Path $out "$name.pkgdown.log") (Join-Path $rdir 'r_pkgdown_all.ps1') @($dir, $name) @{ Yes = $true }
      }
      # written only: without -NoPush it would commit and push the manifest on its own
      'manifest' {
        Invoke-Step $step (Join-Path $out "$name.manifest.log") (Join-Path $rdir 'r_manifest_update_all.ps1') @(Split-Path -Leaf $folder) @{ Root = (Split-Path -Parent $folder); Yes = $true; NoPush = $true }
      }
    }
    if ($status -ne 0) { $script:failedStep = "the $step of $name"; return }
  }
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
    & (Join-Path $rdir 'r_cmd_check_all.ps1') $script:worktree @packages 6>&1 2>&1 | ForEach-Object {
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

# a row of the summary: repository, branch, number of commits, the time its preparing, check
# and push took, and what happened
function Format-Line([string]$repo, [string]$branch, [string]$commits, [string]$time, [string]$result) {
  return '{0,-32} {1,-12} {2,7} {3,7} {4}' -f $repo, $branch, $commits, $time, $result
}

Write-Banner 'Repositories'
Write-Host "Looking for commits not on GitHub yet in $Root"
if ($Strict) { Write-Host 'Strict: notes also stop a push' }
if ($AsIs) { Write-Host 'As they are: no R package is prepared or checked' }
if ($DryRun) { Write-Host 'Dry run: nothing is changed or pushed' }

# the repositories, and a misspelled name, which would otherwise push nothing, quietly
$folders = @(Get-ChildItem -LiteralPath $Root -Directory -Force | Sort-Object Name |
    Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName '.git')) -and ($only.Count -eq 0 -or $only -ccontains $_.Name) })
$missing = @($only | Where-Object { @($folders | ForEach-Object { $_.Name }) -cnotcontains $_ })
if ($missing.Count -gt 0) { Write-Host "No repository named $($missing -join ' ') in $Root" -ForegroundColor Red; exit 1 }
if ($folders.Count -eq 0) { Write-Host "No git repositories in $Root"; exit 1 }

# the repositories that have a branch on GitHub to push to, fetched first, 8 at a time, so that
# a repository behind GitHub is seen
$toFetch = @()
foreach ($folder in $folders) {
  $branch = Get-Branch $folder.FullName
  if ($branch -and (git -C $folder.FullName config "branch.$branch.merge")) { $toFetch += $folder.FullName }
}
$unfetched = @(Invoke-FetchAll $toFetch)

# for the table at the end: $pushed counts, in a dry run, the ones that it would push, and
# $nothing the ones with nothing to push or nowhere to push to
$not_pushed = @(); $summary = @(); $pushed = 0; $nothing = 0; $blocked = @()
# the repositories with commits to push, each with its last commit, which is what is prepared,
# checked and pushed, the branch on GitHub it goes to, and the packages to prepare
$todo = @()
foreach ($folder in $folders) {
  $dir = $folder.FullName; $repo = $folder.Name
  # the branch and where it is pushed to
  $branch = Get-Branch $dir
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
  if ($unfetched -contains $dir) {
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
  # the packages to prepare (none with -AsIs); uncommitted files they are made from stop it here
  $packages = @()
  if (-not $AsIs) { $packages = @(Get-ChangedPackages $dir $upstream $sha 'prepare') }
  $sources = @(Get-UncommittedSources $dir $packages)
  if ($sources.Count -gt 0) {
    $not_pushed += $repo; $blocked += '{0,-32} {1}' -f $repo, (Format-OneLine $sources)
    $summary += Format-Line $repo $branch $ahead '' "not pushed: uncommitted in its package: $(Format-OneLine $sources)"
    continue
  }
  # with its uncommitted files, which stay here
  $todo += [pscustomobject]@{
    Dir = $dir; Repo = $repo; Branch = $branch; Sha = $sha; Upstream = $upstream; Remote = $remote
    Merge = $merge; Ahead = $ahead; Uncommitted = @(git -C $dir status --porcelain).Count; Packages = $packages
  }
}

# the repositories that cannot be pushed as they are, and why
if ($blocked.Count -gt 0) {
  Write-Host ''
  Write-Host 'Not pushed: their help pages, website or manifest would be made from uncommitted files'
  Write-Host '(commit or stash them, then run it again):'
  $blocked | ForEach-Object { Write-Host "  $_" }
}

# what is pushed, and the question before anything is changed
if ($todo.Count -gt 0) {
  Write-Host ''
  if ($AsIs) {
    Write-Host 'Commits to push:'; $question = 'Push them?'
  } else {
    Write-Host 'Commits to push, once the R packages they change are prepared and pass the check:'
    $question = 'Prepare and check them, and push the ones that pass?'
  }
  # the titles of the columns, in gray; "uncommitted" (the files that stay here) only when
  # there are some
  $titles = '{0,-32} {1,-12} {2,7}' -f 'repository', 'branch', 'commits'
  if (@($todo | Where-Object { $_.Uncommitted -gt 0 }).Count -gt 0) { $titles += ' {0,11}' -f 'uncommitted' }
  Write-Host "  $titles" -ForegroundColor DarkGray
  foreach ($item in $todo) {
    Write-Host ('  {0,-32} {1,-12} {2,7}' -f $item.Repo, $item.Branch, $item.Ahead) -NoNewline
    if ($item.Uncommitted -gt 0) { Write-Host (' {0,11}' -f $item.Uncommitted) -ForegroundColor DarkGray } else { Write-Host '' }
    # the commits are shown here with -AsIs, as no part for each repository follows
    if ($AsIs) {
      git -C $item.Dir log -n 5 --format='    %h %s' "$($item.Upstream)..$($item.Sha)" | ForEach-Object { Write-Host $_ }
      if ($item.Ahead -gt 5) { Write-Host '    ...' }
    }
  }
  if (-not $DryRun -and -not $Yes) {
    if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to push'; exit 1 }
    if (-not (Test-Yes $question)) { Write-Host 'Nothing was changed or pushed'; exit 0 }
  }
}

try {
  foreach ($item in $todo) {
    $dir = $item.Dir; $repo = $item.Repo; $sha = $item.Sha; $upstream = $item.Upstream; $ahead = $item.Ahead
    # with -AsIs, the commit that was listed goes to the branch on GitHub, and that is all
    if ($AsIs) {
      $target = "$($item.Remote)/$($item.Merge -replace '^refs/heads/', '')"; $start = Get-Date
      if ($DryRun) {
        $pushed++; $summary += Format-Line $repo $item.Branch $ahead '' "would push to $target"
        continue
      }
      $output = @(git -C $dir push -q $item.Remote "${sha}:$($item.Merge)" 2>&1 | ConvertTo-Text)
      if ($LASTEXITCODE -eq 0) {
        $result = "pushed to $target"; $pushed++
      } else {
        # why, without the lines of git that say only that it failed (To ..., hints)
        $why = @($output | ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and $_ -notmatch '^To |^hint:|failed to push some refs' }) -join '; '
        if (-not $why) { $why = $output | Select-Object -Last 1 }
        $result = "push failed: $why"; $not_pushed += $repo
      }
      $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
      continue
    }
    Write-Host ''
    Write-Banner "$repo  ($($item.Branch), $(Format-Count $ahead 'commit') to push)"
    # no pager: git writes to the console here, where it would wait for a key
    git --no-pager -C $dir log -n 5 --format='  %h %s' "$upstream..$sha"
    if ($ahead -gt 5) { Write-Host '  ...' }
    $start = Get-Date

    # what came while the list waited for an answer, or while other repositories were pushed:
    # commits that were not listed, another branch, uncommitted changes in a package
    $result = ''
    $head = git -C $dir rev-parse -q --verify HEAD 2> $null
    if ((Get-Branch $dir) -cne $item.Branch -or $head -ne $sha) {
      $result = 'not pushed: new commits or another branch since the list (run it again)'
    } else {
      $sources = @(Get-UncommittedSources $dir $item.Packages)
      if ($sources.Count -gt 0) { $result = "not pushed: uncommitted in its package: $(Format-OneLine $sources)" }
    }
    if ($result) {
      Write-Host "  $result" -ForegroundColor Red
      $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
      continue
    }

    if ($DryRun) {
      if ($item.Packages.Count -eq 0) {
        $result = 'would push (no R package changed)'
      } else {
        $result = 'would prepare'
        foreach ($package in $item.Packages) {
          $what = @(Get-Steps $dir $package.Prefix $package.Site) -join ', '
          if (-not $what) { $what = 'nothing to prepare' }
          $result += " $($package.Name) ($what)"
        }
        $result += ', check and push'
      }
      Write-Host "  $result" -ForegroundColor Green
      $pushed++; $summary += Format-Line $repo $item.Branch $ahead '' $result
      continue
    }

    # each package prepared, and then the files that preparing writes, of all of them
    $script:failedStep = ''; $help = @(); $website = @(); $manifest = @()
    foreach ($package in $item.Packages) {
      Invoke-Prepare $dir $package.Prefix $package.Name $package.Site
      if ($script:failedStep) { break }
      $help += "$($package.Prefix)man", "$($package.Prefix)NAMESPACE", "$($package.Prefix)DESCRIPTION"
      if ($package.Site) { $website += $package.Site }
      $manifest += "$($package.Prefix)manifest.json"
    }
    $head = git -C $dir rev-parse -q --verify HEAD 2> $null
    if ($script:failedStep) {
      $result = "not pushed: $($script:failedStep) failed (its files are left as they are)"
    } elseif ((Get-Branch $dir) -cne $item.Branch -or $head -ne $sha) {
      # commits made (in RStudio, say) or another branch taken while it prepared: the commit
      # below would come after them, and push them too, though they were not listed
      $result = 'not pushed: new commits or another branch while it prepared (what it made is left uncommitted)'
    }
    if ($result) {
      Write-Host "  $result" -ForegroundColor Red
      $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
      continue
    }

    # what preparing changed is committed, those files only, whatever else is staged
    $paths = @(); $committed = 0; $files = 0
    foreach ($path in $help + $website + $manifest) {
      if ((Test-Path -LiteralPath (Join-Path $dir $path)) -or (git -C $dir ls-files -- $path | Select-Object -First 1)) { $paths += $path }
    }
    if ($paths.Count -gt 0) {
      $output = @(git -C $dir add -A -- @paths 2>&1 | ConvertTo-Text)
      if ($LASTEXITCODE -ne 0) {
        $result = "not pushed: could not stage what preparing changed: $($output | Select-Object -First 1)"
      } else {
        git -C $dir diff --cached --quiet -- @paths
        if ($LASTEXITCODE -ne 0) {
          $parts = @()
          git -C $dir diff --cached --quiet -- @help
          if ($LASTEXITCODE -ne 0) { $parts += 'the help pages' }
          if ($website.Count -gt 0) {
            git -C $dir diff --cached --quiet -- @website
            if ($LASTEXITCODE -ne 0) { $parts += 'the pkgdown website' }
          }
          git -C $dir diff --cached --quiet -- @manifest
          if ($LASTEXITCODE -ne 0) { $parts += 'manifest.json' }
          $message = switch ($parts.Count) {
            1 { "Update $($parts[0])" }
            2 { "Update $($parts[0]) and $($parts[1])" }
            default { "Update $($parts[0]), $($parts[1]) and $($parts[2])" }
          }
          $files = @(git -C $dir diff --cached --name-only --no-renames -- @paths).Count
          # with the paths, the commit has these files only, and other staged changes stay staged
          $output = @(git -C $dir commit -q -m $message -- @paths 2>&1 | ConvertTo-Text)
          if ($LASTEXITCODE -eq 0) {
            $sha = git -C $dir rev-parse HEAD; $committed = 1
            Write-Host "  committed $(Format-Count $files 'file') as $($sha.Substring(0, 7)): $message"
          } else {
            $result = "not pushed: the commit failed: $($output | Where-Object { $_ } | Select-Object -First 1)"
          }
        }
      }
    }
    if ($result) {
      Write-Host "  $result" -ForegroundColor Red
      $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
      continue
    }
    $left = @(git -C $dir status --porcelain).Count
    if ($left -gt 0) { Write-Host "  $(Format-Count $left 'uncommitted file') left here, neither checked nor pushed" }
    # what is pushed: the commits listed, and the one made here
    $ahead += $committed

    # the R packages whose built package the commits change, checked on a clean copy
    $names = @(Get-ChangedPackages $dir $upstream $sha 'build' | ForEach-Object { $_.Name })
    $checked = ''
    if ($names.Count -gt 0) {
      Write-Host "  checking $($names -join ' ') on a clean copy of the last commit"
      $suffix = -join ((48..57) + (97..122) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
      $worktree = Join-Path $out "$repo.$suffix"; $worktree_of = $dir
      $worktree_log = Join-Path $out "$repo.worktree.log"
      $output = @(git -C $dir worktree add --detach -q $worktree $sha 2>&1 | ConvertTo-Text)
      if ($LASTEXITCODE -ne 0) {
        [IO.File]::WriteAllText($worktree_log, ($output -join [Environment]::NewLine) + [Environment]::NewLine)
        $result = "not pushed: could not make a clean copy ($worktree_log)"
        Write-Host "  $result" -ForegroundColor Red
        Remove-Worktree
        $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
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
      Invoke-Checker $repo $names (Join-Path $out "$repo.check.log")
      Remove-Worktree
      $failing = @(); $results = @()
      foreach ($name in $names) {
        $status = Get-Status $name $check_start
        $results += "$name $status"
        if (-not (Test-Passes $status)) { $failing += "$name $status" }
      }
      $checked = $results -join ', '
      if ($failing.Count -gt 0) {
        $result = "not pushed: $($failing -join ', ')"
        if ($committed) { $result += ' (what preparing changed stays committed here)' }
        Write-Host "  $result" -ForegroundColor Red
        $not_pushed += $repo; $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
        continue
      }
    }

    # what the result says: the commit made here, and the check
    $details = @()
    if ($committed) { $details += "committed $(Format-Count $files 'file')" }
    if ($checked) {
      $details += "checked: $checked"
    } elseif ($item.Packages.Count -eq 0) {
      $details += 'no R package changed'
    }
    $extra = if ($details.Count -gt 0) { " ($($details -join '; '))" } else { '' }
    $push_log = Join-Path $out "$repo.push.log"
    $output = @(git -C $dir push -q $item.Remote "${sha}:$($item.Merge)" 2>&1 | ConvertTo-Text)
    $status = $LASTEXITCODE
    [IO.File]::WriteAllText($push_log, ($output -join [Environment]::NewLine) + [Environment]::NewLine)
    if ($status -eq 0) {
      $result = "pushed$extra"; $pushed++
      Write-Host "  $result" -ForegroundColor Green
    } else {
      $result = "push failed (see $push_log)"
      Write-Host "  $result" -ForegroundColor Red
      $output | Select-Object -Last 5 | ForEach-Object { Write-Host "    $_" }
      $not_pushed += $repo
    }
    $summary += Format-Line $repo $item.Branch $ahead (Get-Duration $start) $result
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
