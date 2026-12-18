# .SYNOPSIS
# GitHub Actions of every repository of one or more GitHub users or organizations:
# the latest run of each workflow, problems first (failed, canceled, timed out),
# then the ones still running, then the ones that passed, and at the end the list
# of repositories with a problem. Archived repositories are left out.
#   git_actions_all.ps1                       the repositories of sedzinfo
#   git_actions_all.ps1 sedzinfo myorg        these users and organizations
#   git_actions_all.ps1 -Problems             only the problems and the runs still running
# Private repositories (and an organization's) are included only with a token:
#   $env:GITHUB_TOKEN = 'ghp_...'; .\git_actions_all.ps1; Remove-Item Env:GITHUB_TOKEN
# Without GITHUB_TOKEN, the token of the GitHub CLI (gh auth token) is used when
# it is logged in. Without any token GitHub allows 60 requests an hour, one per
# repository. Exits 1 when a latest run has a problem, or when the runs of a
# repository could not be read, so it can run from the Task Scheduler.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Owners,
  [switch]$Problems
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

$names = @()
foreach ($arg in $Owners) {
  if ($arg -eq '--problems') { $Problems = $true; continue }
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_actions_all.ps1 -?)"; exit 2 }
  $names += $arg
}
if ($names.Count -eq 0) { $names = @('sedzinfo') }

Write-Banner 'Repositories'
$token = Get-GitHubToken
$me = ''
if ($token) {
  $me = (Get-GitHub 'user').login
  if ($script:status -ne 200) { Write-Host $script:apiError; exit 1 }
} else {
  Write-Host 'No token ($env:GITHUB_TOKEN or gh auth login): public repositories only, 60 requests an hour'
}

# why the last question to GitHub has no answer
function Get-Reason { if ($script:status -eq 404) { 'not found' } else { $script:apiError } }

# every page of a list from GitHub, as one list; $null when GitHub could not be asked
function Get-All([string]$path) {
  $sep = if ($path -match '\?') { '&' } else { '?' }
  $all = @(); $page = 1
  while ($true) {
    $response = Get-GitHub "$path${sep}per_page=100&page=$page"
    if ($script:status -ne 200) { return $null }
    # piped, so that the list is taken apart the same way in every PowerShell version
    $batch = @($response | ForEach-Object { $_ } | Where-Object { $null -ne $_ })
    if ($batch.Count -eq 0) { break }
    $all += $batch
    if ($batch.Count -lt 100) { break }
    $page++
  }
  return , $all
}

# the start of a text, at most $length characters
function Limit-Text([string]$text, [int]$length) {
  if ($text.Length -gt $length) { return $text.Substring(0, $length) }
  return $text
}

# the day of a run, as GitHub gives it (UTC): Windows PowerShell 5.1 gives the time as
# text, PowerShell 7 as a date
function Get-Day($value) {
  if ($value -is [datetime]) {
    $t = if ($value.Kind -eq [DateTimeKind]::Local) { $value.ToUniversalTime() } else { $value }
    return $t.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
  }
  return Limit-Text "$value" 10
}

# the repositories of each owner: with a token, the private ones too (the owner's own
# token, or a member's for an organization)
$repos = @()
foreach ($owner in $names) {
  $name = [uri]::EscapeDataString($owner)
  $kind = (Get-GitHub "users/$name").type
  if ($script:status -eq 404) { Write-Host "GitHub user or organization not found: $owner"; exit 1 }
  if ($script:status -ne 200) { Write-Host $script:apiError; exit 1 }
  if ($kind -eq 'Organization') {
    $path = "orgs/$name/repos?type=all"
  } elseif ($me -and $me -eq $owner) {
    $path = 'user/repos?affiliation=owner'
  } else {
    $path = "users/$name/repos?type=owner"
  }
  $list = Get-All $path
  if ($null -eq $list) { Write-Host "Could not list the repositories of ${owner}: $(Get-Reason)"; exit 1 }
  $repos += @($list | Where-Object { -not $_.archived } | ForEach-Object { $_.full_name } | Sort-Object)
}
Write-Host "Checking $(if ($repos.Count -eq 1) { '1 repository' } else { '{0} repositories' -f $repos.Count }) of $($names -join ' ')"
Write-Host ''

# the latest run of each workflow of each repository (the last 100 runs are enough
# to find every active workflow), told apart by the workflow file, since Dependabot
# and Copilot give every run a name of its own. Rank: 1 problem, 2 running, 3 passed
$lines = @(); $noActions = @(); $unreadable = @()
foreach ($repo in $repos) {
  $response = Get-GitHub "repos/$repo/actions/runs?per_page=100"
  if ($script:status -ne 200) { $unreadable += "${repo}: $(Get-Reason)"; continue }
  $runs = @($response.workflow_runs | Where-Object { $null -ne $_ })
  if ($runs.Count -eq 0) { $noActions += $repo; continue }
  foreach ($group in ($runs | Group-Object path)) {
    $run = $group.Group | Sort-Object created_at -Descending | Select-Object -First 1
    $result = if ($run.conclusion) { [string]$run.conclusion } else { [string]$run.status }
    $rank = if ($result -in 'success', 'skipped', 'neutral') { 3 } elseif (-not $run.conclusion) { 2 } else { 1 }
    $lines += [pscustomobject]@{
      Rank = $rank; Result = $result; Repo = $repo; Workflow = (Limit-Text $run.name 30)
      Branch = (Limit-Text "$($run.head_branch)" 16); Date = (Get-Day $run.created_at); Link = $run.html_url
    }
  }
}

# problems first, then running, then passed; inside each, by repository
$lines = @($lines | Sort-Object Rank, Repo, Workflow)
$failedRepos = @()
foreach ($line in $lines) {
  if ($line.Rank -eq 1) { $failedRepos += $line.Repo }
  if ($Problems -and $line.Rank -eq 3) { continue }
  Write-Host ('{0,-12} {1,-40} {2,-30} {3,-16} {4}  {5}' -f $line.Result, $line.Repo, $line.Workflow, $line.Branch, $line.Date, $line.Link)
}
if ($lines.Count -eq 0) { Write-Host 'No workflow runs found' }

$failedRepos = @($failedRepos | Sort-Object -Unique)
Write-Host ''
Write-Banner 'Summary'
Write-Host "Repositories with Actions: $($repos.Count - $noActions.Count - $unreadable.Count), without: $($noActions.Count)"
if ($unreadable.Count -gt 0) {
  Write-Host "Could not read the runs of ($($unreadable.Count)):"
  $unreadable | ForEach-Object { Write-Host "  $_" }
}
if ($failedRepos.Count -gt 0) {
  Write-Host "With a problem ($($failedRepos.Count)):"
  $failedRepos | ForEach-Object { Write-Host "  $_" }
}
# a repository whose runs could not be read may have a problem too
if ($unreadable.Count -gt 0 -or $failedRepos.Count -gt 0) { exit 1 }
Write-Host 'No problems'
exit 0
