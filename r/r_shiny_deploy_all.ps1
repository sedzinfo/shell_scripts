# .SYNOPSIS
# Copies the Shiny apps of Documents\GitHub that are R packages (golem apps: a folder with app.R
# and DESCRIPTION) to a machine with Shiny Server, over ssh, into the folder Shiny Server serves
# its apps from (site_dir in its settings), each as a folder of its own name: golemirt is then
# at http://<machine>/golemirt/. It copies only what the app runs from (app.R, DESCRIPTION,
# NAMESPACE, R/, inst/, data/), without the files git ignores, such as .Renviron and its
# secrets. It first shows which apps are new or changed there and which R packages they need
# that the machine does not have, and asks before copying (and before installing those
# packages). An app that has not changed is not copied again. At the end it opens each app on
# the machine to see that it starts.
#   r_shiny_deploy_all.ps1 'dimitrios@myhost.example.com -p 5000'   in quotes, as one argument
#   r_shiny_deploy_all.ps1 -Only golemirt,golemcat pi@192.168.2.17   only these apps
#   r_shiny_deploy_all.ps1 -Check pi@192.168.2.17     only shows what it would copy
#   r_shiny_deploy_all.ps1 -Yes pi@192.168.2.17       copies (and installs) without asking
#   r_shiny_deploy_all.ps1 -NoTest pi@192.168.2.17    does not open the apps at the end
# Another folder than Documents\GitHub: r_shiny_deploy_all.ps1 -Root ~\Projects pi@192.168.2.17
# The machine is written as after ssh (as in ~\.ssh\machines.txt), or as user@host:port.
# setup\shiny_server_install.ps1 installs Shiny Server there. It logs in three times (to look,
# to copy, to put the apps in place), so use a key (setup\ssh_setup_keys.ps1) to type no
# password. Needs ssh, scp and tar (all part of Windows 10 and 11) and git. The part that runs
# on the machine is lib\shiny_deploy_server.sh, the same as for r_shiny_deploy_all.sh. The exit
# code is 1 if an app could not be copied or does not start.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Machine,
  [string]$Root = $env:ROOT,
  [string[]]$Only,
  [switch]$Check,
  [switch]$Yes,
  [switch]$NoTest
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }
$serverPart = Join-Path $PSScriptRoot '../lib/shiny_deploy_server.sh'
if (-not (Test-Path -LiteralPath $serverPart -PathType Leaf)) {
  Write-Host 'lib\shiny_deploy_server.sh is missing next to this script'; exit 1
}

if (-not $Machine) {
  Write-Host 'Which machine? For example: r_shiny_deploy_all.ps1 pi@192.168.2.17'; exit 1
}
# the machine as one argument: words without quotes can be taken for options of PowerShell
# itself (-p 5000 for -PipelineVariable 5000, and the port would be lost)
$others = @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Machine', 'Root', 'Only', 'Check', 'Yes', 'NoTest' })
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
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath

# the parts of the machine's words that matter for logging in (port, user, jump host,
# identity, -o settings), and the machine; forwards (-L -R -D) and flags such as -N or -t are
# left out (the same as in ssh_run_all.ps1)
$words = @($Machine[0].Trim() -split '\s+')
if ($words[0] -ceq 'ssh') { $words = @($words | Select-Object -Skip 1) }
$login = @(); $destination = ''
for ($i = 0; $i -lt $words.Count; $i++) {
  $word = $words[$i]
  if ($word -cmatch '^-[DLRWwOQS]$') { $i++ }
  elseif ($word -cmatch '^-[DLRWwOQS].') { }
  elseif ($word -cmatch '^-[BbcEeFIiJlmopP]$') { $login += $word, $words[$i + 1]; $i++ }
  elseif ($word -cmatch '^-[BbcEeFIiJlmopP].') { $login += $word }
  elseif ($word -ceq '-4' -or $word -ceq '-6') { $login += $word }
  elseif ($word -like '-*') { }
  elseif (-not $destination) { $destination = $word }
  else { break }
}
if (-not $destination) {
  Write-Host 'Which machine? For example: r_shiny_deploy_all.ps1 pi@192.168.2.17'; exit 1
}
# user@host:port, as ssh_run_all.ps1 names the machines, is user@host -p port for ssh
if ($destination -match '^([^@]+@)?([^:@/]+):([0-9]+)$') {
  $destination = $Matches[1] + $Matches[2]
  $login += '-p', $Matches[3]
}
# the same for scp, which writes the port as -P and the user only before the @, and has no use
# for the other settings
$scpArgs = @(); $scpDestination = $destination
for ($i = 0; $i -lt $login.Count; $i++) {
  $word = $login[$i]
  if ($word -ceq '-p') { $scpArgs += '-P', $login[$i + 1]; $i++ }
  elseif ($word -cmatch '^-p(.+)$') { $scpArgs += '-P', $Matches[1] }
  elseif ($word -ceq '-l') { $scpDestination = $login[$i + 1] + '@' + ($destination -replace '^[^@]*@', ''); $i++ }
  elseif ($word -cmatch '^-[iJoFc]$') { $scpArgs += $word, $login[$i + 1]; $i++ }
  elseif ($word -cmatch '^-[iJoFc].' -or $word -ceq '-4' -or $word -ceq '-6') { $scpArgs += $word }
  elseif ($word -cmatch '^-.$') { $i++ }
}

# the apps: the folders with both app.R and DESCRIPTION, or the ones of -Only
function Test-App([string]$name) {
  $dir = Join-Path $Root $name
  return (Test-Path -LiteralPath (Join-Path $dir 'app.R') -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $dir 'DESCRIPTION') -PathType Leaf)
}
$apps = @(Get-ChildItem -LiteralPath $Root -Directory | Where-Object { Test-App $_.Name } |
    Sort-Object Name | ForEach-Object { $_.Name })
