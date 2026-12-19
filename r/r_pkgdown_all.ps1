# .SYNOPSIS
# Builds the pkgdown website of every R package in Documents\GitHub (or the folder given)
# that has a _pkgdown.yml, one after the other, into the folder the site is published from
# (docs\, or the destination in _pkgdown.yml). Before a build it deletes the stale caches of
# the package's articles, which would show what old code printed
# (r_article_caches_stale_all.ps1). It reports which builds failed and which repositories have
# changed files in their site, to commit and push. It lists the sites and asks first. Nothing
# is committed or pushed.
#   r_pkgdown_all.ps1 [folder] [package ...]   every package, or only the ones named
#   r_pkgdown_all.ps1 -NoExamples              without running the examples (quicker, but
#                                              the help pages then show none)
#   r_pkgdown_all.ps1 -Yes                     without asking first
#   r_pkgdown_all.ps1 -Check                   only lists which sites are out of date:
#                                              nothing is changed
#   r_pkgdown_all.ps1 -Stale                   lists them, then builds only the sites that
#                                              are stale or were never built
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a package.
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf\rwf).
# Mirror repositories with the same package (crypto and golemcrypto) each get their own site.
# The exit code is 1 if any build failed.
# -Check and -Stale compare when a site was built (last_built in docs\pkgdown.yml, or the
# last commit of docs\ when later, as a lazy build does not rewrite last_built) with the last
# change to what it shows: R\, man\, README.md, DESCRIPTION, NEWS.md, _pkgdown.yml, pkgdown\
# and vignettes\.
# When the built site is committed, the commits after the one that brought it count (what was
# committed with it, or before, is in it); when it is built but not committed, the commits
# after it was built. Uncommitted files count by their date. Each site is:
#   up to date      nothing changed since
#   stale           changed since: the files changed are listed
#   never built     no docs\pkgdown.yml
#   not pushed      built, but the site is not committed, or not pushed yet: GitHub shows the
#                   old one
# A site whose folder git ignores, and that a workflow builds and publishes (one that runs
# pkgdown, such as pkgdown.yaml), is what the latest successful run of that workflow on the
# default branch built, not the preview here: it is compared with the commit that run built,
# and every uncommitted change counts. Its latest run is shown when it failed (which counts
# too) or still runs. Such a site can also be:
#   behind          GitHub built a commit that this branch does not have: git pull
#   unknown         GitHub could not be asked
# A private repository needs a token: $env:GITHUB_TOKEN, or the GitHub CLI's when it is
# logged in (gh auth login).
# -Stale does not build such a site here, as its workflow does. With -Check the exit code is 1
# if any site is stale, never built, not pushed, behind or unknown, or the latest run of its
# workflow failed.

# PSScriptAnalyzer takes the 2> $null of git in an if for a > meant as "greater than"
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSPossibleIncorrectUsageOfRedirectionOperator', '')]
param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$NoExamples,
  [switch]$Yes,
  [switch]$Check,
  [switch]$Stale
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path: a plain word is a package, as a package's name may also be a
# folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: r_pkgdown_all.ps1 -?)"; exit 1 }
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

# the packages: every folder with a DESCRIPTION, by folder, as each repository publishes its
# own site; Get-PkgdownSite in lib\helpers.ps1 finds its configuration
$dirs = @(); $no_config = @()
$skip = '^(\.git|renv|venv|\.venv|node_modules|.*\.Rcheck)$'
$descriptions = Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter DESCRIPTION -File -ErrorAction SilentlyContinue |
  Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skip }) } |
  Sort-Object FullName
foreach ($description in $descriptions) {
  $dir = $description.DirectoryName
  $name = Get-Field $description.FullName 'Package'
  if (-not $name) { continue }
  if ($only.Count -gt 0) {
    $folder = Split-Path -Leaf $dir
    if (-not ($only | Where-Object { $_ -ceq $name -or $_ -ceq $folder })) { continue }
  }
  if (Get-PkgdownSite $dir) { $dirs += $dir } else { $no_config += Get-Relative $dir }
}
if ($dirs.Count -eq 0) {
  if ($only.Count -gt 0) { Write-Host "No R packages with a _pkgdown.yml named $($only -join ' ') in $Root" } else { Write-Host "No R packages with a _pkgdown.yml in $Root" }
  if ($no_config.Count -gt 0) { Write-Host "Without one: $($no_config -join ' ') (pkgdown::use_pkgdown() sets one up)" }
  exit 1
}

