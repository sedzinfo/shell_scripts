# .SYNOPSIS
# Finds the pkgdown websites that are out of date: for every R package in Documents\GitHub (or
# the folder given) with a _pkgdown.yml, it compares the site (last_built in docs\pkgdown.yml,
# or the last commit of docs\ when later, as a lazy build does not rewrite last_built) with
# the last change to what the site shows: R\, man\, README.md,
# DESCRIPTION, NEWS.md, _pkgdown.yml, pkgdown\ and vignettes\. Nothing is changed.
#   r_pkgdown_stale_all.ps1 [folder] [package ...]   every package, or only the ones named
# When the built site is committed, the commits after the one that brought it count (what was
# committed with it, or before, is in it); when it is built but not committed, the commits
# after it was built. Uncommitted files count by their date. Each site is:
#   up to date      nothing changed since
#   stale           changed since: the files changed are listed
#   never built     no docs\pkgdown.yml
#   not pushed      built, but the site has uncommitted changes: GitHub shows the old one
# A site whose folder git ignores, and that a workflow builds and publishes (one that runs
# pkgdown, such as pkgdown.yaml), is what the latest successful run of that workflow on the
# default branch built, not the preview here: it is compared with the commit that run built,
# and every uncommitted change counts. Its latest run is shown when it failed (which counts
# too) or still runs. Such a site can also be:
#   behind          GitHub built a commit that this branch does not have: git pull
#   unknown         GitHub could not be asked
# A private repository needs a token: $env:GITHUB_TOKEN, or the GitHub CLI's when it is
# logged in (gh auth login).
# r_pkgdown_all.ps1 <package> (or r_prepare_all.ps1 <package> -Only pkgdown) builds it again.
# The folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a package.
# The exit code is 1 if any site is stale, never built, not pushed, behind or unknown, or the
# latest run of its workflow failed.

# PSScriptAnalyzer takes the 2> $null of git in an if for a > meant as "greater than"
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSPossibleIncorrectUsageOfRedirectionOperator', '')]
param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: r_pkgdown_stale_all.ps1 -?)"; exit 1 }
  $path = $arg.Trim().Trim('"') -replace '^~', $HOME
  if (-not $Root -and ($arg -match '[\\/]|^[A-Za-z]:' -or $arg -in '~', '.', '..')) { $Root = $path } else { $only += $arg }
}
if (-not $Root) {
  $Root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $Root -PathType Container)) { $Root = Join-Path $HOME 'GitHub' }
}
while (-not (Test-Path -LiteralPath $Root -PathType Container)) {
  Write-Host "Folder not found: $Root"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Root = Read-Host 'Folder with the repositories (empty to quit)' } catch { exit 1 }
  if (-not $Root) { exit 1 }
  $Root = $Root.Trim().Trim('"') -replace '^~', $HOME
}
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\', '/')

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

# Windows PowerShell 5.1 does not use TLS 1.2, which GitHub needs, unless told
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
# no progress bar for each answer, which slows Windows PowerShell down
$ProgressPreference = 'SilentlyContinue'

# GitHub is asked only for such a site: the token is read the first time
$script:headers = $null; $script:token = $null
function Initialize-GitHub {
  if ($script:headers) { return }
  # the token: GITHUB_TOKEN, else the GitHub CLI's when it is logged in
  $script:token = $env:GITHUB_TOKEN
  if (-not $script:token -and (Get-Command gh -ErrorAction SilentlyContinue)) {
    $script:token = (gh auth token 2> $null)
  }
  $script:headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
  if ($script:token) { $script:headers.Authorization = "Bearer $($script:token)" }
}

