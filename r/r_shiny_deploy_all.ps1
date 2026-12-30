# .SYNOPSIS
# Copies the Shiny apps of Documents\GitHub to a machine with Shiny Server, over ssh. An app is
# a folder with app.R: the golem apps, which are R packages, and the launcher, a page that lists
# the apps of the machine. Each goes into /srv/shiny-server, the folder that Shiny Server serves
# its apps from, as a folder of its own name: golemirt is then at http://<machine>/golemirt/.
# Where the settings of Shiny Server name another folder (site_dir), it offers to move what is in
# that one there and to change the settings. It copies only what the app runs from (app.R,
# DESCRIPTION, NAMESPACE, R/, inst/, data/, www/), without the files git ignores, such as the
# secrets in .Renviron. It first shows which apps are new or changed there, and which of the
# R packages they need are missing there or do not work: it checks them and all they need, as
# Shiny Server's user (shiny), which runs the apps, loads them. It asks before copying, and before
# it installs or reinstalls those packages. It also warns when a program that an app names in the
# SystemRequirements of its DESCRIPTION, such as typst, is missing there. An app that has not
# changed is not copied again. Where http://<machine>/ still shows the welcome page of Shiny
# Server, it offers to list the apps there, with the launcher. At the end it opens each app on the
# machine to see that it starts.
#   r_shiny_deploy_all.ps1 'dimitrios@myhost.example.com -p 5000'   in quotes, as one argument
#   r_shiny_deploy_all.ps1 -Only golemirt,golemcat pi@192.168.2.17   only these apps
#   r_shiny_deploy_all.ps1 -Check pi@192.168.2.17     only shows what it would copy
#   r_shiny_deploy_all.ps1 -Yes pi@192.168.2.17       answers yes to all it would ask
#   r_shiny_deploy_all.ps1 -NoTest pi@192.168.2.17    does not open the apps at the end
#   r_shiny_deploy_all.ps1 -Test pi@192.168.2.17      only opens each app there to see that it
#                                                     starts: copies and installs nothing
# Another folder than Documents\GitHub: r_shiny_deploy_all.ps1 -Root ~\Projects pi@192.168.2.17
# The machine is written as after ssh (as in ~\.ssh\machines.txt), or as user@host:port.
# setup\shiny_server_install.ps1 installs Shiny Server there, and typst. It logs in four times
# (twice to look, to copy, to put the apps in place), and once more each to move the apps and to
# install packages, so use a key (setup\ssh_setup_keys.ps1) to type no password. The packages are
# installed as r_install_dependencies_all.ps1 does, with the system packages (apt) they need.
# Needs ssh, scp and tar (all part of Windows 10 and 11) and git. The parts that run on the
# machine are lib\shiny_deploy_server.sh and lib\r_dependencies_server.sh, the same as for
# r_shiny_deploy_all.sh. The exit code is 1 if an app could not be copied or moved or does not
# start, the welcome page could not be replaced, or a package could not be installed or still does
# not work.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Machine,
  [string]$Root = $env:ROOT,
  [string[]]$Only,
  [switch]$Check,
  [switch]$Yes,
  [switch]$NoTest,
  [switch]$Test
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }
$serverPart = Join-Path $PSScriptRoot '../lib/shiny_deploy_server.sh'
$packagesPart = Join-Path $PSScriptRoot '../lib/r_dependencies_server.sh'
foreach ($part in $serverPart, $packagesPart) {
  if (-not (Test-Path -LiteralPath $part -PathType Leaf)) {
    Write-Host "lib\$(Split-Path $part -Leaf) is missing next to this script"; exit 1
  }
}