function Format-Time([datetime]$t) { $t.ToLocalTime().ToString('dd/MM/yyyy HH:mm') }

# a time from GitHub, in UTC: Windows PowerShell 5.1 gives it as text, and PowerShell 7 as a
# date
function ConvertTo-Utc($value) {
  if ($value -is [datetime]) {
    if ($value.Kind -eq [DateTimeKind]::Local) { return $value.ToUniversalTime() }
    return [datetime]::SpecifyKind($value, [DateTimeKind]::Utc)
  }
  return [datetime]::Parse([string]$value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
}

# the workflow that builds and publishes the site of a package whose site folder git
# ignores: the first in .github\workflows that runs pkgdown (not in its comments); nothing
# for the other sites
function Get-PkgdownWorkflow([string]$dir, [string]$dest) {
  git -C $dir check-ignore -q "$dest/" 2> $null
  if ($LASTEXITCODE -ne 0) { return $null }
  $top = git -C $dir rev-parse --show-toplevel 2> $null
  if (-not $top) { return $null }
  $folder = Join-Path $top '.github/workflows'
  foreach ($pattern in '*.yml', '*.yaml') {
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -Filter $pattern -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
      $code = Get-Content -LiteralPath $file.FullName | Where-Object { $_ -notmatch '^\s*#' }
      if ($code -match 'pkgdown::') { return $file }
    }
  }
  return $null
}

# the line of a site: its name, its state in color and the rest; and the notes under it,
# each with a part in color
function Write-SiteLine([string]$label, [string]$state, [string]$color, [string]$rest) {
  Write-Host ('{0,-28} ' -f $label) -NoNewline
  Write-Host $state -ForegroundColor $color -NoNewline
  Write-Host $rest
}
function Write-Note($notes) {
  foreach ($note in $notes) {
    Write-Host '    ' -NoNewline
    Write-Host $note.Text -ForegroundColor $note.Color -NoNewline
    Write-Host $note.Rest
  }
}

