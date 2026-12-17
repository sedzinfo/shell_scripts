# .SYNOPSIS
# Is every R package built on R-universe, from its latest commit, and did its checks pass? For
# each R package in Documents\GitHub (or the folder given) it asks the universe of the owner of
# its repository (https://<owner>.r-universe.dev, the owner of the remote origin) and shows:
#   commit    current: R-universe built the commit at the top of the default branch of origin
#             behind: it built an older one: yellow while the commit at the top of origin is less
#             than 24 hours old (or its time is not known), red after that
#   build     success, failure, or none: the registry lists the package but it was not built
#   versions  in DESCRIPTION here, and on R-universe
#   checks    the worst result of the jobs: source, linux, windows, macos and wasm (OK, NOTE,
#             WARNING, ERROR); any other job, such as pkgdown, is named at the end
# The packages with a problem come first, each with the link to the build log of what failed.
# A build whose jobs all went fine, but that failed, may have failed on R-universe's side (when
# its log ends after * DONE): such a failure is reported at
# https://github.com/r-universe-org/help/issues. The registry (packages.json in the repository
# <owner>.r-universe.dev) is read too, to tell a package that was not built from one that is
# not in the universe. A package with files in Git LFS is flagged: R-universe gets the pointer
# files, not the data.
#   r_universe_all.ps1 [folder] [package ...]   every package, or only the ones named
#   r_universe_all.ps1 -Universe sedzinfo       ask this universe, not that of each owner
#   r_universe_all.ps1 -Strict                  a warning (yellow) is a problem too
# A package is a folder with a DESCRIPTION: a repository, or a folder in one (rwf\rwf). The
# folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a package. Nothing
# is changed, and no token is needed. The exit code is 1 when a package failed, was not built at
# all or from a commit older than a day, or could not be read, and when none of the packages is
# on R-universe; with -Strict also for a warning. With -Universe, only the packages in the
# folder are asked about, not the rest of the registry.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Names,
  [string]$Universe,
  [switch]$Strict
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# the universe to ask, when it is given
$fixed = ''
if ($PSBoundParameters.ContainsKey('Universe')) {
  $fixed = ($Universe -replace '\.r-universe\.dev$', '').ToLower()
  if ($fixed -notmatch '^[a-z0-9][a-z0-9-]*$') {
    Write-Host "-Universe takes the name of an R-universe, such as sedzinfo, not: $Universe"; exit 1
  }
}

# the folder is given as a path (~\GitHub, ., ..\work, C:\work): a plain word is a package,
# as a package's name may also be a folder here
$Root = $null; $only = @()
foreach ($arg in $Names) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: r_universe_all.ps1 -?)"; exit 1 }
  if ($arg -eq '') { Write-Host 'Empty argument'; exit 1 }
  $path = $arg.Trim().Trim('"') -replace '^~', $HOME
  if ($arg -match '[\\/]|^[A-Za-z]:' -or $arg -in '~', '.', '..') {
    if ($Root) { Write-Host "Only one folder can be given: $arg"; exit 1 }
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
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { exit 1 }

# the packages: their folders, names and the labels of the table (the folder, and the
# package's name when it is not the folder's)
$skip = '^(\.git|renv|venv|\.venv|node_modules|.*\.Rcheck)$'
$descriptions = Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter DESCRIPTION -File -ErrorAction SilentlyContinue |
  Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skip }) } |
  Sort-Object FullName
$packages = @()
foreach ($description in $descriptions) {
  $dir = $description.DirectoryName
  $name = Get-Field $description.FullName 'Package'
  if (-not $name) { continue }
  $folder = Split-Path -Leaf $dir
  if ($only.Count -gt 0 -and -not ($only | Where-Object { $_ -ceq $name -or $_ -ceq $folder })) { continue }
  $short = if ($dir -eq $Root) { $folder } else { Get-Relative $dir }
  $label = if ($folder -ceq $name) { $short } else { "$short ($name)" }
  if ($label.Length -gt 30) { $label = $label.Substring(0, 27) + '...' }
  $packages += [pscustomobject]@{
    Dir = $dir; Name = $name; Short = $short; Label = $label
    Version = Get-Field $description.FullName 'Version'
    Slug = ''; Universe = ''
  }
}
if ($packages.Count -eq 0) {
  if ($only.Count -gt 0) { Write-Host "No R packages named $($only -join ' ') in $Root" } else { Write-Host "No R packages in $Root" }
  exit 1
}
$width = [Math]::Max(7, ($packages | ForEach-Object { $_.Label.Length } | Measure-Object -Maximum).Maximum)