# -Test only opens the apps there, as the deploy does at its end
if ($Test -and $Check) {
  Write-Host '-Test cannot go with -Check: -Test copies nothing anyway (see -?)'; exit 1
}
if ($Test -and $NoTest) {
  Write-Host '-Test cannot go with -NoTest: -Test only opens the apps (see -?)'; exit 1
}
if (-not $Machine) {
  Write-Host 'Which machine? For example: r_shiny_deploy_all.ps1 pi@192.168.2.17'; exit 1
}
# the machine as one argument: words without quotes can be taken for options of PowerShell
# itself (-p 5000 for -PipelineVariable 5000, and the port would be lost)
$others = @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Machine', 'Root', 'Only', 'Check', 'Yes', 'NoTest', 'Test' })
if ($Machine.Count -gt 1 -or $others.Count -gt 0) {
  Write-Host "Put the machine in quotes, as one argument: r_shiny_deploy_all.ps1 'dimitrios@myhost.example.com -p 5000'"
  exit 1
}

foreach ($program in 'ssh', 'scp') {
  if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
    Write-Host "$program is missing: Settings > System > Optional features > OpenSSH Client"; exit 1
  }
}
# the tar of Windows (bsdtar), which Git's own tar in the PATH could hide
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
if (-not (Test-Path -LiteralPath $tar)) {
  $tar = (Get-Command tar -ErrorAction SilentlyContinue).Source
  if (-not $tar) { Write-Host 'tar is missing (part of Windows 10 and 11)'; exit 1 }
}
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Install-Program 'Git.Git' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host 'git is needed: winget install Git.Git'; exit 1
}

# the folder given, or Documents\GitHub (where GitHub Desktop puts the repositories), or ~\GitHub
$Root = Request-Folder $Root

$target = ConvertFrom-MachineName $Machine[0]
if (-not $target.Destination) {
  Write-Host 'Which machine? For example: r_shiny_deploy_all.ps1 pi@192.168.2.17'; exit 1
}
# the same for scp, which writes the port as -P and the user only before the @, and has no use
# for the other settings
$login = @($target.Login); $scpArgs = @(); $scpDestination = $target.Destination
for ($i = 0; $i -lt $login.Count; $i++) {
  $word = $login[$i]
  if ($word -ceq '-p') { $scpArgs += '-P', $login[$i + 1]; $i++ }
  elseif ($word -cmatch '^-p(.+)$') { $scpArgs += '-P', $Matches[1] }
  elseif ($word -ceq '-l') { $scpDestination = $login[$i + 1] + '@' + ($target.Destination -replace '^[^@]*@', ''); $i++ }
  elseif ($word -cmatch '^-[iJoFc]$') { $scpArgs += $word, $login[$i + 1]; $i++ }
  elseif ($word -cmatch '^-[iJoFc].' -or $word -ceq '-4' -or $word -ceq '-6') { $scpArgs += $word }
  elseif ($word -cmatch '^-.$') { $i++ }
}

# the apps: the folders with app.R, or the ones of -Only
function Test-App([string]$name) {
  return (Test-Path -LiteralPath (Join-Path (Join-Path $Root $name) 'app.R') -PathType Leaf)
}
# all folders but the hidden ones, whose name starts with a dot, as the * of bash; sorted as bytes
# are, as the bash script sorts them: sedzinfo before sedzinfo.github.io. A name with a space or
# a comma is left out: the list sent to the machine is written with commas, and split there at
# spaces too
$apps = [string[]]@(Get-ChildItem -LiteralPath $Root -Directory -Force |
    Where-Object { -not $_.Name.StartsWith('.') -and $_.Name -notmatch '[\s,]' -and (Test-App $_.Name) } |
    ForEach-Object { $_.Name })