# the site of a package that a workflow publishes: Built (when the latest run of the
# workflow that went fine ended), Commit (the commit it built), Notes (the latest run, when it
# failed or still runs), Failed and Running, and Actions (the page of the workflow on GitHub).
# Without such a run, or when GitHub cannot tell, it shows the site's line itself and
# returns $null
function Get-GitHubSite([string]$dir, [string]$label, [IO.FileInfo]$file) {
  $name = $file.Name
  $site = @{ Notes = @(); Failed = $false; Running = $false; Actions = '' }
  $url = git -C $dir remote get-url origin 2> $null
  $slug = $null
  if ($url -and ("$url".TrimEnd('/') -match 'github\.com[:/]+([^/]+)/([^/]+?)(\.git)?$')) { $slug = "$($Matches[1])/$($Matches[2])" }
  if (-not $slug) {
    Write-SiteLine $label 'unknown' Red ": $name publishes the site, but origin is not on GitHub"
    return $null
  }
  # GitHub is asked only for such a site: the token is read the first time (empty without one)
  if ($null -eq $script:token) { $script:token = "$(Get-GitHubToken)" }

  # the default branch, which the workflow publishes
  $answer = Get-GitHub "repos/$slug"
  if ($script:status -eq 404) {
    $script:apiError = "$slug is not on GitHub"
    if (-not $script:token) { $script:apiError += ' (a private repository needs a token)' }
  }
  if ($script:status -ne 200) { Write-SiteLine $label 'unknown' Red ": $($script:apiError)"; return $null }
  $branch = [string]$answer.default_branch
  $site.Actions = "https://github.com/$slug/actions/workflows/$name"
  $runs = "repos/$slug/actions/workflows/$([uri]::EscapeDataString($name))/runs?branch=$([uri]::EscapeDataString($branch))"

  # its latest run there and, when that did not go fine, the latest that did: the site is
  # what that one built
  $answer = Get-GitHub "$runs&per_page=1"
  if ($script:status -eq 404) { Write-SiteLine $label 'not pushed' Red ": GitHub does not have $name yet"; return $null }
  if ($script:status -ne 200) { Write-SiteLine $label 'unknown' Red ": $($script:apiError)"; return $null }
  $run = @($answer.workflow_runs) | Select-Object -First 1
  if (-not $run) {
    Write-SiteLine $label 'never built' Red ": $name has never run on ${branch}: Run workflow on $($site.Actions)"
    return $null
  }
  $result = if ($run.conclusion) { [string]$run.conclusion } else { [string]$run.status }
  $short = ([string]$run.head_sha).Substring(0, 7)
  if ($result -in 'in_progress', 'queued', 'waiting', 'requested', 'pending') {
    $site.Running = $true
    $started = Format-Time (ConvertTo-Utc $run.created_at)
    $site.Notes += @{ Color = 'Yellow'; Text = "$name is building $short now"; Rest = " (started $started): run this again in a few minutes" }
  } elseif ($result -ne 'success') {
    $site.Failed = $true
    $site.Notes += @{ Color = 'Red'; Text = "the latest run of $name, of $short, ended in $result"; Rest = ": $($run.html_url)" }
  }
  if ($result -ne 'success') {
    $answer = Get-GitHub "$runs&status=success&per_page=1"
    if ($script:status -ne 200) { Write-SiteLine $label 'unknown' Red ": $($script:apiError)"; return $null }
    $run = @($answer.workflow_runs) | Select-Object -First 1
  }
  if (-not $run) {
    Write-SiteLine $label 'never built' Red ": no run of $name on $branch went fine"
    Write-Note $site.Notes
    return $null
  }
  $sha = [string]$run.head_sha
  # the commit that run built is in this branch, or GitHub has commits that are not here
  git -C $dir merge-base --is-ancestor $sha HEAD 2> $null
  if ($LASTEXITCODE -ne 0) {
    Write-SiteLine $label 'behind' Yellow ": GitHub built $($sha.Substring(0, 7)), which this branch does not have: git pull, then run this again"
    Write-Note $site.Notes
    return $null
  }
  $site.Built = ConvertTo-Utc $run.updated_at
  $site.Commit = $sha
  return $site
}

