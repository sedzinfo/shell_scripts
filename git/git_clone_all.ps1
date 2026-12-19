# .SYNOPSIS
# Clones every repository of a GitHub user into Documents\GitHub (or the folder given).
# Repositories that are already there are skipped, so it is safe to run again.
#   git_clone_all.ps1 [folder] [user] [-Ssh]
# It clones over HTTPS, which git logs in to through the Git Credential Manager, as GitHub
# Desktop does; with -Ssh it clones over SSH, with the SSH key of this computer.
# Private repositories are included only if a token of that user is set, for that run only:
#   $env:GITHUB_TOKEN = 'ghp_...'; .\git_clone_all.ps1; Remove-Item Env:GITHUB_TOKEN

param(
  [string]$Folder,
  [string]$User = 'sedzinfo',
  [switch]$Ssh
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option or argument it does not take stops it here, before anything is done: PowerShell
# itself puts an unknown -h in $args and goes on, and takes --help as the folder (or user)
foreach ($arg in @($Folder, $User) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_clone_all.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "Unknown argument: $($args[0]) (help: git_clone_all.ps1 -?)"; exit 1 }

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
$Folder = Request-Folder $Folder 'Folder to clone into'

# git is needed, so without it it stops
Install-Missing 'git:Git.Git:clones the repositories'
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { exit 1 }

# the list of repositories, 100 per page: with a token of that user, public and private;
# otherwise public only (a token of someone else still raises the limit of requests)
$path = "users/$([uri]::EscapeDataString($User))/repos?type=owner"
$token = Get-GitHubToken
$scope = 'public only: no token ($env:GITHUB_TOKEN or gh auth login for private ones)'
if ($token) {
  $owner = (Get-GitHub 'user').login
  if ($script:status -ne 200) { Write-Host $script:apiError; exit 1 }
  if ($owner -eq $User) {
    $path = 'user/repos?affiliation=owner'
    $scope = 'public and private'
  } else {
    $scope = "public only: the token is $owner's, not $User's"
  }
}

$repos = @()
$page = 1
while ($true) {
  $response = Get-GitHub "$path&per_page=100&page=$page"
  if ($script:status -eq 404) { Write-Host "GitHub user or organization not found: $User"; exit 1 }
  if ($script:status -ne 200) { Write-Host $script:apiError; exit 1 }
  # piped, so that the list is taken apart the same way in every PowerShell version
  $batch = @($response | ForEach-Object { $_ } | Where-Object { $null -ne $_ })
  if ($batch.Count -eq 0) { break }
  $repos += $batch
  $page++
}
Write-Host "Found $(if ($repos.Count -eq 1) { '1 repository' } else { '{0} repositories' -f $repos.Count }) of $User ($scope)"

$cloned = @(); $skipped = @(); $failed = @()

foreach ($repo in $repos) {
  $name = $repo.name
  if (Test-Path -LiteralPath (Join-Path $Folder $name)) {
    $skipped += $name
    continue
  }
  Write-Host ''
  Write-Banner $name
  $address = if ($Ssh) { $repo.ssh_url } else { $repo.clone_url }
  git clone $address (Join-Path $Folder $name)
  if ($LASTEXITCODE -eq 0) { $cloned += $name } else { $failed += $name }
}

Write-Host ''
Write-Banner 'Summary'
if ($cloned.Count -gt 0) { Write-Host 'Cloned:'; $cloned | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
if ($failed.Count -gt 0) { Write-Host 'Failed:'; $failed | ForEach-Object { Write-Host "  $_" }; Write-Host '' }
# nothing was done for the ones that are already there
Write-Totals 'repositories' $cloned.Count $failed.Count $skipped.Count
if ($failed.Count -gt 0) { exit 1 }