# asks for an address: returns the Code (200, 404, 000 when it could not be reached) and the
# Body. A fault of the server (500 and up) or of the connection is tried again twice
function Get-Web([string]$uri) {
  # Windows PowerShell 5.1 does not use TLS 1.2, which the servers need, unless told
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $ProgressPreference = 'SilentlyContinue'
  for ($try = 1; $try -le 3; $try++) {
    $code = 0; $body = ''
    try {
      $response = Invoke-WebRequest -Uri $uri -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
      $code = 200; $body = [string]$response.Content
    } catch {
      if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
    }
    if ($code -eq 0 -or $code -ge 500) {
      if ($try -lt 3) { Start-Sleep -Seconds 2; continue }
    }
    break
  }
  if ($code -eq 0) { $code = '000' }
  return @{ Code = "$code"; Body = $body }
}

# a JSON array from the text of an answer, or $null when it is none
function Read-Array([string]$text) {
  if ($text -notmatch '^\s*\[') { return $null }
  try { $value = ConvertFrom-Json -InputObject $text -ErrorAction Stop } catch { return $null }
  # PowerShell 7 gives one object for an array of one, and nothing for an empty array
  return , @($value | Where-Object { $null -ne $_ })
}

# the commit at the top of the default branch of origin of a package: git ls-remote asks the
# remote, which costs none of GitHub's limit of requests; else, the GitHub API. Nothing when
# neither can. Asked once per repository
$tops = @{}
function Get-TopCommit($package) {
  if (-not $tops.ContainsKey($package.Slug)) {
    $sha = ''
    $saved = @{}
    $quiet = @{ GIT_TERMINAL_PROMPT = '0'; GCM_INTERACTIVE = 'never' }
    foreach ($key in $quiet.Keys) { $saved[$key] = [Environment]::GetEnvironmentVariable($key); [Environment]::SetEnvironmentVariable($key, $quiet[$key]) }
    $ssh = if ($env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND } else { 'ssh' }
    $savedSsh = $env:GIT_SSH_COMMAND; $env:GIT_SSH_COMMAND = "$ssh -o BatchMode=yes"
    $line = git -C $package.Dir ls-remote origin HEAD 2> $null | Select-Object -First 1
    $env:GIT_SSH_COMMAND = $savedSsh
    foreach ($key in $quiet.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
    if ($line -match '^([0-9a-f]{40})\s') { $sha = $Matches[1] }
    if (-not $sha) {
      if (-not $script:token) { $script:token = Get-GitHubToken }
      $answer = Get-GitHub "repos/$($package.Slug)/commits/HEAD"
      if ($script:status -eq 200 -and $answer.sha) { $sha = [string]$answer.sha }
    }
    $tops[$package.Slug] = $sha
  }
  return $tops[$package.Slug]
}

# when the top commit of a package was made, in seconds since 1970: from the clone when it has
# the commit, else from the API. 0 when it cannot be read. Asked once per repository
$topTimes = @{}
function Get-CommitTime($package, [string]$sha) {
  if (-not $topTimes.ContainsKey($package.Slug)) {
    $when = 0
    $text = git -C $package.Dir log -1 --format=%ct $sha 2> $null | Select-Object -First 1
    if ("$text" -match '^[0-9]+$') {
      $when = [long]$text
    } else {
      if (-not $script:token) { $script:token = Get-GitHubToken }
      $answer = Get-GitHub "repos/$($package.Slug)/commits/$sha"
      if ($script:status -eq 200 -and $answer.commit.committer.date) {
        $date = $answer.commit.committer.date
        try {
          # PowerShell 7 reads the date as a date, Windows PowerShell 5.1 as text
          if ($date -isnot [datetime]) { $date = [datetime]::Parse([string]$date, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal) }
          $when = [long]($date.ToUniversalTime() - [datetime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds
        } catch { $when = 0 }
      }
    }
    $topTimes[$package.Slug] = $when
  }
  return $topTimes[$package.Slug]
}

# whether a package has files in Git LFS: the files of its folder whose filter attribute, from
# the .gitattributes of the repository, is lfs
function Test-Lfs($package) {
  $files = @(git -C $package.Dir ls-files 2> $null)
  if ($files.Count -eq 0) { return $false }
  $found = @($files | git -C $package.Dir check-attr --stdin filter 2> $null | Where-Object { $_ -match ': filter: lfs$' })
  return ($found.Count -gt 0)
}

# how bad a check result is: -1 none, 0 OK, 1 NOTE, 2 WARNING, 3 ERROR (and anything else)
function Get-Severity([string]$check) {
  switch ($check) {
    { $_ -in '', '-' } { return -1 }
    'OK' { return 0 }
    'NOTE' { return 1 }
    'WARNING' { return 2 }
    default { return 3 }
  }
}
# its color
function Get-SeverityColor([int]$level) {
  switch ($level) {
    0 { return 'Green' }
    { $_ -in 1, 2 } { return 'Yellow' }
    3 { return 'Red' }
    default { return 'DarkGray' }
  }
}

# text in a color, or in the usual one
function Write-Cell([string]$text, [string]$color) {
  if ($color) { Write-Host $text -ForegroundColor $color -NoNewline } else { Write-Host $text -NoNewline }
}

# when a build was made, in local time: Windows PowerShell 5.1 gives the time as text, and
# PowerShell 7 as a date
function Format-When($value) {
  if (-not $value) { return '-' }
  try {
    if ($value -is [datetime]) {
      $t = $value
    } else {
      $t = [datetime]::Parse([string]$value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
    }
    if ($t.Kind -ne [DateTimeKind]::Local) { $t = [datetime]::SpecifyKind($t, [DateTimeKind]::Utc).ToLocalTime() }
    return $t.ToString('dd/MM HH:mm', [Globalization.CultureInfo]::InvariantCulture)
  } catch {
    return ([string]$value).Substring(0, [Math]::Min(10, ([string]$value).Length))
  }
}

# the packages: the repository on GitHub, from the remote origin, and so the universe
$noGitHub = @()
foreach ($package in $packages) {
  $url = git -C $package.Dir remote get-url origin 2> $null
  if ($url -and ("$url".TrimEnd('/') -match 'github\.com[:/]+([^/]+)/([^/]+?)(\.git)?$')) {
    $package.Slug = "$($Matches[1])/$($Matches[2])"
    $package.Universe = if ($fixed) { $fixed } else { $Matches[1].ToLower() }
  } else {
    $noGitHub += $package.Short
  }
}

$problems = @(); $looks = @(); $noUniverse = @(); $unread = $false; $seen = 0
$groupNames = 'source', 'linux', 'windows', 'macos', 'wasm'

# the universes, one part each
foreach ($universe in @($packages | Where-Object { $_.Universe } | ForEach-Object { $_.Universe } | Sort-Object -Unique)) {
  $hostName = "$universe.r-universe.dev"
  Write-Banner $hostName

  # what R-universe built: one question for all the packages of the universe
  $web = Get-Web "https://$hostName/api/packages?fields=Package,Version,_status,_commit,_jobs,_buildurl,_failure,_created"
  $built = if ($web.Code -eq '200') { Read-Array $web.Body } else { $null }
  if ($null -eq $built) {
    if ($web.Code -eq '404' -and -not $fixed) {
      Write-Host "No R-universe for the owner $universe" -ForegroundColor DarkGray
      $noUniverse += @($packages | Where-Object { $_.Universe -eq $universe } | ForEach-Object { $_.Short })
      continue
    }
    $reason = "could not read https://$hostName/api/packages"
    if ($web.Code -eq '404') { $reason = "there is no R-universe $universe" }
    elseif ($web.Code -ne '000') { $reason += " (answer $($web.Code))" }
    Write-Host $reason -ForegroundColor Red
    foreach ($package in @($packages | Where-Object { $_.Universe -eq $universe })) { $problems += "$($package.Short) (could not read $hostName)" }
    $unread = $true; continue
  }
  $builtByName = @{}
  foreach ($item in $built) { if (-not $builtByName.ContainsKey($item.Package)) { $builtByName[$item.Package] = $item } }

  # its registry: the packages R-universe was asked to build (the pushed one, else the clone here)
  $registry = $null
  $web = Get-Web "https://raw.githubusercontent.com/$universe/$hostName/HEAD/packages.json"
  if ($web.Code -eq '200') { $registry = Read-Array $web.Body }
  if ($null -eq $registry -and (Test-Path -LiteralPath (Join-Path $Root "$hostName\packages.json"))) {
    $registry = Read-Array (Get-Content -LiteralPath (Join-Path $Root "$hostName\packages.json") -Raw -Encoding UTF8)
  }
  if ($null -eq $registry) { Write-Host "The registry of $universe could not be read" -ForegroundColor DarkGray }
  $registered = @(); if ($null -ne $registry) { $registered = @($registry | ForEach-Object { $_.package }) }

  # one row for each package: what is shown, and under it the details
  $rows = @(); $notRegistered = @(); $vw = 11; $uw = 8
  foreach ($package in @($packages | Where-Object { $_.Universe -eq $universe })) {
    $row = @{
      Label = $package.Label; Rank = 3; Commit = '-'; CommitColor = 'DarkGray'; Build = '-'; BuildColor = 'DarkGray'
      When = '-'; Lv = [string]$package.Version; Uv = '-'; Cells = @('-', '-', '-', '-', '-')
      CellColors = @('DarkGray', 'DarkGray', 'DarkGray', 'DarkGray', 'DarkGray'); Other = @(); Details = @()
    }
    if ($row.Lv.Length -gt $vw) { $vw = $row.Lv.Length }
    $item = $builtByName[$package.Name]

    if (-not $item) {
      # not built
      if ($package.Name -cin $registered) {
        $row.Rank = 1; $row.Build = 'none'; $row.BuildColor = 'Red'
        $row.Details += "The registry lists it, but R-universe has no package of it: the first build may have failed, or is waiting: https://github.com/r-universe/$universe/actions"
        $row.Details += "A build whose log ends after * DONE failed on R-universe's side: report it at https://github.com/r-universe-org/help/issues"
        $rows += $row
        $problems += "$($package.Short) (not built)"; $seen++
      } else {
        $notRegistered += $package.Short
      }
      continue
    }
    $version = [string]$item.Version
    $buildStatus = [string]$item._status
    $sha = if ($item._commit) { [string]$item._commit.id } else { '' }
    $subject = if ($item._commit -and $item._commit.message) { ([string]$item._commit.message -split "`n")[0] } else { '' }
    $buildurl = [string]$item._buildurl
    $failure = if ($item._failure) { ([string]($item._failure | Out-String)).Trim() -replace '\s+', ' ' } else { '' }
    $row.Uv = if ($version) { $version } else { '-' }
    if ($row.Uv.Length -gt $uw) { $uw = $row.Uv.Length }
    $reasons = @(); $notes = @()

    # the latest pushed commit, against the one that was built
    $topSha = Get-TopCommit $package
    if (-not $topSha) {
      $row.Commit = 'unknown'; $row.CommitColor = 'Red'; $row.Rank = 1; $reasons += 'commit unknown'
      $row.Details += 'The commit at the top of origin could not be read, so it is not known if R-universe has it'
    } elseif ($topSha -eq $sha) {
      $row.Commit = 'current'; $row.CommitColor = 'Green'
    } else {
      # after a push R-universe needs time (often an hour): a day is allowed
      $row.Commit = 'behind'
      $shown = if ($sha) { $sha.Substring(0, [Math]::Min(7, $sha.Length)) } else { '' }
      if ($subject) { $shown += " ($subject)" }
      $builtText = "R-universe built $shown; the top of origin is $($topSha.Substring(0, 7))"
      $topTime = Get-CommitTime $package $topSha
      $age = ([datetime]::UtcNow - [datetime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds - $topTime
      if ($topTime -gt 0 -and $age -ge 86400) {
        $row.CommitColor = 'Red'; $row.Rank = 1; $reasons += 'behind'
        $row.Details += "$builtText, pushed more than 24 hours ago: the build of it may have failed"
      } else {
        $row.CommitColor = 'Yellow'; if ($row.Rank -eq 3) { $row.Rank = 2 }; $notes += 'behind'
        if ($topTime -gt 0) {
          $row.Details += "$builtText, pushed less than 24 hours ago: R-universe may not have caught up yet"
        } else {
          $row.Details += "$builtText, pushed at a time that could not be read: R-universe may not have caught up yet, or the build of it failed"
        }
      }
    }

    # the build, and its jobs by group
    if ($buildStatus -eq 'success') {
      $row.Build = 'success'; $row.BuildColor = 'Green'
    } else {
      $row.Build = if ($buildStatus) { $buildStatus } else { '-' }; $row.BuildColor = 'Red'; $row.Rank = 1; $reasons += $row.Build
    }
    $worst = @{}; $worstText = @{}
    foreach ($group in $groupNames) { $worst[$group] = -1; $worstText[$group] = '-' }
    $other = @(); $otherWarn = @(); $anyError = $false; $errors = @(); $warnings = @()
    foreach ($job in @($item._jobs)) {
      if (-not $job) { continue }
      $config = [string]$job.config
      $check = if ($job.check) { [string]$job.check } else { '-' }
      $group = switch -Wildcard ($config) {
        'source' { 'source' }
        'linux-*' { 'linux' }
        'windows-*' { 'windows' }
        'macos-*' { 'macos' }
        'mac-*' { 'macos' }
        'wasm*' { 'wasm' }
        default { 'other' }
      }
      $level = Get-Severity $check
      if ($group -eq 'other') {
        if ($check -ne 'OK') { $other += @{ Text = "$config $check"; Color = (Get-SeverityColor $level) } }
      } elseif ($level -gt $worst[$group]) {
        $worst[$group] = $level; $worstText[$group] = $check
      }
      if ($level -ge 3) {
        $anyError = $true; $errors += "$config ${check}: $buildurl/job/$($job.job)"
      } elseif ($level -eq 2) {
        $warnings += "$config ${check}: $buildurl/job/$($job.job)"
        if ($group -eq 'other') { $otherWarn += "$config WARNING" }
      }
    }
    if ($otherWarn.Count -gt 0) {
      if ($row.Rank -eq 3) { $row.Rank = 2 }
      $notes += $otherWarn
    }
    $row.Other = $other
    for ($g = 0; $g -lt 5; $g++) {
      $group = $groupNames[$g]
      $row.Cells[$g] = $worstText[$group]
      $row.CellColors[$g] = Get-SeverityColor $worst[$group]
      if ($worst[$group] -ge 3) { $reasons += $group }
      if ($worst[$group] -eq 2) {
        if ($row.Rank -eq 3) { $row.Rank = 2 }
        $notes += "$group WARNING"
      }
    }
    if (($row.Other | ForEach-Object { $_.Text }) -match 'ERROR|FAIL') { $anyError = $true; $reasons += 'other job' }
    if ($anyError) { $row.Rank = 1 }

    # the links to the logs of what failed, and the guess for a build that failed without a job
    $row.Details += $errors
    if ($buildStatus -ne 'success') {
      $row.Details += "Build: $buildurl"
      if ($failure) { $row.Details += "Reason: $failure" }
      if (-not $anyError) {
        $row.Details += 'No job reports an error: if the log ends after * DONE, R-universe failed, not the package: report it at https://github.com/r-universe-org/help/issues'
      }
    }
    $row.Details += $warnings

    # the versions, which differ when a change is not pushed yet (or R-universe is behind)
    if ($row.Lv -cne $version -and $row.Commit -eq 'current') {
      if ($row.Rank -eq 3) { $row.Rank = 2 }
      $row.Details += "DESCRIPTION here has version $($row.Lv), R-universe built $version from the same commit: is the change pushed?"
      $notes += 'version'
    }
    # Git LFS: R-universe gets the pointer files, not the data
    if (Test-Lfs $package) {
      if ($row.Rank -eq 3) { $row.Rank = 2 }
      $row.Details += 'Uses Git LFS: R-universe gets the pointer files, not the data'
      $notes += 'LFS'
    }
    $seen++
    $row.When = Format-When $item._created
    $rows += $row
    if ($row.Rank -eq 1) { $problems += "$($package.Short) ($($reasons -join ', '))" }
    elseif ($row.Rank -eq 2) { $looks += "$($package.Short) ($($notes -join ', '))" }
  }

  # the table: the problems first, then what to look at, then the rest
  if ($rows.Count -gt 0) {
    $header = '{0}  {1}  {2}  {3}  {4}  {5}  ' -f 'package'.PadRight($width), 'commit'.PadRight(8), 'build'.PadRight(9), 'built'.PadRight(11), 'DESCRIPTION'.PadRight($vw), 'universe'.PadRight($uw)
    $header += (($groupNames | ForEach-Object { $_.PadRight(7) }) -join ' ') + '  other'
    Write-Host $header -ForegroundColor DarkGray
    foreach ($wantedRank in 1, 2, 3) {
      foreach ($row in @($rows | Where-Object { $_.Rank -eq $wantedRank })) {
        Write-Host ($row.Label.PadRight($width) + '  ') -NoNewline
        Write-Cell $row.Commit.PadRight(8) $row.CommitColor; Write-Host '  ' -NoNewline
        Write-Cell $row.Build.PadRight(9) $row.BuildColor; Write-Host '  ' -NoNewline
        Write-Host ($row.When.PadRight(11) + '  ' + $row.Lv.PadRight($vw) + '  ') -NoNewline
        Write-Cell $row.Uv.PadRight($uw) $(if ($row.Uv -ne '-' -and $row.Lv -cne $row.Uv) { 'Yellow' } else { '' }); Write-Host '  ' -NoNewline
        for ($g = 0; $g -lt 5; $g++) { Write-Cell ($row.Cells[$g].PadRight(7) + ' ') $row.CellColors[$g] }
        Write-Host ' ' -NoNewline
        for ($o = 0; $o -lt $row.Other.Count; $o++) {
          if ($o -gt 0) { Write-Host ', ' -NoNewline }
          Write-Cell $row.Other[$o].Text $row.Other[$o].Color
        }
        Write-Host ''
        foreach ($line in $row.Details) { if ($line) { Write-Host "    $line" } }
      }
    }
  }

  # the packages of the registry that are not here, and were not built
  $notLocal = @()
  # (with -Universe only the packages of the folder count: the registry of another universe is
  # not the folder's business)
  foreach ($name in $(if ($fixed) { @() } else { $registered })) {
    if (-not $name) { continue }
    if ($only.Count -gt 0 -and -not ($only | Where-Object { $_ -ceq $name })) { continue }
    if ($packages | Where-Object { $_.Name -ceq $name }) { continue }
    if ($builtByName.ContainsKey($name)) { continue }
    $notLocal += $name
  }
  if ($notLocal.Count -gt 0) {
    Write-Host 'In the registry, but not built:' -ForegroundColor Red -NoNewline
    Write-Host " $($notLocal -join ', '): https://github.com/r-universe/$universe/actions"
    foreach ($name in $notLocal) { $problems += "$name (not built)" }
  }
  if ($notRegistered.Count -gt 0) {
    Write-Host "Not in the universe, nor in its registry: $($notRegistered -join ', ')" -ForegroundColor DarkGray
  }
}

Write-Banner 'Summary'
if ($noGitHub.Count -gt 0) { Write-Host "Not on GitHub, so not on R-universe: $($noGitHub -join ', ')" -ForegroundColor DarkGray }
if ($noUniverse.Count -gt 0) { Write-Host "No R-universe for the owner of: $($noUniverse -join ', ')" -ForegroundColor DarkGray }
if ($looks.Count -gt 0) {
  Write-Host "To look at ($($looks.Count)):" -ForegroundColor Yellow -NoNewline
  Write-Host " $($looks -join ', ')"
}
if ($problems.Count -gt 0) {
  Write-Host "With a problem ($($problems.Count)):" -ForegroundColor Red -NoNewline
  Write-Host " $($problems -join ', ')"
  exit 1
}
if ($unread) { exit 1 }
if ($seen -eq 0) {
  Write-Host 'Nothing to look at: none of these packages is on R-universe'
  exit 1
}
if ($looks.Count -gt 0) {
  if ($Strict) { exit 1 }
  Write-Host 'No problems' -ForegroundColor Green
} else {
  Write-Host 'Every package is built on R-universe from its latest commit, and its checks passed' -ForegroundColor Green
}
exit 0