# what a site shows
$sources = 'R', 'man', 'README.md', 'DESCRIPTION', 'NEWS.md', '_pkgdown.yml', 'pkgdown', 'vignettes'
# lists the site of each package given: up to date, or what it needs. Sets $attention (how many
# need something) and $staleDirs (the packages whose site is built here and is out of date)
$attention = 0; $staleDirs = @()
function Show-Site([string[]]$dirs) {
  Write-Banner 'Sites'
  foreach ($dir in $dirs) {
    $label = Get-Relative $dir
    # git status gives its files from the top of the repository, also for a package in a folder of it
    $top = git -C $dir rev-parse --show-toplevel 2> $null
    if (-not $top) { $top = $dir }
    # the folder the site is built into: destination in _pkgdown.yml, or docs
    $site = Get-PkgdownSite $dir; $shown = (Get-Relative $site) -replace '\\', '/'
    # a site that git ignores and a workflow publishes: what GitHub built, not the preview here
    $workflow = Get-PkgdownWorkflow $dir $site
    $notes = @(); $failed = $false; $running = $false; $actions = ''
    if ($workflow) {
      $onGitHub = Get-GitHubSite $dir $label $workflow
      if (-not $onGitHub) { $script:attention++; continue }
      $built = $onGitHub.Built; $siteCommit = $onGitHub.Commit; $notes = $onGitHub.Notes
      $failed = $onGitHub.Failed; $running = $onGitHub.Running; $actions = $onGitHub.Actions
      $builtEpoch = [DateTimeOffset]::new($built, [TimeSpan]::Zero).ToUnixTimeSeconds()
    } else {
      $siteYml = Join-Path $site 'pkgdown.yml'
      $builtLine = if (Test-Path -LiteralPath $siteYml) { Select-String -LiteralPath $siteYml -Pattern '^last_built:\s*(\S+)' | Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value } }
      if (-not $builtLine) {
        Write-Host ('{0,-28} ' -f $label) -NoNewline; Write-Host 'never built' -ForegroundColor Red -NoNewline; Write-Host " (no $shown/pkgdown.yml)"
        $script:attention++; $script:staleDirs += $dir; continue
      }
      $built = [datetime]::Parse($builtLine, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
      $builtEpoch = [DateTimeOffset]::new($built, [TimeSpan]::Zero).ToUnixTimeSeconds()

      # a lazy build (build_site(lazy = TRUE)) does not rewrite last_built: the site is as new as
      # the last commit of anything in it, or, built but not committed, its newest file
      # A site that git ignores (one that GitHub Actions builds and publishes) has no commit, as
      # its folder has no file in git, only the commit that took it out of git, if any
      $siteCommit = $null
      if (-not (git -C $dir status --porcelain -- $site 2> $null) -and (git -C $dir ls-files -- $site 2> $null | Select-Object -First 1)) {
        $siteCommit = git -C $dir log -1 --format=%H -- $site 2> $null
        $t = git -C $dir log -1 --format=%ct -- $site 2> $null
        if ($t -and [long]$t -gt $builtEpoch) { $builtEpoch = [long]$t; $built = [DateTimeOffset]::FromUnixTimeSeconds($builtEpoch).UtcDateTime }
      } else {
        foreach ($f in @(git -C $dir status --porcelain --untracked-files=all -- $site 2> $null)) {
          $item = Get-Item -LiteralPath (Join-Path $top $f.Substring(3)) -Force -ErrorAction SilentlyContinue
          if ($item -and $item.LastWriteTimeUtc -gt $built) { $built = $item.LastWriteTimeUtc }
        }
        $builtEpoch = [DateTimeOffset]::new($built, [TimeSpan]::Zero).ToUnixTimeSeconds()
      }
    }
    if ($siteCommit) {
      $changed = @(git -C $dir diff --name-only $siteCommit HEAD -- @sources 2> $null)
    } else {
      $changed = @(git -C $dir log --since="@$builtEpoch" --format= --name-only -- @sources 2> $null | Where-Object { $_ })
    }
    $latestEpoch = [long](git -C $dir log -1 --format=%ct -- @sources 2> $null)
    $latest = [DateTimeOffset]::FromUnixTimeSeconds($latestEpoch).UtcDateTime
    # uncommitted files by their date (as UTF-8, for names with Greek or other letters)
    $encoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $raw = (git -C $dir status --porcelain -z --untracked-files=all -- @sources 2> $null) -join ''
    [Console]::OutputEncoding = $encoding
    foreach ($entry in $raw -split "`0") {
      if ($entry.Length -lt 4) { continue }
      $file = $entry.Substring(3)
      $item = Get-Item -LiteralPath (Join-Path $top $file) -Force -ErrorAction SilentlyContinue
      if (-not $item) { continue }
      $t = $item.LastWriteTimeUtc
      # GitHub builds only what is committed: there every uncommitted change counts
      if ($workflow -or $t -gt $built) { $changed += "$file (uncommitted)" }
      if ($t -gt $latest) { $latest = $t }
    }
    # each once, sorted by letter code, so that this and the .sh show the same 8 of a long list
    $changed = [string[]]@($changed | Where-Object { $_ } | Select-Object -Unique)
    [Array]::Sort($changed, [StringComparer]::Ordinal)
    # a site built locally but not committed, or committed but not pushed, is not what GitHub
    # shows (a branch that was never pushed has nothing to compare with)
    $unpushed = @(git -C $dir status --porcelain -- $site 2> $null).Count
    $ahead = [int](git -C $dir rev-list --count '@{upstream}..HEAD' -- $site 2> $null)

    $on = if ($workflow) { ' on GitHub' } else { '' }

    Write-Host ('{0,-28} ' -f $label) -NoNewline
    if ($changed.Count -gt 0) {
      Write-Host 'stale' -ForegroundColor Red -NoNewline
      Write-Host ": built $(Format-Time $built)$on, $($changed.Count) file(s) changed since, the last $(Format-Time $latest)"
      $changed | Select-Object -First 8 | ForEach-Object { Write-Host "    $_" }
      if ($changed.Count -gt 8) { Write-Host "    ... and $($changed.Count - 8) more" }
      # what brings a site that GitHub builds up to date (unless it is being built)
      if (-not $workflow) {
        $script:staleDirs += $dir
      } elseif (-not $running) {
        if ($changed -like '* (uncommitted)') {
          Write-Host "    commit and push: $($workflow.Name) builds the site on GitHub"
        } elseif ((git -C $dir rev-list --count '@{upstream}..HEAD' 2> $null) -ne '0') {
          Write-Host "    push: $($workflow.Name) builds the site on GitHub"
        } else {
          Write-Host "    $($workflow.Name) has not built the latest commit: Run workflow on $actions"
        }
      }
      $script:attention++
    } elseif ($unpushed -gt 0) {
      Write-Host 'not pushed' -ForegroundColor Yellow -NoNewline
      Write-Host ": built $(Format-Time $built), $unpushed file(s) of $shown/ not committed"
      $script:attention++
    } elseif ($ahead -gt 0) {
      Write-Host 'not pushed' -ForegroundColor Yellow -NoNewline
      Write-Host ": built $(Format-Time $built), $(Format-Count $ahead 'commit') of $shown/ not pushed"
      $script:attention++
    } else {
      Write-Host 'up to date' -ForegroundColor Green -NoNewline
      Write-Host " (built $(Format-Time $built)$on)"
      # a failed latest run counts, even when the site is up to date
      if ($failed) { $script:attention++ }
    }
    Write-Note $notes
  }
}

