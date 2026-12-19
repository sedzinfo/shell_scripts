# The functions that several scripts of this folder share. The scripts load this file
# (it is not run by itself, and it is not on the PATH, like setup\), so a change here
# changes every script that uses the function.

# the folders of the PATH saved in Windows that this window lacks, added to its PATH: a window
# opened before winget installed a program (such as mutool) would not find it, and the script
# would install it again. What this window added to its PATH stays
if ($env:OS -eq 'Windows_NT') {
  $current = @($env:Path -split ';')
  foreach ($scope in 'Machine', 'User') {
    foreach ($entry in @("$([Environment]::GetEnvironmentVariable('Path', $scope))" -split ';')) {
      if ($entry -and $current -notcontains $entry) { $env:Path = "$env:Path;$entry"; $current += $entry }
    }
  }
}

# anything but y/yes is no
function Test-Yes([string]$question) {
  $answer = Read-Host "$question [y/N]"
  return $answer -match '^\s*y(es)?\s*$'
}

# the folder that a script works in: the one given, or Documents\GitHub (where GitHub Desktop puts
# the repositories), or ~\GitHub. It asks until one that exists is given (~ works, and the quotes
# of "Copy as path"), and an empty answer ends the script; the question can be given, such as
# 'Folder to clone into'. Returns its full path, without a slash at the end. The counterpart of
# ask_folder in helpers.sh
function Request-Folder([string]$path, [string]$question = 'Folder with the repositories') {
  if (-not $path) {
    $path = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'GitHub'
    if (-not (Test-Path -LiteralPath $path -PathType Container)) { $path = Join-Path $HOME 'GitHub' }
  }
  $path = $path.Trim().Trim('"') -replace '^~', $HOME
  while (-not ($path -and (Test-Path -LiteralPath $path -PathType Container))) {
    Write-Host "Folder not found: $path"
    # with -NonInteractive Read-Host fails: that quits too, instead of asking forever
    try { $path = Read-Host "$question (empty to quit)" } catch { exit 1 }
    if (-not $path) { exit 1 }
    $path = $path.Trim().Trim('"') -replace '^~', $HOME
  }
  $path = (Resolve-Path -LiteralPath $path).ProviderPath
  # the top of a drive keeps its slash: C: alone is the current folder there
  if ($path -match '[^\\/:][\\/]+$') { $path = $path.TrimEnd('\', '/') }
  return $path
}

# minutes and seconds since a time
function Get-Duration([datetime]$since) {
  $seconds = [int]((Get-Date) - $since).TotalSeconds
  return '{0}m{1:00}s' -f [math]::Floor($seconds / 60), ($seconds % 60)
}

# a size in bytes in the unit that fits it, in steps of 1024: 812 B, 85 KB, 4.8 MB, 1.2 GB. The
# twin of size_text in helpers.sh
function Format-Size([long]$bytes) {
  if ($bytes -lt 1KB) { return "$bytes B" }
  if ($bytes -lt 1MB) { return "$([math]::Floor(($bytes + 512) / 1KB)) KB" }
  $unit = 'MB'; $size = 1MB
  if ($bytes -ge 1GB) { $unit = 'GB'; $size = 1GB }
  $tenths = [math]::Floor(($bytes * 10 + $size / 2) / $size)
  # written from whole numbers, so that the decimal mark is a point in every language
  return "$([math]::Floor($tenths / 10)).$($tenths % 10) $unit"
}

# the size of a drive as lsblk shows it: 931.5G, 256M
function Format-DriveSize([double]$bytes) {
  $units = [ordered]@{ T = 1TB; G = 1GB; M = 1MB; K = 1KB }
  foreach ($unit in $units.Keys) {
    if ($bytes -ge $units[$unit]) {
      return ([math]::Floor($bytes / $units[$unit] * 10 + 0.5) / 10).ToString('0.#', [cultureinfo]::InvariantCulture) + $unit
    }
  }
  return "${bytes}B"
}

# the bytes of the files in a folder and the folders inside it, as folder_bytes in helpers.sh;
# $null when there is no such folder
function Get-FolderSize([string]$path) {
  if (-not (Test-Path -LiteralPath $path -PathType Container)) { return $null }
  return [long](Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
}

# a number with its word, in the plural unless the number is 1: 1 commit, 2 commits; for a
# word that ends in y, 1 repository, 2 repositories; for one that ends in s, x, z, ch or sh,
# 1 branch, 2 branches (case-sensitive, as in helpers.sh)
function Format-Count([int]$n, [string]$word) {
  if ($n -eq 1) { return "1 $word" }
  if ($word -cmatch '[^aeiou]y$') { return "$n $($word.Substring(0, $word.Length - 1))ies" }
  if ($word -cmatch '([sxz]|[cs]h)$') { return "$n ${word}es" }
  return "$n ${word}s"
}

# the title of one part of what a script shows (a repository, package, machine or step, or the
# summary at the end), with a line of 80 # characters above it, as banner in helpers.sh. In
# $color when one is given; $rest follows on the same line, in the usual color
function Write-Banner([string]$title, [string]$color, [string]$rest) {
  Write-Host ('#' * 80)
  if ($color) { Write-Host $title -ForegroundColor $color -NoNewline } else { Write-Host $title -NoNewline }
  Write-Host $rest
}

# a number in a table, right-aligned in $width characters, and in $color unless it is 0
function Write-Number([int]$number, [int]$width, [string]$color) {
  $text = "$number".PadLeft($width)
  if ($number -gt 0) { Write-Host $text -ForegroundColor $color -NoNewline } else { Write-Host $text -NoNewline }
}

# the table at the end of a script that works through several things, such as repositories, as
# totals in helpers.sh: how many there were, how many succeeded, how many failed (they make the
# exit code 1), and for how many nothing was done, as there was nothing to do. $second is the
# title for the ones that succeeded, such as 'would push' in a dry run, and $last the title of
# the last column, 'nothing to do' in a dry run unless one is given.
# r_prepare_all.ps1 sets TOTALS_FILE, to read the numbers of the scripts it runs
function Write-Totals([string]$things, [int]$succeeded, [int]$failed, [int]$nothing, [string]$second, [string]$last) {
  if (-not $last) { $last = if ($second) { 'nothing to do' } else { 'nothing done' } }
  if (-not $second) { $second = 'succeeded' }
  Write-Host "  $things   $second   failed   $last" -ForegroundColor DarkGray
  # each number ends where its title ends
  Write-Host ('  ' + "$($succeeded + $failed + $nothing)".PadLeft($things.Length) + '   ') -NoNewline
  Write-Number $succeeded $second.Length 'Green'
  Write-Host '   ' -NoNewline
  Write-Number $failed 6 'Red'
  Write-Host ('   ' + "$nothing".PadLeft($last.Length))
  if ($env:TOTALS_FILE) { [IO.File]::WriteAllText($env:TOTALS_FILE, "$succeeded $failed $nothing") }
}

# installs a missing program with winget, without asking (its installer may ask for
# administrator approval). A new program is on the PATH of new windows only: this one gets
# it too. Nothing happens where winget is missing
function Install-Program([string]$package) {
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return }
  Write-Host "Installing $package with winget ..."
  winget install --id $package --exact --source winget --silent --accept-package-agreements --accept-source-agreements
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# installs the programs that a script needs, when they are missing, with winget and without asking
# (an installer may ask for administrator approval). Each argument is program:package:what it is
# for. Where winget is missing it only says what to install. The counterpart of check_packages in
# helpers.sh, which asks
function Install-Missing {
  $packages = @(); $lines = @()
  foreach ($entry in $args) {
    $program, $package, $purpose = $entry -split ':', 3
    if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
      $packages += $package
      $lines += '{0,-14} {1,-26} package {2}' -f $program, "($purpose)", $package
    }
  }
  if ($packages.Count -eq 0) { return }
  Write-Host 'Missing:'
  $lines | ForEach-Object { Write-Host "  $_" }
  if (Get-Command winget -ErrorAction SilentlyContinue) {
    foreach ($package in $packages) { Install-Program $package }
  } else {
    Write-Host "Install them with: winget install $($packages -join ' ')"
  }
}

# deletes the temporary files and folders of a script. After Ctrl+C the program that was using
# one holds it for a moment more, and Windows does not delete it until then, so this tries
# again, for up to 5 seconds
function Remove-Temporary([string[]]$paths) {
  foreach ($path in $paths) {
    for ($i = 0; $i -lt 50 -and (Test-Path -LiteralPath $path); $i++) {
      if ($i -gt 0) { Start-Sleep -Milliseconds 100 }
      Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

# Rscript: on the PATH, or where the R installer put it, as it does not add R to the PATH
function Find-Rscript {
  $command = Get-Command Rscript -ErrorAction SilentlyContinue
  if ($command) { return $command.Source }
  foreach ($key in 'HKCU:\SOFTWARE\R-core\R', 'HKLM:\SOFTWARE\R-core\R') {
    $path = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).InstallPath
    if ($path -and (Test-Path -LiteralPath "$path\bin\Rscript.exe")) { return "$path\bin\Rscript.exe" }
  }
  # the newest R in Program Files
  Get-ChildItem "$env:ProgramFiles\R\R-*\bin\Rscript.exe" -ErrorAction SilentlyContinue |
    Sort-Object { [version]($_.Directory.Parent.Name -replace '^R-', '' -replace '[^0-9.]', '') } |
    Select-Object -Last 1 -ExpandProperty FullName
}

# the value of a field of a DESCRIPTION file, as Package or Version; with several fields,
# that of the first of them in the file. Names are matched with their capitals, as R does
function Get-Field([string]$description, [string[]]$fields) {
  foreach ($line in Get-Content -LiteralPath $description) {
    foreach ($field in $fields) {
      if ($line -cmatch "^${field}:\s*(.*?)\s*$") { return $Matches[1] }
    }
  }
}

# the DESCRIPTION files of the R packages in the folder $Root of the script, sorted, as
# package_files in helpers.sh: three levels deep at most, and not inside .git, renv, venv, .venv,
# node_modules or *.Rcheck. Put it in @( ): one file gives a path, not a list
function Get-PackageFile {
  $skip = '^(\.git|renv|venv|\.venv|node_modules|.*\.Rcheck)$'
  Get-ChildItem -LiteralPath $Root -Recurse -Depth 2 -Filter DESCRIPTION -File -ErrorAction SilentlyContinue |
    Where-Object { -not ((Get-Relative $_.DirectoryName) -split '[\\/]' | Where-Object { $_ -match $skip }) } |
    Sort-Object FullName | ForEach-Object { $_.FullName }
}

# the R packages in the folder $Root of the script, sorted by folder: the folder Dir and the Name
# of each. With $names only those whose name, or the name of whose folder, is one of them, as
# wanted in helpers.sh. Put it in @( ): one package gives that package, not a list
function Get-RPackage([string[]]$names) {
  foreach ($file in Get-PackageFile) {
    $name = Get-Field $file 'Package'
    if (-not $name) { continue }
    $dir = Split-Path -Parent $file
    if ($names.Count -gt 0 -and $names -cnotcontains $name -and $names -cnotcontains (Split-Path -Leaf $dir)) { continue }
    [pscustomobject]@{ Dir = $dir; Name = $name }
  }
}

# whether an R package (its folder) is documented with roxygen, as uses_roxygen in helpers.sh:
# its DESCRIPTION names the roxygen2 version, or its NAMESPACE or a help page says roxygen2
# wrote it
function Test-UsesRoxygen([string]$dir) {
  if (Select-String -LiteralPath (Join-Path $dir 'DESCRIPTION') -Pattern '^(RoxygenNote|Config/roxygen2/version):' -CaseSensitive -Quiet) { return $true }
  $files = @(Get-Item -LiteralPath (Join-Path $dir 'NAMESPACE') -ErrorAction SilentlyContinue)
  $man = Join-Path $dir 'man'
  if (Test-Path -LiteralPath $man) { $files += @(Get-ChildItem -LiteralPath $man -File | Where-Object { $_.Extension -ceq '.Rd' }) }
  foreach ($file in $files) {
    if (Select-String -LiteralPath $file.FullName -Pattern 'Generated by roxygen2' -SimpleMatch -Quiet) { return $true }
  }
  return $false
}

# the folder that the pkgdown website of an R package (its folder) is built into, as
# pkgdown_site in helpers.sh: the destination in its pkgdown configuration, where pkgdown looks
# for it, relative to the package, or docs. Nothing for a package without a pkgdown configuration
function Get-PkgdownSite([string]$dir) {
  foreach ($file in '_pkgdown.yml', '_pkgdown.yaml', 'pkgdown/_pkgdown.yml', 'pkgdown/_pkgdown.yaml', 'inst/_pkgdown.yml') {
    $config = Join-Path $dir $file
    if (-not (Test-Path -LiteralPath $config -PathType Leaf)) { continue }
    $destination = Get-Content -LiteralPath $config | Where-Object { $_ -cmatch '^destination:' } |
      Select-Object -First 1 | ForEach-Object { ($_ -creplace '^destination:\s*', '').Trim() -replace '["'']', '' }
    if (-not $destination) { $destination = 'docs' }
    return [IO.Path]::GetFullPath([IO.Path]::Combine($dir, $destination)).TrimEnd('\', '/')
  }
}

# the part of a path inside the folder $Root of the script, as rwf\rwf; the folder's own
# name when the folder itself is the package
function Get-Relative([string]$path) {
  if ($path -eq $Root) { return Split-Path $path -Leaf }
  # the top of a drive, such as C:\, has its slash already
  $inside = $Root.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
  if ($path.StartsWith($inside)) { return $path.Substring($inside.Length) }
  return $path
}

# the top folder of the repository that a folder is in, or the folder itself when it is in none
function Get-Top([string]$dir) {
  $top = git -C $dir rev-parse --show-toplevel 2> $null
  if ($top) { return [IO.Path]::GetFullPath($top) } else { return $dir }
}

# runs the function of the script named $function for each of the items, up to 8 at a time, and
# returns the last thing that each of them returned ($null for none), in the order of the items
# and each as soon as it is ready, so a pipe can show them as they come. They run on threads of
# their own, which have the functions of the script and of this file, but of its variables only
# those named in $variables, and what they change there stays there. The twin of in_order in
# helpers.sh
function Invoke-Parallel([string]$function, [object[]]$items, [string[]]$variables) {
  # a run that fails ends the script: without its answer, what follows would be wrong
  $ErrorActionPreference = 'Stop'
  if ($items.Count -eq 0) { return }
  $state = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
  $files = $PSCommandPath, (Get-Item -LiteralPath "function:$function").ScriptBlock.File
  foreach ($one in Get-ChildItem function: | Where-Object { $_.ScriptBlock.File -in $files }) {
    $state.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry $one.Name, $one.Definition))
  }
  foreach ($name in $variables) {
    $value = Get-Variable -Name $name -ValueOnly
    $state.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry $name, $value, ''))
  }
  $pool = [runspacefactory]::CreateRunspacePool(1, 8, $state, $Host)
  $pool.Open()
  try {
    $runs = foreach ($item in $items) {
      $shell = [powershell]::Create()
      $shell.RunspacePool = $pool
      # a thread starts in the folder that the process started in, not in PowerShell's
      $null = $shell.AddScript('param($folder, $function, $item) Set-Location -LiteralPath $folder; & $function $item')
      $null = $shell.AddArgument((Get-Location).Path).AddArgument($function).AddArgument($item)
      [pscustomobject]@{ Shell = $shell; Handle = $shell.BeginInvoke() }
    }
    foreach ($run in $runs) {
      # in short waits, as Ctrl+C ends the script only between two of them
      while (-not $run.Handle.AsyncWaitHandle.WaitOne(100)) { }
      $returned = @($run.Shell.EndInvoke($run.Handle))
      foreach ($problem in $run.Shell.Streams.Error) { Write-Error -ErrorRecord $problem -ErrorAction Continue }
      $run.Shell.Dispose()
      if ($returned.Count -gt 0) { $returned[-1] } else { $null }
    }
  } finally {
    $pool.Dispose()
  }
}

# runs git with the same arguments in each of the folders, 8 at a time, as starting git takes
# 0.2 seconds on Windows. Returns, in the order of the folders, how each went: its Folder, its
# exit Code, its Output, and what it Said (errors and warnings). They have no window, so git, ssh
# and the Git Credential Manager ask nothing: where they would ask, the command fails. With
# $seconds, a git that takes longer is ended, as a server that does not answer would hold it up
function Invoke-GitAll([string[]]$folders, [string]$arguments, [int]$seconds = 0) {
  # a git that does not start ends the script: the answers after it would be of other folders
  $ErrorActionPreference = 'Stop'
  $git = (Get-Command git -CommandType Application | Select-Object -First 1).Source
  $ssh = if ($env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND } else { 'ssh' }
  $quiet = @{ GIT_TERMINAL_PROMPT = '0'; GCM_INTERACTIVE = 'never'; GIT_SSH_COMMAND = "$ssh -o BatchMode=yes" }
  # whether a git still runs; one that is late is ended, with the programs it started
  $stillRuns = {
    param($run)
    if ($seconds -gt 0 -and $run.Clock.Elapsed.TotalSeconds -ge $seconds -and -not $run.Process.HasExited) {
      cmd /c "taskkill /T /F /PID $($run.Process.Id) > nul 2>&1"
    }
    return -not $run.Process.HasExited
  }
  $runs = @()
  foreach ($folder in $folders) {
    while (@($runs | Where-Object { & $stillRuns $_ }).Count -ge 8) { Start-Sleep -Milliseconds 20 }
    $info = New-Object System.Diagnostics.ProcessStartInfo $git, "-C `"$folder`" $arguments"
    foreach ($name in $quiet.Keys) { $info.EnvironmentVariables[$name] = $quiet[$name] }
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    # read as UTF-8, so that names with Greek or other letters are right
    $info.RedirectStandardOutput = $true; $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.RedirectStandardError = $true; $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [System.Diagnostics.Process]::Start($info)
    # both are read while it runs, so that a long answer cannot hold it up
    $runs += [pscustomobject]@{
      Folder = $folder; Process = $process; Clock = [Diagnostics.Stopwatch]::StartNew()
      Output = $process.StandardOutput.ReadToEndAsync(); Said = $process.StandardError.ReadToEndAsync()
    }
  }
  foreach ($run in $runs) {
    while ($seconds -gt 0 -and (& $stillRuns $run)) { Start-Sleep -Milliseconds 20 }
    $run.Process.WaitForExit()
    [pscustomobject]@{
      Folder = $run.Folder; Code = $run.Process.ExitCode; Output = $run.Output.Result; Said = $run.Said.Result
    }
  }
}

# fetches the repositories whose folders are given, 8 at a time and without asking anything;
# then, one at a time, those that needed a password, a passphrase or a new host key, where ssh
# and git can ask as usual, and the worktrees of one repository that were in each other's way.
# $options are options of git fetch, such as '--prune'. Returns the folders of those that could
# not be fetched; what git said in each folder on its last try (errors, warnings) is then in
# $script:fetchSaid, by folder
$script:fetchSaid = @{}
function Invoke-FetchAll([string[]]$folders, [string]$options) {
  $script:fetchSaid = @{}
  if ($folders.Count -eq 0) { return }
  $activity = "Fetching $(Format-Count $folders.Count 'repository')"
  Write-Progress -Activity $activity
  $fetches = @(Invoke-GitAll $folders "fetch -q $options")
  Write-Progress -Activity $activity -Completed
  foreach ($fetch in $fetches) {
    $script:fetchSaid[$fetch.Folder] = "$($fetch.Said)".TrimEnd()
    if ($fetch.Code -eq 0) { continue }
    if ($fetch.Said -match 'cannot lock ref|Permission denied|Host key verification failed|terminal prompts disabled|could not read (Username|Password)') {
      # again, on its own and in this window, where ssh or git can ask (on Windows not git itself
      # or Git's own ssh, which find the window only when their errors go to it). What it says now,
      # read as UTF-8 as in Invoke-GitAll, replaces what the first try said, also when it works
      $git = (Get-Command git -CommandType Application | Select-Object -First 1).Source
      $info = New-Object System.Diagnostics.ProcessStartInfo $git, "-C `"$($fetch.Folder)`" fetch -q $options"
      $info.UseShellExecute = $false
      $info.RedirectStandardError = $true; $info.StandardErrorEncoding = [Text.Encoding]::UTF8
      $process = [System.Diagnostics.Process]::Start($info)
      $script:fetchSaid[$fetch.Folder] = $process.StandardError.ReadToEnd().TrimEnd()
      $process.WaitForExit()
      if ($process.ExitCode -eq 0) { continue }
    }
    $fetch.Folder
  }
}