if ($Only) {
  $apps = @()
  foreach ($name in @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ })) {
    if (-not (Test-App $name)) {
      Write-Host "Not an app of $Root (a folder with app.R and DESCRIPTION): $name"; exit 1
    }
    $apps += $name
  }
}
if ($apps.Count -eq 0) {
  Write-Host "No apps in $Root (folders with app.R and DESCRIPTION)"; exit 1
}

# the files an app runs from, as paths inside its folder, sorted: those of app.R, DESCRIPTION,
# NAMESPACE, R/, inst/ and data/ that git does not ignore (all of them outside a git
# repository), without the ones deleted but not yet committed
$parts = 'app.R', 'DESCRIPTION', 'NAMESPACE', 'R', 'inst', 'data'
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
# the R packages a DESCRIPTION names in Imports and Depends, without R and the versions
function Get-Needs([string]$description) {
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
}

$hash = @{}; $neededBy = @{}
foreach ($app in $apps) {
  $hash[$app] = Get-Fingerprint $app
  # pkgload too, which app.R loads the app with
  foreach ($package in @('pkgload') + @(Get-Needs (Join-Path (Join-Path $Root $app) 'DESCRIPTION'))) {
    if ($neededBy.ContainsKey($package)) { $neededBy[$package] += ", $app" } else { $neededBy[$package] = $app }
  }
}
$appsList = $apps -join ','
$packageNames = [string[]]@($neededBy.Keys)
[Array]::Sort($packageNames, [StringComparer]::Ordinal)
$packagesList = $packageNames -join ','

# the part that runs there, packed into one word of letters and digits that every shell passes
# on as it is (gzip, then base64), without the \r of a copy saved with Windows line ends
$bytes = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText((Resolve-Path $serverPart)).Replace("`r", ''))
$memory = New-Object IO.MemoryStream
$gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionMode]::Compress)
$gzip.Write($bytes, 0, $bytes.Length)
$gzip.Close()
$payload = [Convert]::ToBase64String($memory.ToArray())
function Get-Remote([string[]]$arguments) {
  return "bash -c 'bash <(echo $payload | base64 -d | gunzip) $($arguments -join ' ')'"
}

# What the machine has
$state = @(& ssh -T -o ConnectTimeout=10 -o LogLevel=ERROR @login $destination (Get-Remote @('state', $appsList, $packagesList)))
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
$missing = @((Get-Value 'missing') -split ' ' | Where-Object { $_ })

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
if ($missing.Count -gt 0) {
  Write-Host 'R packages the apps need that are not installed for all users there (the apps run as the user shiny):'
  foreach ($package in $missing) { Write-Host ('  {0,-20} {1}' -f $package, $neededBy[$package]) }
}
$also = ''
if ($public) { $also = " and ${public}<app>/" }
Write-Host "Each app is at ${url}<app>/$also"

$would = if ($Check) { 'would copy' } else { '' }
if ($toCopy.Count -eq 0 -and $missing.Count -eq 0) {
  Write-Host 'Nothing to copy: the apps there are the same as here' -ForegroundColor Green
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
    $size = '{0:N1} MB' -f ((Get-Item -LiteralPath $bundle).Length / 1MB)
  }

  if ($Check) {
    if ($toCopy.Count -gt 0) { Write-Host "It would copy $($toCopy.Count) app(s), $size packed" }
    Write-Host 'Nothing was copied (-Check)'
    Write-Host ''
    Write-Banner 'Summary'
    Write-Totals 'apps' $toCopy.Count 0 ($apps.Count - $toCopy.Count) $would
    exit 0
  }
  $install = 0
  if (-not $Yes) {
    if ([Console]::IsInputRedirected) {
      Write-Host 'Not a terminal, so nothing can be asked: add -Yes to copy'; exit 1
    }
    if ($toCopy.Count -gt 0 -and -not (Test-Yes "Copy $($toCopy.Count) app(s), $size packed, to ${hostName}?")) {
      $toCopy = @(); $bundle = '-'
    }
    if ($missing.Count -gt 0 -and (Test-Yes "Install $($missing -join ' ') there for all users (sudo asks for the password there)?")) {
      $install = 1
    }
    if ($toCopy.Count -eq 0 -and $install -eq 0) { Write-Host 'Nothing was copied'; exit 0 }
  } elseif ($missing.Count -gt 0) {
    $install = 1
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

  # in place there, with a terminal there when this window is one, so that sudo can ask there.
  # Called directly, so that what you type reaches ssh. The part there ends with the summary
  $pairs = @(foreach ($app in $toCopy) { "$app=$($hash[$app])" })
  $missingList = '-'
  if ($missing.Count -gt 0) { $missingList = $missing -join ',' }
  $test = 1
  if ($NoTest) { $test = 0 }
  if ([Console]::IsInputRedirected) { $tty = '-T' } else { $tty = '-t' }
  $remote = Get-Remote (@('deploy', $remoteBundle, $install, $missingList, $test, $appsList) + $pairs)
  & ssh $tty -o ConnectTimeout=10 -o LogLevel=ERROR @login $destination $remote
  $code = $LASTEXITCODE
  if ($code -eq 255) {
    Write-Host "ssh could not log in to $($Machine[0]), or lost the connection" -ForegroundColor Red; exit 1
  }
  if ($code -eq 0) { Write-Host ''; Write-Host "Done: ${url}<app>/" -ForegroundColor Green }
  exit $code
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