# asks GitHub for https://api.github.com/<path>. Returns the answer, with $script:status 200;
# or $null, with $script:status 404 when GitHub has no such thing, otherwise -1 and the
# reason in $script:apiError. After a token GitHub refuses, or its limit of requests, the
# questions that follow are not asked. A fault of GitHub's (500 and up) is tried again twice.
# GitHub redirects the old name of a renamed repository to the new one. PowerShell itself
# would follow without the token (curl keeps it), and a private repository then seemed not
# to exist; so the redirect is followed here, with the token
$script:apiError = $null; $script:apiStop = $false; $script:status = 0
function Get-GitHub([string]$path) {
  $script:status = -1
  if ($script:apiStop) { return $null }
  $uri = "https://api.github.com/$path"; $moves = 0
  for ($try = 1; $try -le 3; $try++) {
    $moved = ''
    try {
      $answer = Invoke-RestMethod -Uri $uri -Headers $script:headers -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 0 -ErrorAction SilentlyContinue
      # Windows PowerShell 5.1 returns GitHub's answer to the redirect (with an error, hidden
      # here), whose url is the new address
      if ("$($answer.message)" -eq 'Moved Permanently' -and $answer.url) {
        $moved = "$($answer.url)"
      } else {
        $script:status = 200
        return $answer
      }
    } catch {
      $code = 0
      if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
      # PowerShell 7 stops at the redirect, with the new address in Location
      if ($code -in 301, 302, 307, 308) { $moved = "$($_.Exception.Response.Headers.Location)" }
      if (-not $moved) {
        $message = "$($_.ErrorDetails.Message)"
        if ($code -eq 404) { $script:status = 404; return $null }
        if ($code -eq 401) {
          $script:apiError = 'GitHub did not accept the token ($env:GITHUB_TOKEN, or the GitHub CLI''s: gh auth login)'
          $script:apiStop = $true; return $null
        }
        if ($code -in 403, 429 -and $message -match 'rate limit') {
          $script:apiError = "GitHub's limit of requests an hour was reached"
          if (-not $script:token) { $script:apiError += ' (60 without a token: gh auth login, or $env:GITHUB_TOKEN)' }
          $script:apiStop = $true; return $null
        }
        if ($code -ne 0 -and $code -lt 500) { $script:apiError = "GitHub answered $code"; return $null }
        if ($try -eq 3) {
          $script:apiError = if ($code) { "GitHub answered $code" } else { 'GitHub could not be reached' }
          return $null
        }
        Start-Sleep -Seconds 3
      }
    }
    # the same question at the new address; a redirect is not a failed try
    if ($moved) {
      if (++$moves -gt 5) { $script:apiError = 'GitHub redirected the question too often'; return $null }
      $uri = $moved; $try--
    }
  }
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
  Initialize-GitHub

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

$sources = 'R', 'man', 'README.md', 'DESCRIPTION', 'NEWS.md', '_pkgdown.yml', 'pkgdown', 'vignettes'
$skip = '^(\.git|renv|venv|\.venv|node_modules|docs|.*\.Rcheck)$'
$ymls = Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter _pkgdown.yml -File -ErrorAction SilentlyContinue |
  Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skip }) } |
  Sort-Object FullName