# the output of git with -z: its entries, which end in a NUL character. Put it in @( ): one entry
# gives a text, not a list
function Split-Nul($output) {
  return @((@($output) -join "`n") -split "`0" | Where-Object { $_ })
}

# whether a folder of a git repository, or the whole repository, has files in Git LFS, as uses_lfs
# in helpers.sh: files whose filter attribute, from the .gitattributes files of the repository, is
# lfs
function Test-UsesLfs([string]$dir) { return @(git -C $dir ls-files ':(attr:filter=lfs)' 2> $null).Count -gt 0 }

# the token for GitHub: $env:GITHUB_TOKEN, else the GitHub CLI's when it is logged in (gh auth
# login); nothing without either
function Get-GitHubToken {
  if ($env:GITHUB_TOKEN) { return $env:GITHUB_TOKEN }
  if (Get-Command gh -ErrorAction SilentlyContinue) { return (gh auth token 2> $null) }
}

# asks GitHub for https://api.github.com/<path>. Returns the answer, with $script:status 200;
# or $null, with $script:status 404 when GitHub has no such thing, otherwise -1 and the
# reason in $script:apiError. After a token GitHub refuses, its limit of requests, or when it
# cannot be reached, the questions that follow are not asked. A fault of GitHub's (500 and up)
# or of the connection is tried again twice. It sends the token that the script puts in
# $token, as $token = Get-GitHubToken. Once a script loads this file, $token, $status,
# $apiError and $apiStop are the script's own variables too, so a script that asks GitHub uses
# these names for nothing else (r_universe_all.ps1 once lost its $status to this function).
# GitHub redirects the old name of a renamed repository to the new one. PowerShell itself
# would follow without the token (curl keeps it), and a private repository then seemed not
# to exist; so the redirect is followed here, with the token
$script:token = $null; $script:apiError = $null; $script:apiStop = $false; $script:status = 0
function Get-GitHub([string]$path) {
  $script:status = -1
  if ($script:apiStop) { return $null }
  # Windows PowerShell 5.1 does not use TLS 1.2, which GitHub needs, unless told
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  # no progress bar for each answer, in a PowerShell that shows one
  $ProgressPreference = 'SilentlyContinue'
  $headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
  if ($script:token) { $headers.Authorization = "Bearer $($script:token)" }
  $uri = "https://api.github.com/$path"; $moves = 0
  for ($try = 1; $try -le 3; $try++) {
    $moved = ''
    try {
      $answer = Invoke-RestMethod -Uri $uri -Headers $headers -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 0 -ErrorAction SilentlyContinue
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
        if ($code -eq 404) { $script:status = 404; return $null }
        if ($code -eq 401) {
          $script:apiError = 'GitHub did not accept the token ($env:GITHUB_TOKEN, or the GitHub CLI''s: gh auth login)'
          $script:apiStop = $true; return $null
        }
        if ($code -eq 0) {
          # why GitHub could not be reached
          $said = $_.Exception.Message
        } else {
          # what GitHub says, which Windows PowerShell 5.1 does not read when GitHub does not
          # tell its length
          $said = "$($_.ErrorDetails.Message)"
          if (-not $said -and $_.Exception.Response -is [Net.HttpWebResponse]) {
            $said = [IO.StreamReader]::new($_.Exception.Response.GetResponseStream()).ReadToEnd()
          }
          try { $said = "$((ConvertFrom-Json -InputObject $said).message)" } catch { $said = '' }
        }
        if ($code -in 403, 429 -and $said -match 'rate limit') {
          $script:apiError = "GitHub's limit of requests an hour was reached"
          if (-not $script:token) { $script:apiError += ' (60 without a token: gh auth login, or $env:GITHUB_TOKEN)' }
          $script:apiStop = $true; return $null
        }
        if ($try -eq 3 -or ($code -ne 0 -and $code -lt 500)) {
          if ($code -eq 0) {
            $script:apiError = 'GitHub could not be reached'; $script:apiStop = $true
          } else {
            $script:apiError = "GitHub answered $code"
          }
          if ($said) { $script:apiError += ": $said" }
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

# the text written in a color (its name, such as Red; empty: the usual one), padded to the
# width first (0: not padded; right-aligned when the alignment is r), with no line break. The
# twin of cell in helpers.sh
function Write-Cell([string]$text, [int]$width, [string]$color, [string]$align) {
  if ($align -eq 'r') { $padded = $text.PadLeft($width) } else { $padded = $text.PadRight($width) }
  if ($color) { Write-Host $padded -ForegroundColor $color -NoNewline } else { Write-Host $padded -NoNewline }
}

# the arguments as one list, such as a, b, c
function Join-List([string[]]$list) { return ($list -join ', ') }

# whether the text is a whole number: digits only
function Test-Number([string]$text) { return $text -match '^[0-9]+$' }

# the names of the files with an ending, such as pdf, directly in a folder (not those in the
# folders inside it), sorted by letter code. Put it in @( ): a folder with one file gives a name,
# not a list. The twin of file_names in helpers.sh
function Get-FileNames([string]$ending, [string]$folder) {
  $names = [string[]]@(Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -ieq ".$ending" } | ForEach-Object { $_.Name })
  [Array]::Sort($names, [StringComparer]::Ordinal)
  return $names
}
function Get-PdfNames([string]$folder) { return Get-FileNames 'pdf' $folder }

# the number of pages of a PDF, which pdfinfo tells; 0 when it cannot read it
function Get-PageCount([string]$file) {
  $line = pdfinfo $file 2> $null | Where-Object { $_ -match '^Pages:\s+\d+' } | Select-Object -First 1
  if ($line -match '^Pages:\s+(\d+)') { return [int]$Matches[1] }
  return 0
}

# why pdfinfo cannot read a PDF, with the name the message gives it. The errors are read one by
# one, as Out-String adds the line of this script to them in Windows PowerShell
function Get-PdfProblem([string]$file, [string]$name) {
  $said = @(& pdfinfo $file 2>&1 | ForEach-Object { "$_" }) -join ' '
  if ($said -match 'Incorrect password') { return "'$name' needs a password to open." }
  return "pdfinfo cannot read '$name' as a PDF."
}

# the files that a path with * or ? stands for, such as *.pdf or reports\*.pdf, sorted by letter
# code: bash finds them before a script starts, PowerShell leaves it to the script. Each has its
# folder as it was written, or in full when the folder has a wildcard too. Without * or ?, or
# when nothing fits, it is the path itself. Put it in @( ): one file gives a name, not a list
function Expand-Wildcard([string]$path) {
  if ($path -notmatch '[*?]' -or (Test-Path -LiteralPath $path)) { return $path }
  $folder = $path -replace '[^\\/]*$', ''
  # not with -File, which PowerShell refuses on a drive that is not there
  $found = @(Get-ChildItem -Path $path -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })
  if ($found.Count -eq 0) { return $path }
  $files = [string[]]@($found | ForEach-Object { if ($folder -match '[*?[`]') { $_.FullName } else { "$folder$($_.Name)" } })
  [Array]::Sort($files, [StringComparer]::Ordinal)
  return $files
}

# a folder without the slash at its end (but not a drive: C:\)
function Remove-Slash([string]$path) {
  $trimmed = $path.TrimEnd('/', '\')
  if ($trimmed -and $trimmed -notmatch ':$') { return $trimmed }
  return $path
}

# a path made of a folder and a name, without a second slash after a folder such as /; without a
# folder it is the name
function Join-Name([string]$folder, [string]$name) {
  if (-not $folder) { return $name }
  if ($folder.EndsWith('/') -or $folder.EndsWith('\')) { return "$folder$name" }
  return "$folder$([IO.Path]::DirectorySeparatorChar)$name"
}

# the path of a file with the name $name next to the file $file; in the current folder it is the
# name. The twin of beside in helpers.sh
function Join-Beside([string]$file, [string]$name) {
  $folder = Split-Path $file -Parent
  if ($folder -eq '.') { $folder = '' }
  return Join-Name $folder $name
}

# a path in full, also one that does not exist yet
function Get-FullPath([string]$path) {
  return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)
}

# the outputs of a script that are there already: lists them and asks whether to replace them.
# $question can be the question, and $no what is said after a no. Ends the script after a no, and
# without a terminal, where nothing can be asked; returns $true after a y. Not to be called with
# -Yes. The twin of ask_replace in helpers.sh
function Confirm-Replace([string[]]$outputs, [string]$question, [string]$no = 'Nothing was changed') {
  $exists = @($outputs | Where-Object { Test-Path -LiteralPath $_ })
  if ($exists.Count -eq 0) { return $false }
  Write-Host 'Already there:'
  foreach ($file in $exists) { Write-Host "  $file" }
  if ([Console]::IsInputRedirected) {
    Write-Host 'Not a terminal, so nothing can be asked: add -Yes to replace them'; exit 1
  }
  if (-not $question) { $question = "Replace $(Format-Count $exists.Count 'file')?" }
  if (-not (Test-Yes $question)) { Write-Host $no; exit 0 }
  return $true
}

# Four functions for the scripts that compare two files, or the files with the same name in two
# folders (pdf_compare.ps1 and xlsx_compare.ps1), which call them in this order.

# whether two paths are folders ($true) or files ($false); $what is what the files are called,
# such as 'PDF files'. Ends the script when one is not there, or when they are a file and a
# folder. The twin of check_sides in helpers.sh
function Test-TwoFolders([string]$before, [string]$after, [string]$what) {
  foreach ($path in $before, $after) {
    if (-not (Test-Path -LiteralPath $path)) { Write-Host "Error: '$path' not found."; exit 1 }
  }
  $folders = Test-Path -LiteralPath $before -PathType Container
  if ($folders -ne (Test-Path -LiteralPath $after -PathType Container)) {
    Write-Host "Error: give two $what or two folders."; exit 1
  }
  return $folders
}

# the name of the output of a pair, from its second file: _compare before the ending, as
# report_compare.pdf
function Get-CompareName([string]$ending, [string]$file) {
  return ((Split-Path $file -Leaf) -replace "\.$ending`$", '') + "_compare.$ending"
}

# what is compared: an object with Folders (whether they are folders) and Pairs, each with its
# files Before and After, its Title and its Output. $ending is that of the files, such as 'pdf',
# and $what what one is called, such as 'PDF'. For two files the output is NAME_compare.pdf next
# to the second one, or $output; a folder there (or what ends in a slash) gets NAME_compare.pdf.
# Two folders are paired by the names of their files: the outputs go into the folder OutDir, which
# is $output, or the folder compare in the second folder, and the names found in one folder only
# are in OnlyBefore and OnlyAfter. Ends the script when no file has the same name in both folders.
# The twin of pair_up in helpers.sh
function Get-Pairs([bool]$folders, [string]$before, [string]$after, [string]$output, [string]$ending, [string]$what) {
  $found = [pscustomobject]@{ Folders = $folders; Pairs = @(); OnlyBefore = @(); OnlyAfter = @(); OutDir = '' }
  if (-not $folders) {
    $name = Get-CompareName $ending $after
    if (-not $output) {
      $output = Join-Beside $after $name
    } elseif ((Test-Path -LiteralPath $output -PathType Container) -or $output -match '[\\/]$') {
      $output = Join-Name $output $name
    }
    $title = Split-Path $after -Leaf; $first = Split-Path $before -Leaf
    if ($first -cne $title) { $title = "$first -> $title" }
    $found.Pairs = @([pscustomobject]@{ Before = $before; After = $after; Title = $title; Output = $output })
    return $found
  }
  $before = Remove-Slash $before; $after = Remove-Slash $after
  $found.OutDir = if ($output) { Remove-Slash $output } else { Join-Name $after 'compare' }
  # without the ~$ files that Excel keeps next to an open workbook
  $namesBefore = [string[]]@(Get-FileNames $ending $before | Where-Object { $_ -notlike '~$*' })
  $namesAfter = [string[]]@(Get-FileNames $ending $after | Where-Object { $_ -notlike '~$*' })
  # on Windows a file name is the same in small and capital letters, on Linux not
  $same = if ($env:OS -eq 'Windows_NT') { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
  $inBefore = [Collections.Generic.HashSet[string]]::new($namesBefore, $same)
  $inAfter = [Collections.Generic.HashSet[string]]::new($namesAfter, $same)
  foreach ($name in $namesBefore) {
    if ($inAfter.Contains($name)) {
      $found.Pairs += [pscustomobject]@{
        Before = Join-Name $before $name; After = Join-Name $after $name; Title = $name
        Output = Join-Name $found.OutDir (Get-CompareName $ending $name)
      }
    } else {
      $found.OnlyBefore += $name
    }
  }
  $found.OnlyAfter = @($namesAfter | Where-Object { -not $inBefore.Contains($_) })
  if ($found.Pairs.Count -gt 0) { return $found }
  Write-Host "No $what has the same name in both folders."
  if ($found.OnlyBefore.Count -gt 0) { Write-Host "Only in ${before}: $($found.OnlyBefore -join ' ')" }
  if ($found.OnlyAfter.Count -gt 0) { Write-Host "Only in ${after}: $($found.OnlyAfter -join ' ')" }
  exit 1
}

# ends the script when an output of Get-Pairs is one of the files that are compared, or when there
# is a file where the folder of the outputs should be. The twin of check_outputs in helpers.sh
function Assert-Outputs($found) {
  $same = if ($env:OS -eq 'Windows_NT') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
  foreach ($pair in $found.Pairs) {
    if (-not (Test-Path -LiteralPath $pair.Output)) { continue }
    $output = Get-FullPath $pair.Output
    foreach ($file in $pair.Before, $pair.After) {
      if ([string]::Equals($output, (Get-FullPath $file), $same)) {
        Write-Host "Error: the output '$($pair.Output)' is one of the files that are compared."; exit 1
      }
    }
  }
  if ($found.OutDir -and (Test-Path -LiteralPath $found.OutDir -PathType Leaf)) {
    Write-Host "Error: cannot write to '$($found.OutDir)': it is not a folder."; exit 1
  }
}

# compares the pairs of Get-Pairs, each with the function of the script whose name is $compare. It
# gets the two files and the output, and returns an object with Failed, the number of changes
# Changed, and whether it Made an output (1 or 0). Two folders get a banner for each pair, and at
# the end a Summary: the names of the files with and without changes (or what $word calls them),
# of those in one folder only and of those that failed, and the table of totals. Returns how many
# failed. The twin of compare_pairs in helpers.sh
function Compare-Pairs($found, [string]$compare, [string]$word) {
  $made = 0; $nothing = 0; $with = @(); $without = @(); $failed = @(); $first = $true
  foreach ($pair in $found.Pairs) {
    if ($found.Folders) {
      if (-not $first) { Write-Host '' }
      $first = $false
      Write-Banner $pair.Title
    }
    $result = @(& $compare $pair.Before $pair.After $pair.Output)[-1]
    if ($result.Failed) { $failed += $pair.Title; continue }
    if ($result.Made -eq 1) { $made++ } else { $nothing++ }
    if ($result.Changed -gt 0) { $with += $pair.Title } else { $without += $pair.Title }
  }
  if ($found.Folders) {
    Write-Host ''
    Write-Banner 'Summary'
    $width = $word.Length + 11
    $lines = [ordered]@{
      "With $word" = $with; "Without $word" = $without
      'Only in before' = $found.OnlyBefore; 'Only in after' = $found.OnlyAfter
    }
    foreach ($title in $lines.Keys) {
      if ($lines[$title].Count -gt 0) { Write-Host "  $("${title}:".PadRight($width))$($lines[$title] -join ', ')" }
    }
    if ($failed.Count -gt 0) { Write-Host "  $('Failed:'.PadRight($width))$($failed -join ', ')" -ForegroundColor Red }
    Write-Host ''
    Write-Totals 'pairs' $made $failed.Count $nothing
  }
  return $failed.Count
}

# an argument as a program's command line needs it: in double quotes when it has spaces or
# quotes, with the quotes (and the backslashes before them) escaped
function ConvertTo-Argument([string]$value) {
  if ($value -ne '' -and $value -notmatch '[\s"]') { return $value }
  return '"' + (($value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

# starts a program whose output goes to files (Start-Process gives it no terminal, so nothing it
# asks can be answered). Windows PowerShell 5.1 passes arguments to programs in a way of its own
# (it drops empty ones and the quotes inside them), so the command line is written here, the
# same for 5.1 and PowerShell 7. With -Output what it prints goes to that file, and its errors to
# the same name with .err. Returns the process, or with -Wait its exit code
function Start-Program([string]$Program, [string[]]$Arguments, [string]$Output, [switch]$Wait) {
  $start = @{
    FilePath     = $Program
    ArgumentList = (($Arguments | ForEach-Object { ConvertTo-Argument $_ }) -join ' ')
    NoNewWindow  = $true
    PassThru     = $true
  }
  if ($Output) { $start.RedirectStandardOutput = $Output; $start.RedirectStandardError = "$Output.err" }
  $process = Start-Process @start
  $null = $process.Handle   # without it Windows PowerShell 5.1 loses the exit code
  if (-not $Wait) { return $process }
  $process.WaitForExit()
  return $process.ExitCode
}

# what a program printed, and its errors, after Start-Program -Output
function Read-Output([string]$path) {
  $text = ''
  foreach ($part in $path, "$path.err") {
    if (Test-Path -LiteralPath $part) { $text += [IO.File]::ReadAllText($part, [Text.Encoding]::UTF8) }
  }
  return $text
}

# an argument for a program that is called directly (& ssh ...), as only then the terminal is
# the program's. Windows PowerShell 5.1 and PowerShell before 7.3 drop the quotes inside the
# arguments they give to programs; for those, the quotes (and the backslashes before them) are
# escaped here
function Protect-Argument([string]$value) {
  $legacy = $PSVersionTable.PSVersion -lt [version]'7.3' -or
    (Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue) -eq 'Legacy'
  if (-not $legacy) { return $value }
  $value = $value -replace '(\\*)"', '$1$1\"'
  if ($value -match '\s') { $value = $value -replace '(\\+)$', '$1$1' }
  return $value
}

# ssh, and the other $programs of the OpenSSH Client that a script needs, such as ssh-keygen. It
# is a Windows feature: added when missing, after Windows asks for administrator approval. A new
# program is on the PATH of new windows only: this one gets it too. Without it the script ends
function Add-OpenSsh([string[]]$programs = 'ssh') {
  if (@($programs | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) }).Count -gt 0) {
    Write-Host 'Adding the OpenSSH Client (a Windows feature) ...'
    try {
      Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', 'Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
    } catch { }
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  }
  foreach ($program in $programs) {
    if (-not (Get-Command $program -ErrorAction SilentlyContinue)) {
      Write-Host "$program is needed: Settings > System > Optional features > OpenSSH Client"; exit 1
    }
  }
}

# the parts of a line of a list of machines (such as machines.txt) that matter for logging in
# (port, user, jump host, identity, -o settings), as the list Login, and the machine, as
# Destination. Left out are forwards (-L -R -D), which are in the list Skipped, flags such as -N
# or -t, and a command after the machine. PortWarning is the -P 5000 of a line that has one: -P
# is a tag for ~\.ssh\config, and the port is -p (-P is the port of scp). The twin of parse_line
# in helpers.sh
function ConvertFrom-MachineLine([string]$line) {
  $words = @($line.Trim() -split '\s+')
  if ($words[0] -ceq 'ssh') { $words = @($words | Select-Object -Skip 1) }
  $login = @(); $skipped = @(); $destination = ''; $warning = ''
  for ($i = 0; $i -lt $words.Count; $i++) {
    $word = $words[$i]
    if ($word -cmatch '^-[DLRWwOQS]$') { $skipped += "$word $($words[$i + 1])"; $i++ }
    elseif ($word -cmatch '^-[DLRWwOQS].') { $skipped += $word }
    elseif ($word -cmatch '^-[BbcEeFIiJlmopP]$') {
      if ($word -ceq '-P' -and (Test-Number $words[$i + 1])) { $warning = "-P $($words[$i + 1])" }
      $login += $word, $words[$i + 1]; $i++
    }
    elseif ($word -cmatch '^-[BbcEeFIiJlmopP].') { $login += $word }
    elseif ($word -ceq '-4' -or $word -ceq '-6') { $login += $word }
    elseif ($word -like '-*') { }
    elseif (-not $destination) { $destination = $word }
    else { break }
  }
  return [pscustomobject]@{ Login = $login; Destination = $destination; Skipped = $skipped; PortWarning = $warning }
}

# the same for the words that name a machine on a command line, such as pi@192.168.2.17 or
# me@myhost.example.com -p 5000: user@host:port, as ssh_run_all.ps1 names the machines, is
# user@host -p port for ssh. The twin of parse_machine in helpers.sh
function ConvertFrom-MachineName([string]$words) {
  $machine = ConvertFrom-MachineLine $words
  if ($machine.Destination -match '^([^@]+@)?([^:@/]+):([0-9]+)$') {
    $machine.Destination = $Matches[1] + $Matches[2]
    $machine.Login += '-p', $Matches[3]
  }
  return $machine
}

# how ssh understands a machine (ssh -G, so ~\.ssh\config applies): its User, HostName, Port and
# Jump host (empty without one), and its Name, user@host:port, with the jump host, as the same
# address behind two jump hosts is two machines. Nothing when ssh does not understand it. The
# twin of resolve_machine in helpers.sh
function Resolve-Machine($machine) {
  if (-not $machine.Destination) { return $null }
  $out = [IO.Path]::GetTempFileName()
  try {
    if ((Start-Program 'ssh' (@('-G') + $machine.Login + $machine.Destination) -Output $out -Wait) -ne 0) { return $null }
    $settings = @{}; $jump = ''; $via = ''
    foreach ($line in [IO.File]::ReadAllLines($out)) {
      $name, $value = $line -split ' ', 2
      if ($name -in 'user', 'hostname', 'port') { $settings[$name] = $value }
      if ($name -in 'proxyjump', 'proxycommand' -and $value -ne 'none') { $jump = $value; $via = " via $value" }
    }
    return [pscustomobject]@{
      User = $settings.user; HostName = $settings.hostname; Port = $settings.port; Jump = $jump
      Name = "$($settings.user)@$($settings.hostname):$($settings.port)$via"
    }
  } finally {
    Remove-Item -LiteralPath $out, "$out.err" -ErrorAction SilentlyContinue
  }
}

# the machines of a list (a file; setup\ssh_setup_keys.ps1 says how to write it), each once: its
# Login and Destination (see ConvertFrom-MachineLine), its Line, and the Name, User, HostName,
# Port and Jump of Resolve-Machine. Says which lines ssh does not understand, but not with
# -Quiet. Put it in @( ): a list with one machine gives that machine. The twin of read_machines
# in helpers.sh
function Read-MachineList([string]$file, [switch]$Quiet) {
  $seen = @{}; $number = 0
  # .NET reads paths from the folder the process started in, not from PowerShell's
  foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $file).ProviderPath)) {
    $number++
    $line = $line.Trim()
    if (-not $line -or $line.StartsWith('#')) { continue }
    $machine = ConvertFrom-MachineLine $line
    $resolved = Resolve-Machine $machine
    if (-not $resolved) {
      if (-not $Quiet) { Write-Host "line $number is not a machine ssh understands, skipped: $line" -ForegroundColor Yellow }
      continue
    }
    if ($seen.ContainsKey($resolved.Name)) { continue }
    $seen[$resolved.Name] = $true
    [pscustomobject]@{
      Login = $machine.Login; Destination = $machine.Destination; Line = $line; Name = $resolved.Name
      User = $resolved.User; HostName = $resolved.HostName; Port = $resolved.Port; Jump = $resolved.Jump
    }
  }
}

# the command that runs a script of this computer (a file) on another machine, with the
# arguments. The script is packed into one word of letters and digits that every shell passes on
# as it is (gzip, then base64), without the \r of a copy saved with Windows line ends;
# bash <(...) runs it there with the terminal still free for its questions, and for those of
# sudo. Each argument is in single quotes, a ' in it as '\''. The twin of remote_script in
# helpers.sh
function Get-RemoteScript([string]$file, [string[]]$arguments) {
  $text = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $file).ProviderPath).Replace("`r", '')
  $bytes = [Text.Encoding]::UTF8.GetBytes($text)
  $memory = New-Object IO.MemoryStream
  $gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionMode]::Compress)
  $gzip.Write($bytes, 0, $bytes.Length)
  $gzip.Close()
  $command = 'bash -c ''bash <(echo ' + [Convert]::ToBase64String($memory.ToArray()) + ' | base64 -d | gunzip) "$@"'' bash'
  foreach ($word in $arguments) { $command += " '" + ($word -replace "'", "'\''") + "'" }
  return $command
}