# -Check and -Stale: the list of sites. -Check ends here, and -Stale goes on with the ones that
# are out of date
$current = 0
if ($Check -or $Stale) {
  Show-Site $dirs
  Write-Host ''
}
if ($Check) {
  Write-Banner 'Summary'
  if ($attention -eq 0) {
    Write-Host "All $($dirs.Count) site(s) are up to date" -ForegroundColor Green; exit 0
  } elseif ($staleDirs.Count -gt 0) {
    Write-Host "$attention of $($dirs.Count) site(s) need attention: r_pkgdown_all.ps1 -Stale builds the ones that are out of date, then commit and push them"
  } else {
    Write-Host "$attention of $($dirs.Count) site(s) need attention: see above"
  }
  exit 1
} elseif ($Stale) {
  $current = $dirs.Count - $staleDirs.Count; $dirs = $staleDirs
  if ($dirs.Count -eq 0) {
    Write-Banner 'Summary'
    Write-Host 'No site to build'
    if ($attention -gt 0) { Write-Host "$attention of $current site(s) need something else: see above" }
    Write-Host ''
    Write-Totals 'packages' 0 0 ($current + $no_config.Count)
    exit 0
  }
}

# R and pkgdown are needed, so without them it stops; pandoc renders the articles, and
# without it the script goes on (pkgdown also finds the pandoc that comes with RStudio)
$rscript = Find-Rscript
$missing = @()
if (-not $rscript) { $missing += , @('Rscript', 'runs R', 'RProject.R') }
if (-not (Get-Command pandoc -ErrorAction SilentlyContinue)) { $missing += , @('pandoc', 'the articles (vignettes)', 'JohnMacFarlane.Pandoc') }
if ($missing.Count -gt 0) {
  Write-Host 'Missing:'
  foreach ($m in $missing) { Write-Host ('  {0,-14} {1,-26} package {2}' -f $m[0], "($($m[1]))", $m[2]) }
  $ids = $missing | ForEach-Object { $_[2] }
  foreach ($id in $ids) { Install-Program $id }
  if (-not $rscript) { $rscript = Find-Rscript }
  if (-not $rscript -or -not (Get-Command pandoc -ErrorAction SilentlyContinue)) {
    Write-Host "Install them with: winget install $($ids -join ' ')"
  }
}
if (-not $rscript) { exit 1 }
& $rscript -e "quit(status = !requireNamespace('pkgdown', quietly = TRUE))" 2> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host 'The R package pkgdown is not installed; installing it into your R library ...'
  & $rscript -e "lib <- Sys.getenv('R_LIBS_USER'); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages('pkgdown', lib = lib, repos = 'https://cloud.r-project.org')"
  if ($LASTEXITCODE -ne 0) { exit 1 }
}

