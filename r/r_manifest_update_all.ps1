# .SYNOPSIS
# Regenerates manifest.json, the file Posit Connect (Cloud) deploys a Shiny app from, in
# every app of Documents\GitHub that already has one, so that it lists the package versions
# installed now. It lists the apps and asks first. Files that git ignores (such as .Renviron)
# are left out of the manifest, and an app that uses a package not installed here fails, as
# the manifest would leave the package out. Each manifest that changed is committed on its own
# and pushed, only when that pushes nothing else: the branch must track a branch on GitHub and
# have no commits that are not pushed yet (they would go with it). A branch behind (such as
# after the commits of GitHub Actions) first catches up, fast-forward only. Other changes,
# staged or not, are left as they are.
#   r_manifest_update_all.ps1              all apps with a manifest.json
#   r_manifest_update_all.ps1 golemirt     only these apps (also a first manifest)
#   r_manifest_update_all.ps1 -Yes         without asking first
#   r_manifest_update_all.ps1 -NoPush      write them only, no commit or push
#   r_manifest_update_all.ps1 -Check       only checks the manifests: nothing is changed
# With -Check it says for each app whether its manifest lists every file the app needs, and
# only files that are on GitHub (the exit code is 1 if any does not):
#   missing        files git tracks in R\ and inst\, and app.R, DESCRIPTION and NAMESPACE,
#                  that the manifest does not list (and .rscignore does not leave out): the
#                  deployed app would not have them
#   not on GitHub  files the manifest lists that git does not track: a deploy from GitHub
#                  does not find them
#   deleted        files the manifest lists that no longer exist
# Another folder than Documents\GitHub: r_manifest_update_all.ps1 -Root ~\Projects
# Needs R and its rsconnect package, and git; -Check needs only git.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Apps,
  [string]$Root = $env:ROOT,
  [switch]$Yes,
  [switch]$NoPush,
  [switch]$Check
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option it does not take stops it here: PowerShell puts it with the names of the apps
foreach ($app in $Apps) {
  if ($app -like '-*') { Write-Host "Unknown option: $app (help: r_manifest_update_all.ps1 -?)"; exit 1 }
}

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
if (-not $Root) {
  $Root = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
  if (-not (Test-Path -LiteralPath $Root -PathType Container)) { $Root = Join-Path $HOME 'GitHub' }
}
$Root = $Root.Trim().Trim('"') -replace '^~', $HOME
# ask for the folder until one that exists is given (~ works, and the quotes of "Copy as path")
while (-not (Test-Path -LiteralPath $Root -PathType Container)) {
  Write-Host "Folder not found: $Root"
  # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
  try { $Root = Read-Host 'Folder with the repositories (empty to quit)' } catch { exit 1 }
  if (-not $Root) { exit 1 }
  $Root = $Root.Trim().Trim('"') -replace '^~', $HOME
}

# git tells which files it ignores, and whether a manifest changed
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Install-Program 'Git.Git' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host 'git is needed: winget install Git.Git'; exit 1
}

# -Check: whether each manifest lists what its app needs, for every app with a manifest.json or
# only the ones named. Ends the script with 1 when a manifest has a problem
function Test-Manifest([string[]]$only) {
  $problems = 0; $checked = 0
  foreach ($dir in Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name) {
    $manifest = Join-Path $dir.FullName 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifest)) { continue }
    if ($only.Count -gt 0 -and $dir.Name -notin $only) { continue }
    $checked++
    # the title once, above the first app: none when no app is found
    if ($checked -eq 1) { Write-Banner 'Apps' }
    $listed = @((Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json).files.PSObject.Properties.Name | Sort-Object)
    # what the app needs: tracked files of R/ and inst/, and the files at the top a golem app runs from
    $needed = @(git -C $dir.FullName ls-files -- R inst app.R DESCRIPTION NAMESPACE 2> $null)
    # .rscignore leaves files or folders out of a deploy on purpose (one name per line)
    $ignoreFile = Join-Path $dir.FullName '.rscignore'
    if (Test-Path -LiteralPath $ignoreFile) {
      foreach ($ignore in Get-Content -LiteralPath $ignoreFile) {
        $ignore = $ignore.Trim()
        if ($ignore) { $needed = @($needed | Where-Object { $_ -ne $ignore -and -not $_.StartsWith("$ignore/") }) }
      }
    }
    $tracked = @(git -C $dir.FullName ls-files 2> $null)
    $missing = @($needed | Where-Object { $_ -cnotin $listed } | Sort-Object)
    $deleted = @($listed | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir.FullName $_)) })
    # a deleted file is also untracked: say it once
    $untracked = @($listed | Where-Object { $_ -cnotin $tracked -and $_ -cnotin $deleted })

    if ($missing.Count + $untracked.Count + $deleted.Count -eq 0) {
      Write-Host ('{0,-24} ' -f $dir.Name) -NoNewline
      Write-Host 'ok' -ForegroundColor Green -NoNewline
      Write-Host " ($($listed.Count) files)"
      continue
    }
    $problems++
    Write-Host ('{0,-24} ' -f $dir.Name) -NoNewline
    Write-Host 'problem' -ForegroundColor Red
    foreach ($f in $missing) { Write-Host '    missing        ' -ForegroundColor Red -NoNewline; Write-Host $f }
    foreach ($f in $untracked) { Write-Host '    not on GitHub  ' -ForegroundColor Yellow -NoNewline; Write-Host $f }
    foreach ($f in $deleted) { Write-Host '    deleted        ' -ForegroundColor Yellow -NoNewline; Write-Host $f }
  }

  Write-Host ''
  Write-Banner 'Summary'
  if ($checked -eq 0) {
    if ($only.Count -gt 0) { Write-Host "No apps with a manifest.json named $($only -join ' ') in $Root" } else { Write-Host "No apps with a manifest.json in $Root" }
    exit 1
  } elseif ($problems -eq 0) {
    Write-Host "All $checked manifest(s) list what their app needs" -ForegroundColor Green
  } else {
    Write-Host "$problems of $checked manifest(s) need attention: r_manifest_update_all.ps1 <app> writes one anew"
    exit 1
  }
}
if ($Check) { Test-Manifest $Apps; exit 0 }