# $rebuild: a site built here needs attention, which r_pkgdown_all.ps1 builds again
$attention = 0; $checked = 0; $rebuild = $false
foreach ($yml in $ymls) {
  $dir = $yml.DirectoryName; $label = Get-Relative $dir
  $description = Join-Path $dir 'DESCRIPTION'
  if (-not (Test-Path -LiteralPath $description)) { continue }
  # the lines read from files go on through ForEach-Object, so that a file without the
  # line gives nothing, not "Cannot index into a null array"
  $name = Select-String -LiteralPath $description -Pattern '^Package:\s*(\S+)' | Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value }
  if (-not $name) { continue }
  if ($only.Count -gt 0 -and -not ($only | Where-Object { $_ -ceq $name -or $_ -ceq (Split-Path -Leaf $dir) })) { continue }
  $checked++
  # the folder the site is built into: destination in _pkgdown.yml, or docs
  $dest = Select-String -LiteralPath $yml.FullName -Pattern '^destination:\s*["'']?([^"''#\s]+)' | Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value }
  if (-not $dest) { $dest = 'docs' }
  # a site that git ignores and a workflow publishes: what GitHub built, not the preview here
  $workflow = Get-PkgdownWorkflow $dir $dest
  $notes = @(); $failed = $false; $running = $false; $actions = ''
  if ($workflow) {
    $site = Get-GitHubSite $dir $label $workflow
    if (-not $site) { $attention++; continue }
    $built = $site.Built; $siteCommit = $site.Commit; $notes = $site.Notes
    $failed = $site.Failed; $running = $site.Running; $actions = $site.Actions
    $builtEpoch = [DateTimeOffset]::new($built, [TimeSpan]::Zero).ToUnixTimeSeconds()
  } else {
    $siteYml = Join-Path (Join-Path $dir $dest) 'pkgdown.yml'
    $builtLine = if (Test-Path -LiteralPath $siteYml) { Select-String -LiteralPath $siteYml -Pattern '^last_built:\s*(\S+)' | Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value } }
    if (-not $builtLine) {
      Write-Host ('{0,-28} ' -f $label) -NoNewline; Write-Host 'never built' -ForegroundColor Red -NoNewline; Write-Host " (no $dest/pkgdown.yml)"
      $attention++; $rebuild = $true; continue
    }
    $built = [datetime]::Parse($builtLine, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
    $builtEpoch = [DateTimeOffset]::new($built, [TimeSpan]::Zero).ToUnixTimeSeconds()

    # a lazy build (build_site(lazy = TRUE)) does not rewrite last_built: the site is as new as
    # the last commit of anything in it, or, built but not committed, its newest file
    # A site that git ignores (one that GitHub Actions builds and publishes) has no commit, as
    # its folder has no file in git, only the commit that took it out of git, if any
    $siteCommit = $null
    if (-not (git -C $dir status --porcelain -- $dest 2> $null) -and (git -C $dir ls-files -- $dest 2> $null | Select-Object -First 1)) {
      $siteCommit = git -C $dir log -1 --format=%H -- $dest 2> $null
      $t = git -C $dir log -1 --format=%ct -- $dest 2> $null
      if ($t -and [long]$t -gt $builtEpoch) { $builtEpoch = [long]$t; $built = [DateTimeOffset]::FromUnixTimeSeconds($builtEpoch).UtcDateTime }
    } else {
      foreach ($f in @(git -C $dir status --porcelain --untracked-files=all -- $dest 2> $null)) {
        $item = Get-Item -LiteralPath (Join-Path $dir $f.Substring(3)) -Force -ErrorAction SilentlyContinue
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
    $item = Get-Item -LiteralPath (Join-Path $dir $file) -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    $t = $item.LastWriteTimeUtc
    # GitHub builds only what is committed: there every uncommitted change counts
    if ($workflow -or $t -gt $built) { $changed += "$file (uncommitted)" }
    if ($t -gt $latest) { $latest = $t }
  }
  $changed = @($changed | Where-Object { $_ } | Sort-Object -Unique)
  $unpushed = @(git -C $dir status --porcelain -- $dest 2> $null).Count

  $on = if ($workflow) { ' on GitHub' } else { '' }

  Write-Host ('{0,-28} ' -f $label) -NoNewline
  if ($changed.Count -gt 0) {
    Write-Host 'stale' -ForegroundColor Red -NoNewline
    Write-Host ": built $(Format-Time $built)$on, $($changed.Count) file(s) changed since, the last $(Format-Time $latest)"
    $changed | Select-Object -First 8 | ForEach-Object { Write-Host "    $_" }
    if ($changed.Count -gt 8) { Write-Host "    ... and $($changed.Count - 8) more" }
    # what brings a site that GitHub builds up to date (unless it is being built)
    if (-not $workflow) {
      $rebuild = $true
    } elseif (-not $running) {
      if ($changed -like '* (uncommitted)') {
        Write-Host "    commit and push: $($workflow.Name) builds the site on GitHub"
      } elseif ((git -C $dir rev-list --count '@{upstream}..HEAD' 2> $null) -ne '0') {
        Write-Host "    push: $($workflow.Name) builds the site on GitHub"
      } else {
        Write-Host "    $($workflow.Name) has not built the latest commit: Run workflow on $actions"
      }
    }
    $attention++
  } elseif ($unpushed -gt 0) {
    Write-Host 'not pushed' -ForegroundColor Yellow -NoNewline
    Write-Host ": built $(Format-Time $built), $unpushed file(s) of $dest/ not committed"
    $attention++; $rebuild = $true
  } else {
    Write-Host 'up to date' -ForegroundColor Green -NoNewline
    Write-Host " (built $(Format-Time $built)$on)"
    # a failed latest run counts, even when the site is up to date
    if ($failed) { $attention++ }
  }
  Write-Note $notes
}

Write-Host ''
if ($checked -eq 0) {
  Write-Host "No packages with a _pkgdown.yml in $Root"; exit 1
} elseif ($attention -eq 0) {
  Write-Host "All $checked site(s) are up to date" -ForegroundColor Green
} else {
  if ($rebuild) {
    Write-Host "$attention of $checked site(s) need attention: r_pkgdown_all.ps1 <package> builds a site again, then commit and push it"
  } else {
    Write-Host "$attention of $checked site(s) need attention: see above"
  }
  exit 1
}
exit 0
