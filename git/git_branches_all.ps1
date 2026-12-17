# .SYNOPSIS
# Lists the local branches of every git repository in Documents\GitHub (or the folder given),
# except the current one and the long-lived ones (the default branch, develop, main, master and
# staging), with the date of their last commit and their state:
#   - merged: all their commits are in origin's default branch, or in origin/develop,
#     origin/main, origin/master or origin/staging; it says into which
#   - upstream gone: the branch was deleted on GitHub, often after a pull request was merged
#   - on GitHub: not merged, but all their commits are on origin
#   - only here: some commits are not on GitHub, on no branch of origin (it says how many)
#   - in worktree: checked out in another worktree (git cannot delete those)
# The ones that can go come first, the oldest first within each state. Nothing is changed; the
# remote branches are fetched first (and the ones deleted on GitHub pruned from the local copy
# of origin, so that "upstream gone" shows), add -NoFetch to skip that.
#   git_branches_all.ps1 [folder] [repository ...]   every repository, or only the ones named
#   git_branches_all.ps1 -DeleteMerged               deletes the local branches that are merged
#   git_branches_all.ps1 -Yes                        with -DeleteMerged, without asking
#   git_branches_all.ps1 -NoFetch                    without fetching, e.g. without internet
# -DeleteMerged lists them, asks, and then deletes only the merged ones: their commits are safe
# on GitHub, and each is shown with the commit it was on, to bring it back with
# git branch name commit. Nothing on GitHub is deleted, and neither is the current branch, a
# branch in a worktree, or a branch whose commits are not all on GitHub. A branch merged on
# GitHub with Squash and merge or Rebase and merge does not show as merged, as its commits are
# not in the target: it shows as upstream gone, or on GitHub. A branch that has no commits of
# its own yet (the same commit as the target) is merged too. Nothing is deleted in a
# repository that could not be fetched, and with -NoFetch the comparison is with the last
# fetch. The exit code is 1 if a branch could not be deleted.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [switch]$DeleteMerged,
  [switch]$Yes,
  [switch]$NoFetch
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a
# repository, as a repository's name may also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: git_branches_all.ps1 -?)"; exit 1 }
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
  # without a terminal nothing can be asked (and with -NonInteractive Read-Host fails)
  if ([Console]::IsInputRedirected) { exit 1 }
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

# a number of branches, in the plural unless 1 (Format-Count does not know words that end in ch)
function Format-Branches([int]$n, [string]$kind) {
  $words = if ($kind) { "$kind " } else { '' }
  if ($n -eq 1) { return "1 ${words}branch" }
  return "$n ${words}branches"
}

# git writes names in UTF-8; they are read as such, so that a branch with Greek letters comes
# through. The console's setting is put back at the end
$encoding = [Console]::OutputEncoding
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