# R is needed, so without it it stops
$rscript = Find-Rscript
if (-not $rscript) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'Rscript', '(runs R)', 'RProject.R')
  Install-Program 'RProject.R'
  $rscript = Find-Rscript
  if (-not $rscript) {
    Write-Host 'Install it from https://cran.r-project.org/ or with: winget install RProject.R'; exit 1
  }
}
& $rscript -e "quit(status = !requireNamespace('rsconnect', quietly = TRUE))" 2> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host 'The R package rsconnect is not installed; installing it into your R library ...'
  & $rscript -e "lib <- Sys.getenv('R_LIBS_USER'); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages('rsconnect', lib = lib, repos = 'https://cloud.r-project.org')"
  if ($LASTEXITCODE -ne 0) { exit 1 }
}

# the apps: the ones named, or every folder with both app.R and manifest.json
$not_deployed = @()
if (-not $Apps) {
  $Apps = @()
  foreach ($dir in Get-ChildItem -LiteralPath $Root -Directory) {
    if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName 'app.R'))) { continue }
    if (Test-Path -LiteralPath (Join-Path $dir.FullName 'manifest.json')) {
      $Apps += $dir.Name
    } else {
      $not_deployed += $dir.Name
    }
  }
}

# what is rewritten, and the question before anything is
if ($Apps.Count -gt 0 -and -not $Yes) {
  Write-Host "manifest.json is written anew in: $($Apps -join ' ')"
  if (-not $NoPush) { Write-Host 'and each one that changes is committed and pushed (manifest.json only)' }
  if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to write them'; exit 1 }
  if (-not (Test-Yes 'Write them?')) { Write-Host 'Nothing was changed'; exit 0 }
}

# the files of the app as rsconnect lists them, without the ones git ignores (such as
# .Renviron, which would be deployed with its secrets); and a stop when a package they use is
# not installed, which writeManifest would quietly leave out. Only single quotes in the R
# code, as Windows PowerShell 5.1 drops the double quotes of an argument
$manifestCode = @(
  "files <- rsconnect::listDeploymentFiles('.')"
  "git <- suppressWarnings(system2('git', c('ls-files', '-co', '--exclude-standard'), stdout = TRUE, stderr = FALSE))"
  "if (is.null(attr(git, 'status'))) files <- intersect(files, git)"
  "used <- unique(renv::dependencies(files, quiet = TRUE, progress = FALSE)`$Package)"
  "missing <- setdiff(used, rownames(installed.packages()))"
  "if (length(missing)) stop('not installed here, so the manifest would leave them out: ', toString(missing), call. = FALSE)"
  "rsconnect::writeManifest(appDir = '.', appFiles = files, appPrimaryDoc = 'app.R')"
) -join '; '