# the last line of what a program said, which for ssh is the reason. The ssh of Windows starts
# the reason of a refused connection with "banner exchange: Connection to UNKNOWN port -1: "
function Get-LastLine([string]$text) {
  $last = @($text -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
  return "$last" -replace '^banner exchange: Connection to UNKNOWN port -1: ', ''
}

# why ssh could not log in without asking anything, from what it said: Kind (password, changed,
# unknown or unreachable) and Reason, the words for the person who reads it. ssh must not run
# with LogLevel=ERROR and ConnectTimeout for it: the ssh of Windows then says nothing about a
# refused connection
function Get-LoginFailure([string]$said) {
  if ($said -match 'Permission denied|No more authentication methods') {
    $kind = 'password'; $reason = 'asks for a password'
  } elseif ($said -match 'host key for .* has changed') {
    $kind = 'changed'
    $reason = 'its host key has changed: it has a new system, or another machine answers (if you know why, ssh-keygen -R its address forgets the old key)'
  } elseif ($said -match 'Host key verification failed') {
    $kind = 'unknown'; $reason = 'not known yet: log in once with ssh to confirm its fingerprint'
  } else {
    $kind = 'unreachable'; $reason = "cannot reach it: $(Get-LastLine $said)"
  }
  return [pscustomobject]@{ Kind = $kind; Reason = $reason }
}

# runs a script of this computer (a file) on a machine (see ConvertFrom-MachineName), with the
# arguments. There is a terminal there when the input is one here, so that the script and sudo
# can ask there, but not with -NoTerminal. $LASTEXITCODE is then the exit code of the script, or
# 255, the code of ssh, when ssh could not log in or lost the connection. The twin of run_there
# in helpers.sh
function Invoke-RemoteScript($machine, [string]$file, [string[]]$arguments, [switch]$NoTerminal) {
  $tty = if ($NoTerminal -or [Console]::IsInputRedirected) { '-T' } else { '-t' }
  # LogLevel=ERROR leaves out "Connection to ... closed." at the end
  $words = @($tty, '-o', 'ConnectTimeout=10', '-o', 'LogLevel=ERROR') + $machine.Login +
    @($machine.Destination, (Get-RemoteScript $file $arguments)) | ForEach-Object { Protect-Argument $_ }
  & ssh @words
}

# whether the script at this path has a window of its own, which closes as soon as the script
# ends: Explorer started PowerShell to run it (Run with PowerShell, or a double-click). Not in a
# PowerShell or cmd window, from the Task Scheduler or from another script: then another program
# started PowerShell, or its command line does not name this script
function Test-OwnWindow([string]$path) {
  if ($env:OS -ne 'Windows_NT' -or -not $path) { return $false }
  $line = [Environment]::CommandLine
  if ($line.IndexOf($path, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
  # with -NoExit the window stays open anyway, and with -NonInteractive nothing can be asked
  if ($line -match '\s[-/]no(e|ni)') { return $false }
  $parent = (Get-CimInstance Win32_Process -Filter "ProcessId = $PID").ParentProcessId
  return (Get-Process -Id $parent -ErrorAction SilentlyContinue).ProcessName -eq 'explorer'
}

# Started from Explorer, the script waits for Enter before its window closes, so that what it
# did can be read, however it ended. The scripts it runs have SHELL_SCRIPTS_NO_PAUSE set, so they
# do not wait as well; set it yourself to never wait. The wait runs when PowerShell exits, after
# the script: unlike in bash, an exit in this file would not end the script, so the script is
# not run again from here
if (-not $env:SHELL_SCRIPTS_NO_PAUSE -and (Test-OwnWindow $MyInvocation.PSCommandPath)) {
  $env:SHELL_SCRIPTS_NO_PAUSE = 1
  $null = Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
    Write-Host ''
    $null = Read-Host 'Press Enter to close this window'
  }
}