[Array]::Sort($apps, [StringComparer]::Ordinal)
if ($Only) {
  $apps = @()
  foreach ($item in @($Only | ForEach-Object { $_ -split ',' })) {
    # without the spaces around it, and the \ or / that Tab puts after a folder
    $name = $item.Trim().TrimEnd('/', '\')
    if (-not $name) { continue }
    # a folder of $Root itself: not a path, and not a hidden folder
    if ($name -match '^\.|[/\\\s]' -or -not (Test-App $name)) {
      Write-Host "Not an app of $Root (a folder with app.R): $name"; exit 1
    }
    # once, even if named twice: the machine would put the second copy inside the first
    if ($apps -cnotcontains $name) { $apps += $name }
  }
}
if ($apps.Count -eq 0) {
  Write-Host "No apps in $Root (folders with app.R)"; exit 1
}

# the files an app runs from, as paths inside its folder, sorted: those of app.R, DESCRIPTION,
# NAMESPACE, R/, inst/, data/ and www/ that git does not ignore (all of them outside a git
# repository), without the ones deleted but not yet committed
$parts = 'app.R', 'DESCRIPTION', 'NAMESPACE', 'R', 'inst', 'data', 'www'
function Get-AppFiles([string]$app) {
  $dir = Join-Path $Root $app
  $files = @()
  & git -C $dir rev-parse --git-dir 2> $null | Out-Null
  if ($LASTEXITCODE -eq 0) {
    # paths with letters outside ASCII come as UTF-8
    $encoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
    $files = @(& git -C $dir -c core.quotePath=false ls-files -co --exclude-standard -- @parts)
    [Console]::OutputEncoding = $encoding
  } else {
    foreach ($part in $parts) {
      $path = Join-Path $dir $part
      if (Test-Path -LiteralPath $path -PathType Leaf) { $files += $part }
      elseif (Test-Path -LiteralPath $path -PathType Container) {
        $files += Get-ChildItem -LiteralPath $path -Recurse -File |
          ForEach-Object { $_.FullName.Substring($dir.Length + 1).Replace('\', '/') }
      }
    }
  }
  $files = [string[]]@($files | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $dir $_) -PathType Leaf) } |
      Select-Object -Unique)
  # sorted as bytes are (LC_ALL=C sort), so that the fingerprint is the one of the bash script
  [Array]::Sort($files, [StringComparer]::Ordinal)
  return $files
}
# the fingerprint of an app: the SHA-256 of the lines "<SHA-256 of a file>  <its path>" of its
# files, so that the machine can tell whether the app changed since it was copied
function Get-Fingerprint([string]$app) {
  $dir = Join-Path $Root $app
  $text = ''
  foreach ($file in @(Get-AppFiles $app)) {
    $sum = (Get-FileHash -LiteralPath (Join-Path $dir $file) -Algorithm SHA256).Hash.ToLower()
    $text += "$sum  $file`n"
  }
  $sha = [Security.Cryptography.SHA256]::Create()
  $bytes = $sha.ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes($text))
  return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}