$cache = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } elseif ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME '.cache' }
$out = Join-Path $cache 'r_pkgdown_all'
New-Item -ItemType Directory -Path $out -Force | Out-Null

$examples = if ($NoExamples) { 'FALSE' } else { 'TRUE' }

Write-Host "Building $($dirs.Count) site(s) in $Root; logs in $out"
# the question before anything is written
if (-not $Yes) {
  Write-Host "Their sites are built anew: $(($dirs | ForEach-Object { Get-Relative $_ }) -join ' ')"
  Write-Host 'Stale caches of their articles are deleted first (r_article_caches_stale_all.ps1 lists them)'
  if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to build them'; exit 1 }
  if (-not (Test-Yes 'Build them?')) { Write-Host 'Nothing was changed'; exit 0 }
}
if ($no_config.Count -gt 0) { Write-Host "Skipped, no _pkgdown.yml (pkgdown::use_pkgdown() sets one up): $($no_config -join ' ')" }

# the script that finds the stale caches of articles, on one package: its folder, its name and
# the options, such as @{ Clean = $true }. Returns its lines, which it writes in parts
# (Write-Host -NoNewline); its exit code is in $LASTEXITCODE
function Invoke-ArticleCaches([string]$dir, [string]$name, [hashtable]$options) {
  $text = -join (& (Join-Path $PSScriptRoot 'r_article_caches_stale_all.ps1') $dir $name @options *>&1 | ForEach-Object {
      if ($_.MessageData.NoNewLine) { "$_" } else { "$_`n" } })
  return $text.TrimEnd() -split "`n"
}

