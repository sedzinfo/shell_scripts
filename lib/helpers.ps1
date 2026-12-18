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

# minutes and seconds since a time
function Get-Duration([datetime]$since) {
  $seconds = [int]((Get-Date) - $since).TotalSeconds
  return '{0}m{1:00}s' -f [math]::Floor($seconds / 60), ($seconds % 60)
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
# exit code 1), and for how many nothing was done, as there was nothing to do. A dry run gives
# $would, such as 'would push': the title for the ones it would have done something to.
# r_prepare_all.ps1 sets TOTALS_FILE, to read the numbers of the scripts it runs
function Write-Totals([string]$things, [int]$succeeded, [int]$failed, [int]$nothing, [string]$would) {
  $second = 'succeeded'; $last = 'nothing done'
  if ($would) { $second = $would; $last = 'nothing to do' }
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
  if ($path.StartsWith($Root + [IO.Path]::DirectorySeparatorChar)) { return $path.Substring($Root.Length + 1) }
  if ($path -eq $Root) { return Split-Path $path -Leaf }
  return $path
}

# runs git with the same arguments in each of the folders, 8 at a time, as starting git takes
# 0.2 seconds on Windows. Returns, in the order of the folders, how each went: its Folder, its
# exit Code, its Output, and what it Said (errors and warnings). The git commands get $variables
# as environment variables. They have no window, so they must not ask anything
function Invoke-GitAll([string[]]$folders, [string]$arguments, [hashtable]$variables = @{}) {
  # a git that does not start ends the script: the answers after it would be of other folders
  $ErrorActionPreference = 'Stop'
  $git = (Get-Command git -CommandType Application | Select-Object -First 1).Source
  $runs = @()
  foreach ($folder in $folders) {
    while (@($runs | Where-Object { -not $_.Process.HasExited }).Count -ge 8) { Start-Sleep -Milliseconds 20 }
    $info = New-Object System.Diagnostics.ProcessStartInfo $git, "-C `"$folder`" $arguments"
    foreach ($name in $variables.Keys) { $info.EnvironmentVariables[$name] = $variables[$name] }
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    # read as UTF-8, so that names with Greek or other letters are right
    $info.RedirectStandardOutput = $true; $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.RedirectStandardError = $true; $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [System.Diagnostics.Process]::Start($info)
    # both are read while it runs, so that a long answer cannot hold it up
    $runs += [pscustomobject]@{
      Folder = $folder; Process = $process
      Output = $process.StandardOutput.ReadToEndAsync(); Said = $process.StandardError.ReadToEndAsync()
    }
  }
  foreach ($run in $runs) {
    $run.Process.WaitForExit()
    [pscustomobject]@{
      Folder = $run.Folder; Code = $run.Process.ExitCode; Output = $run.Output.Result; Said = $run.Said.Result
    }
  }
}

# fetches the repositories whose folders are given, 8 at a time and without asking anything;
# then, one at a time, those that needed a password, a passphrase or a new host key, where ssh
# and git can ask as usual, and the worktrees of one repository that were in each other's way.
# Returns the folders of those that could not be fetched; what git said in each folder on its
# last try (errors, warnings) is then in $script:fetchSaid, by folder
$script:fetchSaid = @{}
function Invoke-FetchAll([string[]]$folders) {
  $script:fetchSaid = @{}
  if ($folders.Count -eq 0) { return }
  $activity = "Fetching $(Format-Count $folders.Count 'repository')"
  Write-Progress -Activity $activity
  # no question from git, from ssh, or in a window of the Git Credential Manager
  $ssh = if ($env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND } else { 'ssh' }
  $quiet = @{ GIT_TERMINAL_PROMPT = '0'; GCM_INTERACTIVE = 'never'; GIT_SSH_COMMAND = "$ssh -o BatchMode=yes" }
  $fetches = @(Invoke-GitAll $folders 'fetch -q' $quiet)
  Write-Progress -Activity $activity -Completed
  foreach ($fetch in $fetches) {
    $script:fetchSaid[$fetch.Folder] = "$($fetch.Said)".TrimEnd()
    if ($fetch.Code -eq 0) { continue }
    if ($fetch.Said -match 'cannot lock ref|Permission denied|Host key verification failed|terminal prompts disabled|could not read (Username|Password)') {
      # again, on its own and in this window, where ssh or git can ask (on Windows not git itself
      # or Git's own ssh, which find the window only when their errors go to it). What it says now,
      # read as UTF-8 as in Invoke-GitAll, replaces what the first try said, also when it works
      $git = (Get-Command git -CommandType Application | Select-Object -First 1).Source
      $info = New-Object System.Diagnostics.ProcessStartInfo $git, "-C `"$($fetch.Folder)`" fetch -q"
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

# the names of the PDF files directly in a folder (not those in the folders inside it), sorted
# by letter code. Put it in @( ): a folder with one file gives a name, not a list
function Get-PdfNames([string]$folder) {
  $names = [string[]]@(Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.Extension -ieq '.pdf' } | ForEach-Object { $_.Name })
  [Array]::Sort($names, [StringComparer]::Ordinal)
  return $names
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

# a path made of a folder and a name, without a second slash after a folder such as /
function Join-Name([string]$folder, [string]$name) {
  if (-not $folder) { return $name }
  if ($folder.EndsWith('/') -or $folder.EndsWith('\')) { return "$folder$name" }
  return "$folder$([IO.Path]::DirectorySeparatorChar)$name"
}

# a path in full, also one that does not exist yet
function Get-FullPath([string]$path) {
  return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)
}

# the parts of a line of a list of machines (such as machines.txt) that matter for logging in
# (port, user, jump host, identity, -o settings), and the machine; forwards (-L -R -D), flags
# such as -N or -t, and a command after the machine are left out. The twin of parse_line in
# helpers.sh: Login is the list of arguments, Destination the machine
function ConvertFrom-MachineLine([string]$line) {
  $words = @($line.Trim() -split '\s+')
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
  return [pscustomobject]@{ Login = $login; Destination = $destination }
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