# the R packages an app (its folder) needs. A golem app: pkgload, which its app.R loads it with,
# and the packages its DESCRIPTION names in Imports and Depends, without R and the versions. An
# app without a DESCRIPTION, such as the launcher: shiny, and the packages that its app.R and the
# .R files of its R/ load with library() or require(), comments left out. A call with
# character.only = TRUE names a variable, not a package, so it is skipped
function Get-Needs([string]$dir) {
  $description = Join-Path $dir 'DESCRIPTION'
  if (Test-Path -LiteralPath $description -PathType Leaf) {
    'pkgload'
    $text = ''; $inside = $false
    foreach ($line in Get-Content -LiteralPath $description) {
      if ($line -match '^\S') { $inside = $line -match '^(Imports|Depends):' }
      if ($inside) { $text += ($line -replace '^(Imports|Depends):', '') + "`n" }
    }
    # each line on its own, as in the bash script: Depends: R (>= 4.1) has no comma at its end
    foreach ($item in $text -split "[,`n]") {
      $name = ($item -replace '\(.*', '') -replace '\s', ''
      if ($name -cmatch '^[A-Za-z][A-Za-z0-9.]*$' -and $name -cne 'R') { $name }
    }
  } else {
    $names = @('shiny')
    $files = @(Join-Path $dir 'app.R')
    $rDir = Join-Path $dir 'R'
    if (Test-Path -LiteralPath $rDir -PathType Container) {
      # as R/*.[Rr] in bash: not the hidden files
      $files += @(Get-ChildItem -LiteralPath $rDir -File -Force |
          Where-Object { -not $_.Name.StartsWith('.') -and $_.Name -cmatch '\.[Rr]$' } | ForEach-Object { $_.FullName })
    }
    foreach ($file in $files) {
      foreach ($line in Get-Content -LiteralPath $file) {
        $code = $line -replace '#.*', ''
        $code = $code -creplace '(library|require)\([^)]*character\.only\s*=\s*T[^)]*\)', ''
        $code = $code -creplace '(library|require)\(\s*package\s*=', '$1('
        $pattern = '(?:^|[^A-Za-z0-9._])(?:library|require)\([^A-Za-z)]*([A-Za-z][A-Za-z0-9.]*)[^A-Za-z0-9._=(),]*[,)]'
        foreach ($match in [regex]::Matches($code, $pattern)) {
          $names += $match.Groups[1].Value
        }
      }
    }
    $names | Select-Object -Unique
  }
}
# the programs an app (its folder) needs, from the SystemRequirements of its DESCRIPTION (which
# can go on over lines that start with a space or a tab): each as Program, with what it is for
# as Note. Each entry between commas is a program with a note in parentheses, such as "typst
# (for the PDF report)"; an entry whose first word cannot be a program, such as "libcurl:
# libcurl-devel (rpm)", is left out
function Get-Programs([string]$dir) {
  $description = Join-Path $dir 'DESCRIPTION'
  if (-not (Test-Path -LiteralPath $description -PathType Leaf)) { return }
  $text = ''; $inside = $false
  foreach ($line in Get-Content -LiteralPath $description -Encoding UTF8) {
    if ($line -match '^[^ \t]') { $inside = $line -cmatch '^SystemRequirements:' }
    if ($inside) { $text += ' ' + ($line -creplace '^SystemRequirements:', '') }
  }
  foreach ($entry in $text -split ',') {
    $note = ''
    $found = [regex]::Match($entry, '\([^)]*\)')
    if ($found.Success) { $note = ($found.Value.Substring(1, $found.Length - 2) -replace '[ \t]+', ' ').Trim(' ') }
    $words = @(($entry -replace '\([^)]*\)', ' ').Trim(' ', "`t") -split '[ \t]+')
    if ($words[0] -cmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*$') { [pscustomobject]@{ Program = $words[0]; Note = $note } }
  }
}

# $neededBy and $programApps tell apart names that differ only in case, as the bash script does
$hash = @{}; $neededBy = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
$programApps = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
foreach ($app in $apps) {
  $hash[$app] = Get-Fingerprint $app
  foreach ($package in @(Get-Needs (Join-Path $Root $app))) {
    if ($neededBy.ContainsKey($package)) { $neededBy[$package] += ", $app" } else { $neededBy[$package] = $app }
  }
  # each program with the apps that need it and what for: golemcat (for the PDF report)
  foreach ($need in @(Get-Programs (Join-Path $Root $app))) {
    $appNote = $app
    if ($need.Note) { $appNote += " ($($need.Note))" }
    if ($programApps.ContainsKey($need.Program)) { $programApps[$need.Program] += ", $appNote" } else { $programApps[$need.Program] = $appNote }
  }
}
$appsList = $apps -join ','
$packageNames = [string[]]@($neededBy.Keys)
[Array]::Sort($packageNames, [StringComparer]::Ordinal)
$packagesList = $packageNames -join ','
$programNames = [string[]]@($programApps.Keys)
[Array]::Sort($programNames, [StringComparer]::Ordinal)
$programsList = '-'
if ($programNames.Count -gt 0) { $programsList = $programNames -join ',' }

# What the machine has, and where the apps find the programs they need
$state = @(Invoke-RemoteScript $target $serverPart @('state', $appsList, $programsList) -NoTerminal)
$code = $LASTEXITCODE
if ($code -eq 255) {
  Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
}
function Get-Value([string]$key) {
  foreach ($line in $state) {
    if ($line -ceq $key) { return '' }
    if ($line.StartsWith("$key ")) { return $line.Substring($key.Length + 1) }
  }
  return ''
}
$hostName = Get-Value 'host'
$problem = Get-Value 'error'
if ($problem) { Write-Host $problem -ForegroundColor Red; exit 1 }
$site = Get-Value 'site'
if ($code -ne 0 -or -not $site) {
  Write-Host "Could not find out what $($Machine[0]) has:" -ForegroundColor Red
  $state | ForEach-Object { Write-Host $_ }
  exit 1
}
$server, $running = (Get-Value 'server') -split ' ', 2
$url = Get-Value 'url'; $public = Get-Value 'public'
# the folder that every machine serves its apps from, when this one serves another
$newSite = Get-Value 'move'
# the folder it serves once the apps have moved, and whether the first page of a folder there is
# the welcome page of Shiny Server
$willServe = if ($newSite) { $newSite } else { $site }
function Test-Welcome([string]$folder) { return $state -ccontains "welcome $folder" }

$sudoNote = ''
if ((Get-Value 'writable') -ne '1') { $sudoNote = ', copied with sudo' }
# the machine is the title of what follows
Write-Banner "${hostName}: Shiny Server $server ($running), apps in $site$sudoNote"
$toCopy = @()
foreach ($app in $apps) {
  $thereHash = ''
  foreach ($line in $state) {
    $fields = $line -split ' '
    if ($fields.Count -ge 3 -and $fields[0] -ceq 'app' -and $fields[1] -ceq $app) { $thereHash = $fields[2]; break }
  }
  $note = ''
  if (Test-Path -LiteralPath (Join-Path (Join-Path $Root $app) '.Renviron')) { $note = ' (its .Renviron is not copied)' }
  Write-Host ('  {0,-20} ' -f $app) -NoNewline
  if ($thereHash -ceq $hash[$app]) { Write-Host 'unchanged' -ForegroundColor DarkGray }
  elseif ($thereHash -ceq 'missing') { Write-Host 'new' -ForegroundColor Green -NoNewline; Write-Host $note -ForegroundColor Yellow; $toCopy += $app }
  elseif ($thereHash -ceq 'none') {
    Write-Host "replaces a folder of that name that this script did not copy$note" -ForegroundColor Yellow; $toCopy += $app
  }
  else { Write-Host 'changed' -NoNewline; Write-Host $note -ForegroundColor Yellow; $toCopy += $app }
}
# The R packages the apps need and all those need, as the user shiny loads them there: a
# line "problem NAME KIND USERS TEXT" for each that is missing or does not work, and a line
# "blocked NAME USERS ROOTS" for each that does not load only because of those
$packagesState = @(Invoke-RemoteScript $target $packagesPart @('--list', $packagesList) -NoTerminal)
$code = $LASTEXITCODE
if ($code -eq 255) {
  Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
}
if ($code -ne 0 -or @($packagesState -cmatch '^tree ').Count -eq 0) {
  Write-Host 'Could not check the R packages there:' -ForegroundColor Red
  $packagesState | ForEach-Object { Write-Host $_ }
  exit 1
}
$problems = @(); $reasons = @()
foreach ($line in $packagesState) {
  # the words of the line, and TEXT, the rest of it
  $fields = @($line.Trim(' ', "`t") -split '[ \t]+', 5)
  if ($fields[0] -cne 'problem') { continue }
  $package = $fields[1]; $text = "$($fields[4])"
  # a missing one that the apps name themselves: the apps that need it
  if ($fields[2] -ceq 'missing' -and $text -ceq 'missing' -and $neededBy.ContainsKey($package)) {
    $text = "missing ($($neededBy[$package]))"
  }
  $problems += $package; $reasons += $text
}
$blockedCount = @($packagesState -cmatch '^blocked ').Count
if ($problems.Count -gt 0) {
  Write-Host 'R packages the apps need that are missing or do not work there (the apps run as the user shiny):'
  for ($i = 0; $i -lt $problems.Count; $i++) { Write-Host ('  {0,-20} {1}' -f $problems[$i], $reasons[$i]) }
  if ($blockedCount -gt 0) { Write-Host "  and $blockedCount more that do not load until these are fixed" -ForegroundColor DarkGray }
}
$also = ''
if ($public) { $also = " and ${public}<app>/" }
Write-Host "Each app is at ${url}<app>/$also"
# only a warning: an app can start without such a program, as golemcat does without typst
$noPrograms = @()
foreach ($line in $state) {
  $fields = $line -split ' '
  if ($fields.Count -ge 3 -and $fields[0] -ceq 'program' -and $fields[2] -ceq '-') { $noPrograms += $fields[1] }
}
if ($noPrograms.Count -gt 0) {
  Write-Host 'Programs the apps need (SystemRequirements) that Shiny Server does not find there:' -ForegroundColor Yellow
  foreach ($program in $noPrograms) { Write-Host ('  {0,-20} {1}' -f $program, $programApps[$program]) -ForegroundColor Yellow }
  if ($noPrograms -ccontains 'typst') { Write-Host '  setup\shiny_server_install.ps1 installs typst' -ForegroundColor Yellow }
}

# -Test: only opens each app there, with nothing copied or installed. The part there ends with
# the summary
if ($Test) {
  Invoke-RemoteScript $target $serverPart @('deploy', '-', 'only', 0, $appsList)
  $code = $LASTEXITCODE
  if ($code -eq 255) {
    Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
  }
  if ($code -eq 0) { Write-Host ''; Write-Host "Done: ${url}<app>/" -ForegroundColor Green }
  exit $code
}

$would = if ($Check) { 'would copy' } else { '' }
if ($toCopy.Count -eq 0 -and $problems.Count -eq 0 -and -not $newSite -and -not (Test-Welcome $site)) {
  Write-Host 'Nothing to copy: the apps there are the same as here' -ForegroundColor Green
  Write-Host '(-Test opens them to see that they start)' -ForegroundColor DarkGray
  Write-Host ''
  Write-Banner 'Summary'
  Write-Totals 'apps' 0 0 $apps.Count $would
  exit 0
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('r_shiny_deploy.' + [IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  $bundle = '-'
  if ($toCopy.Count -gt 0) {
    # one .tar.gz with a folder per app; the list without a BOM, which tar would take for a name
    $list = @(foreach ($app in $toCopy) { foreach ($file in @(Get-AppFiles $app)) { "$app/$file" } })
    [IO.File]::WriteAllLines((Join-Path $tmp 'files'), [string[]]$list, (New-Object Text.UTF8Encoding($false)))
    & $tar -czf (Join-Path $tmp 'apps.tar.gz') -C $Root -T (Join-Path $tmp 'files')
    if ($LASTEXITCODE -ne 0) { Write-Host 'The apps could not be packed' -ForegroundColor Red; exit 1 }
    $bundle = Join-Path $tmp 'apps.tar.gz'
    $size = Format-Size (Get-Item -LiteralPath $bundle).Length
  }

  if ($Check) {
    if ($newSite) { Write-Host "It would move the apps there to $newSite, and serve them from it" }
    if ($toCopy.Count -gt 0) { Write-Host "It would copy $($toCopy.Count) app(s), $size packed" }
    if (Test-Welcome $willServe) { Write-Host "It would list the apps at $url, in place of Shiny Server's welcome page" }
    Write-Host 'Nothing was copied (-Check)'
    Write-Host ''
    Write-Banner 'Summary'
    Write-Totals 'apps' $toCopy.Count 0 ($apps.Count - $toCopy.Count) $would
    exit 0
  }
  $install = 0; $move = $false; $first = 0
  if (-not $Yes) {
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to copy'; exit 1
    }
    # without it the apps are copied to the folder that the machine serves now
    if ($newSite -and
      (Test-Yes "Move the apps there to $newSite, and serve them from it (sudo asks for the password there; open apps close)?")) {
      $move = $true
    }
    if ($toCopy.Count -gt 0 -and -not (Test-Yes "Copy $($toCopy.Count) app(s), $size packed, to ${hostName}?")) {
      $toCopy = @(); $bundle = '-'
    }
    # the first page of the folder that the machine will serve
    if (-not $move) { $willServe = $site }
    if ((Test-Welcome $willServe) -and (Test-Yes "List the apps at $url, in place of Shiny Server's welcome page?")) {
      $first = 1
    }
    if ($problems.Count -gt 0 -and
      (Test-Yes "Install or reinstall $($problems.Count) R package(s) there for all users (sudo asks for the password there)?")) {
      $install = 1
    }
    if ($toCopy.Count -eq 0 -and $install -eq 0 -and -not $move -and $first -eq 0) { Write-Host 'Nothing was copied'; exit 0 }
  } else {
    if ($problems.Count -gt 0) { $install = 1 }
    if ($newSite) { $move = $true }
    if (Test-Welcome $willServe) { $first = 1 }
  }

  # the folder of the apps first: the part there copies to the one that the settings name
  if ($move) {
    Invoke-RemoteScript $target $serverPart @('move')
    $code = $LASTEXITCODE
    if ($code -eq 255) {
      Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
    }
    if ($code -ne 0) { exit 1 }
    Write-Host ''
  }

  # then the packages, so that the apps find them when they start. The part there gets the
  # packages the apps need, as for the look: it checks them again itself and installs or
  # reinstalls those with a problem
  $packagesFailed = $false
  if ($install -eq 1) {
    Invoke-RemoteScript $target $packagesPart @('--yes', $packagesList)
    $code = $LASTEXITCODE
    if ($code -eq 255) {
      Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
    }
    $packagesFailed = $code -ne 0
    Write-Host ''
  }

  # the apps to the machine's /tmp; the part there takes them away when it is done. scp is
  # given the file without its folder, as it could take C: for the name of a machine
  $remoteBundle = '-'
  if ($bundle -ne '-') {
    $remoteBundle = "/tmp/r_shiny_deploy.$PID.$(Get-Random).tar.gz"
    Write-Host "Copying $($toCopy -join ' ') ..."
    Push-Location -LiteralPath $tmp
    & scp -q -o ConnectTimeout=10 @scpArgs 'apps.tar.gz' "${scpDestination}:$remoteBundle"
    $code = $LASTEXITCODE
    Pop-Location
    if ($code -ne 0) { Write-Host "scp could not copy the apps to $($Machine[0])" -ForegroundColor Red; exit 1 }
  }

  # in place there. The part there ends with the summary. $testMode is not named $test, which
  # would be the switch -Test: PowerShell does not tell the case of names apart
  $pairs = @(foreach ($app in $toCopy) { "$app=$($hash[$app])" })
  $testMode = 1
  if ($NoTest) { $testMode = 0 }
  Invoke-RemoteScript $target $serverPart (@('deploy', $remoteBundle, $testMode, $first, $appsList) + $pairs)
  $code = $LASTEXITCODE
  if ($code -eq 255) {
    Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
  }
  if ($packagesFailed) {
    Write-Host ''; Write-Host 'Some R packages could not be installed, or still do not work (see above)' -ForegroundColor Red; exit 1
  }
  if ($code -eq 0) { Write-Host ''; Write-Host "Done: ${url}<app>/" -ForegroundColor Green }
  exit $code
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
