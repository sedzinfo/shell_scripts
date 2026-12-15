# The functions that several scripts of this folder share. The scripts load this file
# (it is not run by itself, and it is not on the PATH, like setup\), so a change here
# changes every script that uses the function.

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

# a number with its word, in the plural unless the number is 1: 1 commit, 2 commits, and
# for a word that ends in y, 1 repository, 2 repositories
function Format-Count([int]$n, [string]$word) {
  if ($n -eq 1) { return "1 $word" }
  if ($word -match '[^aeiou]y$') { return "$n $($word.Substring(0, $word.Length - 1))ies" }
  return "$n ${word}s"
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

# the part of a path inside the folder $Root of the script, as rwf\rwf; the folder's own
# name when the folder itself is the package
function Get-Relative([string]$path) {
  if ($path.StartsWith($Root + [IO.Path]::DirectorySeparatorChar)) { return $path.Substring($Root.Length + 1) }
  if ($path -eq $Root) { return Split-Path $path -Leaf }
  return $path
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