$failed = @(); $to_commit = @(); $example_errors = @(); $summary = @()
foreach ($dir in $dirs) {
  $label = Get-Relative $dir
  $name = Get-Field (Join-Path $dir 'DESCRIPTION') 'Package'
  $log = Join-Path $out (($label -replace '[\\/]', '_') + '.log')
  # the site's folder: destination in _pkgdown.yml, relative to the package, or docs
  $site = Get-PkgdownSite $dir
  Write-Host ''
  Write-Banner "$name  ($label -> $(Get-Relative $site))"
  $start = Get-Date

  # knitr uses the cache of a chunk again even when a function that the chunk calls has changed,
  # and the new site would show what its old code printed: the stale caches are deleted first,
  # and when one cannot be, nothing is built
  $output = @(Invoke-ArticleCaches $dir $name @{ Clean = $true; Yes = $true })
  $status = $LASTEXITCODE
  $deleted = @($output -cmatch '^  cache deleted: ' -replace '^.*/', '')
  if ($status -eq 0) {
    # pkgdown installs the package in a temporary library and builds in a new R process. R's
    # messages are read as UTF-8, for pkgdown's warning signs to come through
    $encoding = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try {
      # a blank line R writes to its errors comes as an error record, which Windows PowerShell
      # 5.1 would show as its type
      $output += @(& $rscript -e "pkgdown::build_site(commandArgs(TRUE)[1], preview = FALSE, examples = $examples)" $dir 2>&1 | ForEach-Object {
          if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } })
      $status = $LASTEXITCODE
    } finally {
      try { [Console]::OutputEncoding = $encoding } catch { }
    }
  }
  [IO.File]::WriteAllText($log, ($output -join [Environment]::NewLine) + [Environment]::NewLine)
  if ($status -eq 0) {
    $result = 'built'; $color = 'Green'
    # the caches now fit the code, and recording that tells the next build exactly which
    # functions changed since. Not when code was saved while the site was built: its articles may
    # show the code from before
    $code = Join-Path $dir 'R'
    $saved = @(Get-Item -LiteralPath $code -ErrorAction SilentlyContinue) +
      @(Get-ChildItem -LiteralPath $code -Recurse -ErrorAction SilentlyContinue) | Where-Object { $_.LastWriteTime -gt $start }
    if (-not $saved) {
      $recorded = Invoke-ArticleCaches $dir $name @{ Accept = $true }
      [IO.File]::AppendAllText($log, ($recorded -join [Environment]::NewLine) + [Environment]::NewLine)
    }
    # an example that fails does not stop pkgdown: the help page shows the error (class
    # r-err), so the pages written now are searched for one, also the ones of the development
    # version (docs\dev\reference)
    $broken = @()
    if (Test-Path -LiteralPath $site) {
      $broken = @(Get-ChildItem -LiteralPath $site -Recurse -File -Filter '*.html' |
        Where-Object { (Split-Path -Leaf $_.DirectoryName) -eq 'reference' -and $_.LastWriteTime -gt $start } |
        Where-Object { Select-String -LiteralPath $_.FullName -Pattern 'class="r-err' -SimpleMatch -Quiet } |
        ForEach-Object { $_.BaseName } | Sort-Object -Unique)
    }
    if ($broken.Count -gt 0) {
      $result = "built, examples fail in $(Format-Count $broken.Count 'page')"; $color = 'Yellow'
      $example_errors += "${label}: $($broken -join ' ')"
    }
    $changed = @(git -C $dir status --porcelain -- $site 2> $null).Count
    if ($changed -gt 0) {
      $top = git -C $dir rev-parse --show-toplevel 2> $null
      if ($top) { $to_commit += Split-Path -Leaf $top }
      $result = "$result, $(Format-Count $changed 'changed file')"
    }
    Write-Host "  $result" -ForegroundColor $color
    if ($deleted.Count -gt 0) { Write-Host "    stale article caches deleted first: $($deleted -join ' ')" }
    if ($broken.Count -gt 0) { Write-Host "    examples with errors: $($broken -join ' ')" -ForegroundColor Yellow }
    # pkgdown's warnings (lines starting with ! or a cross sign), such as missing alt-text or
    # topics missing from the reference index
    @($output) | Where-Object { $_ -cmatch '^(!|\u2716) ' } | Sort-Object -Unique |
      Select-Object -First 10 | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
  } else {
    $result = 'failed'
    $failed += "$name ($label)"
    Write-Host '  failed' -ForegroundColor Red -NoNewline
    Write-Host "; the end of ${log}:"
    @($output) | Select-Object -Last 15 | ForEach-Object { Write-Host "    $_" }
  }
  $summary += '{0,-32} {1,-10} {2}' -f $label, (Get-Duration $start), $result
}

Write-Host ''
Write-Banner 'Summary'
$summary | ForEach-Object { Write-Host "  $_" }
Write-Host ''
if ($failed.Count -gt 0) {
  Write-Host "Failed in $($failed.Count):" -ForegroundColor Red
  $failed | ForEach-Object { Write-Host "  $_" }
  Write-Host ''
}
if ($example_errors.Count -gt 0) {
  Write-Host 'Examples with errors (the help page shows the error):' -ForegroundColor Yellow
  $example_errors | ForEach-Object { Write-Host "  $_" }
  Write-Host ''
}
if ($to_commit.Count -gt 0) {
  Write-Host "Changed sites, to commit and push for GitHub Pages: $(($to_commit | Sort-Object -Unique) -join ' ')"
  if ($NoExamples) {
    Write-Host '  built with -NoExamples, so their help pages show no examples: build again without it before committing' -ForegroundColor Yellow
  }
  Write-Host ''
}
# nothing was done for the ones without a _pkgdown.yml and, with -Stale, the ones up to date
Write-Totals 'packages' ($dirs.Count - $failed.Count) $failed.Count ($no_config.Count + $current)
if ($failed.Count -gt 0) { exit 1 }
exit 0