# commits manifest.json alone and pushes it, when that pushes nothing else; says why not
# otherwise. The manifest stays written either way
function Push-Manifest([string]$dir) {
  # without --short, which gives heads/main when a tag is named main too
  $branch = git -C $dir symbolic-ref -q HEAD 2> $null
  if ($LASTEXITCODE -ne 0 -or -not $branch) { Write-Host '    not pushed: not on a branch'; return $false }
  $branch = $branch -creplace '^refs/heads/', ''
  $remote = git -C $dir config "branch.$branch.remote"
  $merge = git -C $dir config "branch.$branch.merge"
  if (-not $remote -or -not $merge) { Write-Host "    not pushed: $branch does not track a branch on GitHub"; return $false }
  $null = git -C $dir fetch -q $remote
  if ($LASTEXITCODE -ne 0) { Write-Host "    not pushed: could not reach $remote"; return $false }
  $ahead, $behind = [int[]]((git -C $dir rev-list --left-right --count 'HEAD...@{u}') -split '\s+')
  if ($ahead -gt 0) { Write-Host "    not pushed: $branch has $ahead commit(s) not pushed yet, which would go with it"; return $false }
  # the commits of GitHub Actions (or of another computer) first
  if ($behind -gt 0) {
    git -C $dir merge -q --ff-only '@{u}' *> $null
    if ($LASTEXITCODE -ne 0) {
      Write-Host "    not pushed: $branch is $behind commit(s) behind GitHub and could not catch up (changes here in the way)"; return $false
    }
  }
  git -C $dir ls-files --error-unmatch manifest.json *> $null
  $tracked = $LASTEXITCODE -eq 0
  git -C $dir diff --quiet HEAD -- manifest.json *> $null
  if ($tracked -and $LASTEXITCODE -eq 0) { Write-Host '    already on GitHub'; return $true }
  # with the path, the commit takes manifest.json only, whatever else is staged
  git -C $dir add -- manifest.json *> $null
  if ($LASTEXITCODE -eq 0) { git -C $dir commit -q -m 'Update manifest.json' -- manifest.json *> $null }
  if ($LASTEXITCODE -ne 0) { Write-Host '    not pushed: the commit failed'; return $false }
  $null = git -C $dir push -q $remote "HEAD:$merge"
  if ($LASTEXITCODE -ne 0) { Write-Host "    committed, but the push failed: git -C $dir push"; return $false }
  Write-Host '    committed and pushed'
  return $true
}

$updated = @(); $unchanged = @(); $failed = @(); $not_pushed = @()

foreach ($name in $Apps) {
  $dir = Join-Path $Root $name
  Write-Host ''
  Write-Banner $name
  if (-not (Test-Path -LiteralPath (Join-Path $dir 'app.R'))) {
    Write-Host '    no app.R, skipped'
    $failed += "${name}: no app.R"
    continue
  }
  Push-Location -LiteralPath $dir
  $output = & $rscript -e $manifestCode 2>&1
  $status = $LASTEXITCODE
  Pop-Location
  if ($status -eq 0) {
    git -C $dir ls-files --error-unmatch manifest.json *> $null
    $tracked = $LASTEXITCODE -eq 0
    # against the last commit, so that a manifest written before and not committed counts too
    git -C $dir diff --quiet HEAD -- manifest.json *> $null
    if ($tracked -and $LASTEXITCODE -eq 0) {
      Write-Host '    unchanged'
      $unchanged += $name
    } else {
      Write-Host '    updated'
      $updated += $name
      if (-not $NoPush -and -not (Push-Manifest $dir)) { $not_pushed += $name }
    }
  } else {
    # the end of R's message says what went wrong (usually a missing package)
    $output | Select-Object -Last 8 | ForEach-Object { Write-Host "    $_" }
    $failed += $name
  }
}

Write-Host ''
Write-Banner 'Summary'
if ($updated.Count -gt 0) { Write-Host 'Updated:'; $updated | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
if ($not_deployed.Count -gt 0) {
  Write-Host 'Apps without a manifest.json, not touched (to make one: r_manifest_update_all.ps1 NAME):'
  $not_deployed | ForEach-Object { Write-Host "  $_" }
  Write-Host ''
}
if ($NoPush -and $updated.Count -gt 0) {
  Write-Host 'Commit and push each updated manifest.json for Posit Connect to use it.'
  Write-Host ''
} elseif ($not_pushed.Count -gt 0) {
  Write-Host 'Updated but not pushed (the reason is above), to commit and push yourself:'
  $not_pushed | ForEach-Object { Write-Host "  $_" }
  Write-Host ''
}
if ($failed.Count -gt 0) { Write-Host 'Failed:'; $failed | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
# an app failed, too, when its manifest could not be pushed; nothing was done for the ones whose
# manifest did not change or that have none
$bad = $failed.Count + $not_pushed.Count
Write-Totals 'apps' ($updated.Count - $not_pushed.Count) $bad ($unchanged.Count + $not_deployed.Count)
if ($bad -gt 0) { exit 1 }
# without it the exit code would be that of the last git command (git diff --quiet: 1 when
# a manifest changed), which a script that runs this one, such as r_prepare_all.ps1, reads
exit 0