try {
  # the repositories; a folder that is another worktree of one of them is left out (they share
  # their branches, so the same ones would be listed, and deleted, twice), and the folder that
  # holds the repository itself comes before one that holds only a worktree of it
  # a folder that is itself a repository (such as /var/www/html) is the only one; the names are
  # in byte order and case matters, as in the .sh (so sedzinfo comes before sedzinfo.github.io)
  $ordinal = [StringComparer]::Ordinal
  if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
    $found = @(Get-Item -LiteralPath $Root)
  } else {
    $found = @(Get-ChildItem -LiteralPath $Root -Directory |
      Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.git') })
  }
  $found = @($found | Where-Object { $only.Count -eq 0 -or $only -ccontains $_.Name })
  $sortKeys = @($found | ForEach-Object { $_.Name })
  $candidates = @($found)
  if ($candidates.Count -gt 1) { [Array]::Sort($sortKeys, $candidates, $ordinal) }
  if ($candidates.Count -eq 0) {
    if ($only.Count -gt 0) { Write-Host "No git repositories named $($only -join ' ') in $Root" } else { Write-Host "No git repositories in $Root" }
    exit 1
  }
  $seen = [Collections.Generic.HashSet[string]]::new($ordinal); $repositories = @()
  foreach ($kind in 'Container', 'Leaf') {
    foreach ($candidate in $candidates) {
      if (-not (Test-Path -LiteralPath (Join-Path $candidate.FullName '.git') -PathType $kind)) { continue }
      # the common git folder as git itself writes it: symbolic links resolved, as pwd -P does
      $common = "$(git -C $candidate.FullName rev-parse --path-format=absolute --git-common-dir 2> $null)".TrimEnd('\', '/')
      if (-not $common) { $common = $candidate.FullName }
      if (-not $seen.Add($common)) { continue }
      $repositories += $candidate
    }
  }
  $sortKeys = @($repositories | ForEach-Object { $_.Name })
  if ($repositories.Count -gt 1) { [Array]::Sort($sortKeys, $repositories, $ordinal) }
  $withOrigin = @($repositories | Where-Object {
    git -C $_.FullName remote get-url origin *> $null
    $LASTEXITCODE -eq 0
  } | ForEach-Object { $_.FullName })

  # all fetched first, 8 at a time; git deletes the local copy of the branches that were
  # deleted on GitHub (fetch.prune), which "upstream gone" needs
  $unfetchedFolders = @()
  if (-not $NoFetch) {
    # added after the git settings the environment may already hold, which are put back after
    $oldCount = $env:GIT_CONFIG_COUNT
    $n = if ($oldCount) { [int]$oldCount } else { 0 }
    $env:GIT_CONFIG_COUNT = "$($n + 1)"
    Set-Item "Env:GIT_CONFIG_KEY_$n" 'fetch.prune'; Set-Item "Env:GIT_CONFIG_VALUE_$n" 'true'
    try { $unfetchedFolders = @(Invoke-FetchAll $withOrigin) } finally {
      Remove-Item "Env:GIT_CONFIG_KEY_$n", "Env:GIT_CONFIG_VALUE_$n" -ErrorAction SilentlyContinue
      if ($null -ne $oldCount) { $env:GIT_CONFIG_COUNT = $oldCount } else { Remove-Item Env:GIT_CONFIG_COUNT -ErrorAction SilentlyContinue }
    }
  }

  # by rank: merged, upstream gone, on GitHub, only here, in worktree
  $titles = @('', 'merged', 'upstream gone', 'on GitHub', 'only here', 'in worktree')
  $colors = @('', 'Green', 'Yellow', '', 'Red', 'DarkGray')
  $states = @(0, 0, 0, 0, 0, 0)
  $listed = 0; $shown = 0; $noOrigin = 0; $unfetched = @()
  $toDelete = @()

  foreach ($repository in $repositories) {
    $dir = $repository.FullName
    $repo = $repository.Name
    $current = "$(git -C $dir symbolic-ref -q --short HEAD 2> $null)"
    if (-not (git -C $dir for-each-ref --count=1 refs/heads)) { continue }
    if ($withOrigin -cnotcontains $dir) { $noOrigin++; continue }
    $note = ''; $stale = $false
    if (-not $NoFetch -and $unfetchedFolders -ccontains $dir) { $unfetched += $repo; $note = '  not fetched'; $stale = $true }

    # the branches of origin that a branch can be merged into: its default branch first
    $remoteRefs = @(git -C $dir for-each-ref '--format=%(refname)' refs/remotes/origin)
    $default = "$(git -C $dir symbolic-ref -q --short refs/remotes/origin/HEAD 2> $null)" -replace '^origin/', ''
    $targets = @()
    foreach ($name in $default, 'develop', 'main', 'master', 'staging') {
      if (-not $name -or $remoteRefs -cnotcontains "refs/remotes/origin/$name") { continue }
      if ($targets -cnotcontains "origin/$name") { $targets += "origin/$name" }
    }
    # which branches are merged into each, and the first one that has them
    $mergedInto = @{}
    foreach ($target in $targets) {
      foreach ($b in @(git -C $dir for-each-ref "--merged=refs/remotes/$target" '--format=%(refname:lstrip=2)' refs/heads)) {
        if (-not $mergedInto.ContainsKey($b)) { $mergedInto[$b] = $target }
      }
    }

    $rows = @(); $keys = @(); $width = 6
    $format = '--format=%(refname:lstrip=2)%1f%(objectname:short)%1f%(committerdate:unix)%1f%(upstream:short)%1f%(upstream:track)%1f%(worktreepath)'
    foreach ($line in @(git -C $dir for-each-ref $format refs/heads)) {
      $f = $line -split [char]0x1f
      $b = $f[0]; $sha = $f[1]; $t = [long]$f[2]; $up = $f[3]; $track = $f[4]; $wt = $f[5]
      if ($b -ceq $current -or $b -ceq $default -or $b -cin 'develop', 'main', 'master', 'staging') { continue }
      $detail = ''; $target = ''
      if ($wt) {
        $rank = 5; $detail = $wt
      } elseif ($mergedInto.ContainsKey($b)) {
        $rank = 1; $target = $mergedInto[$b]; $detail = "into $target"
      } else {
        $n = [int](git -C $dir rev-list --count "refs/heads/$b" --not --remotes=origin)
        if ($track -like '*gone*') {
          $rank = 2; $detail = "$up was deleted"
          if ($n -gt 0) { $detail += ", $(Format-Count $n 'commit') not on GitHub" }
        } elseif ($n -gt 0) {
          $rank = 4; $detail = "$(Format-Count $n 'commit') not on GitHub"
        } else {
          $rank = 3
          if ($up) { $detail = "on $up" }
        }
      }
      $keys += '{0}{1:D11}{2}' -f $rank, $t, $b
      $rows += [pscustomobject]@{
        Rank = $rank; Branch = $b; Time = $t; Sha = $sha; Target = $target; Detail = $detail
      }
      if ($b.Length -gt $width) { $width = $b.Length }
    }
    if ($rows.Count -eq 0) { continue }

    # the ones that can go first, the oldest first
    $rows = @($rows)
    [Array]::Sort($keys, $rows, [StringComparer]::Ordinal)
    if ($shown -gt 0) { Write-Host '' }
    $shown++
    $where = if ($current) { $current } else { 'detached HEAD' }
    Write-Banner $repo '' "  ($where)$note"
    Write-Host ("  {0}  {1,-11}  {2,-13}  {3}" -f 'branch'.PadRight($width), 'last commit', 'state', 'details') -ForegroundColor DarkGray
    foreach ($row in $rows) {
      $day = [DateTimeOffset]::FromUnixTimeSeconds($row.Time).LocalDateTime.ToString('dd/MM/yyyy', [Globalization.CultureInfo]::InvariantCulture)
      Write-Host ("  {0}  {1,-11}  " -f $row.Branch.PadRight($width), $day) -NoNewline
      # padded first, then the color around it; the last column is not padded when nothing
      # follows it
      $text = $titles[$row.Rank]
      if ($row.Detail) { $text = $text.PadRight(13) }
      if ($colors[$row.Rank]) { Write-Host $text -ForegroundColor $colors[$row.Rank] -NoNewline } else { Write-Host $text -NoNewline }
      if ($row.Detail) { Write-Host "  $($row.Detail)" } else { Write-Host '' }
      $states[$row.Rank]++; $listed++
      # not in a repository that could not be fetched: origin's branches there are as old as the
      # last fetch, and may no longer be what is on GitHub
      if ($row.Rank -eq 1 -and -not $stale) {
        $toDelete += [pscustomobject]@{ Dir = $dir; Repo = $repo; Branch = $row.Branch; Target = $row.Target; Sha = $row.Sha }
      }
    }
  }

  $deleted = 0; $failed = 0
  if ($DeleteMerged -and $toDelete.Count -gt 0) {
    Write-Host ''
    Write-Host "$(Format-Branches $toDelete.Count 'merged') can be deleted: their commits are on GitHub"
    if (-not $Yes) {
      if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to delete them'; exit 1 }
      if (-not (Test-Yes 'Delete them?')) {
        Write-Host 'Nothing deleted'
        $toDelete = @()
      }
    }
    if ($toDelete.Count -gt 0) {
      Write-Host ''
      Write-Banner 'Deleting'
      $repoWidth = 4; $branchWidth = 6
      foreach ($item in $toDelete) {
        if ($item.Repo.Length -gt $repoWidth) { $repoWidth = $item.Repo.Length }
        if ($item.Branch.Length -gt $branchWidth) { $branchWidth = $item.Branch.Length }
      }
      foreach ($item in $toDelete) {
        Write-Host ("  {0}  {1}  " -f $item.Repo.PadRight($repoWidth), $item.Branch.PadRight($branchWidth)) -NoNewline
        # checked again, just before: git branch -d would refuse a branch that is merged into
        # origin/develop but not into HEAD
        git -C $item.Dir merge-base --is-ancestor "refs/heads/$($item.Branch)" "refs/remotes/$($item.Target)" 2> $null
        if ($LASTEXITCODE -ne 0) {
          Write-Host "not deleted: it is not merged into $($item.Target) any more" -ForegroundColor Red
          $failed++
          continue
        }
        $output = @(git -C $item.Dir branch -D $item.Branch 2>&1 | ForEach-Object { "$_" })
        if ($LASTEXITCODE -eq 0) {
          Write-Host 'deleted' -ForegroundColor Green -NoNewline
          Write-Host "  (was $($item.Sha))"
          $deleted++
        } else {
          Write-Host "failed: $($output | Select-Object -First 1)" -ForegroundColor Red
          $failed++
        }
      }
    }
  }

  if ($shown -gt 0) { Write-Host '' }
  Write-Banner 'Summary'
  if ($listed -eq 0) {
    Write-Host 'No other branches' -ForegroundColor Green -NoNewline
    Write-Host " in $(Format-Count $repositories.Count 'repository')"
  } else {
    Write-Host "$(Format-Branches $listed) in $(Format-Count $shown 'repository') of $($repositories.Count)"
    $first = $true
    for ($i = 1; $i -le 5; $i++) {
      if ($states[$i] -eq 0) { continue }
      if (-not $first) { Write-Host ', ' -NoNewline }
      $first = $false
      $text = "$($states[$i]) $($titles[$i])"
      if ($colors[$i]) { Write-Host $text -ForegroundColor $colors[$i] -NoNewline } else { Write-Host $text -NoNewline }
    }
    Write-Host ''
  }
  if ($noOrigin -gt 0) { Write-Host "No origin to compare with in $noOrigin of them" -ForegroundColor Yellow }
  if ($unfetched.Count -gt 0) { Write-Host "Not fetched: $($unfetched -join ' ')$(if ($DeleteMerged) { ' (nothing is deleted there)' })" -ForegroundColor Yellow }
  if (-not $DeleteMerged) {
    if ($states[1] -gt 0) { Write-Host "Add -DeleteMerged to delete the $(Format-Branches $states[1] 'merged')" }
    exit 0
  }
  Write-Host ''
  # what was kept: all the others, and the merged ones that were not deleted
  Write-Totals 'branches' $deleted $failed ($listed - $deleted - $failed)
} finally {
  try { [Console]::OutputEncoding = $encoding } catch { }
}
if ($failed -gt 0) { exit 1 }
