# .SYNOPSIS
# Installs a program that comes as an archive to unpack (.zip, .tar.gz, ...), such as the .zip
# of VS Code, for your user alone: no administrator rights are needed. It unpacks the archive
# into %LOCALAPPDATA%\Programs\<name>, puts its bin folder (or, with no bin folder, its own
# folder) on the PATH of your user, and puts it in the Start menu when it has a program named
# like it. The name comes from the folder inside the archive (VSCode-win32-x64 gives vscode),
# or from -Name.
# It shows what it would do and asks first. A copy installed before under the same name is
# replaced, and removed once the new one is in place; a data folder in it (where a portable
# VS Code keeps its settings and extensions) is moved into the new one. A command that is also
# elsewhere on the PATH is shown: that copy is the one that runs when you type its name, as
# this one goes at the end of the PATH.
#   setup\app_archive_install.ps1 "$HOME\Downloads\VSCode-win32-x64-1.151.1.zip"
#   setup\app_archive_install.ps1 -Name vscode FILE    under another name
#   setup\app_archive_install.ps1 -Yes FILE            without asking
#   setup\app_archive_install.ps1 -DryRun FILE         only shows what it would do
#   setup\app_archive_install.ps1 -Remove vscode       takes it away again
# Nothing updates a program installed this way: download the new archive and run this again.
# Close the program first: Windows cannot move a folder whose programs are running. The exit
# code is 1 if a step failed.

param(
  [Parameter(Position = 0)]
  [string]$Archive,
  [string]$Name,
  [string]$Remove,
  [switch]$Yes,
  [switch]$DryRun
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option it does not take stops it here: PowerShell itself puts an unknown -h in $args and
# goes on, and takes --help as the archive
foreach ($arg in @($Archive, $Name, $Remove) + $args) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: app_archive_install.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "One archive at a time (help: app_archive_install.ps1 -?)"; exit 1 }
if ($Remove -and ($Archive -or $Name)) { Write-Host '-Remove takes only the name of the program (help: app_archive_install.ps1 -?)'; exit 1 }
if (-not $Remove -and -not $Archive) {
  Write-Host 'Usage: app_archive_install.ps1 [-Name NAME] [-Yes] [-DryRun] ARCHIVE | -Remove NAME'; exit 1
}

# where the programs and their Start menu entries go: your own folders
$programs = Join-Path $env:LOCALAPPDATA 'Programs'
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'

# a name for a folder of Programs: letters, digits and . _ + -, not starting with a dot
function Test-Name([string]$text) { return $text -match '^[A-Za-z0-9][A-Za-z0-9._+-]*$' }

# the same folder, however it is written: with %USERPROFILE%, a \ at the end, other capitals
function Get-Plain([string]$path) {
  [Environment]::ExpandEnvironmentVariables($path.Trim().Trim('"')).TrimEnd('\')
}

# the PATH of the user as Windows keeps it: with names such as %USERPROFILE% not expanded, and
# of the same kind (REG_EXPAND_SZ), so that writing it back changes nothing else; as
# setup\path_add.ps1 reads and writes it
function Get-UserPath {
  $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
  return [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
}
function Set-UserPath([string]$list) {
  $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
  $kind = if ($null -ne $key.GetValue('Path')) { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
  $key.SetValue('Path', $list, $kind)
  # tells the programs that are running (Explorer, and so the windows it opens) that it changed
  if (-not ('AppArchiveInstall.Broadcast' -as [type])) {
    Add-Type -Namespace AppArchiveInstall -Name Broadcast -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);
'@
  }
  $result = [UIntPtr]::Zero
  $null = [AppArchiveInstall.Broadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
}
# the folders of the user's PATH that are in a program's folder
function Get-PathInto([string]$folder) {
  return @((Get-UserPath) -split ';' | Where-Object { $_.Trim() -and ((Get-Plain $_) + '\').StartsWith("$folder\", [StringComparison]::OrdinalIgnoreCase) })
}

# the Start menu shortcut of a program, if this script made it: it starts a program of its folder
function Test-OwnShortcut([string]$file, [string]$folder) {
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
  $target = (New-Object -ComObject WScript.Shell).CreateShortcut($file).TargetPath
  return $target.StartsWith("$folder\", [StringComparison]::OrdinalIgnoreCase)
}

################################################################################
# -Remove: the program's folder, its PATH entry and its Start menu shortcut
if ($Remove) {
  if (-not (Test-Name $Remove)) { Write-Host "Not a name of $programs`: $Remove"; exit 1 }
  $dest = Join-Path $programs $Remove
  $entries = Get-PathInto $dest
  $shortcuts = @(Get-ChildItem -LiteralPath $startMenu -Filter '*.lnk' -ErrorAction SilentlyContinue |
      Where-Object { Test-OwnShortcut $_.FullName $dest } | ForEach-Object { $_.FullName })
  $there = Test-Path -LiteralPath $dest
  Write-Banner "Removing $Remove"
  if (-not $there -and $entries.Count -eq 0 -and $shortcuts.Count -eq 0) {
    Write-Host "  Not installed: there is no $dest"
    Write-Host ''; Write-Banner 'Summary'; Write-Host 'Nothing to remove'; Write-Host ''
    Write-Totals 'steps' 0 0 3; exit 0
  }
  if ($there) { Write-Host "  folder:     $dest ($(Format-Size (Get-FolderSize $dest)))" }
  foreach ($entry in $entries) { Write-Host "  PATH:       $entry" }
  foreach ($file in $shortcuts) { Write-Host "  Start menu: $file" }
  if (-not $DryRun -and -not $Yes) {
    Write-Host ''
    if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to remove it'; exit 1 }
    if (-not (Test-Yes "Remove $Remove as above?")) { Write-Host 'Nothing was changed'; exit 0 }
  }
  $good = 0; $bad = 0; $none = 0
  if ($DryRun) {
    $good = [int]($entries.Count -gt 0) + [int]($shortcuts.Count -gt 0) + [int]$there
  } else {
    Write-Host ''
    if ($entries.Count -eq 0) { $none++ } else {
      try {
        Set-UserPath ((@((Get-UserPath) -split ';') | Where-Object { $_.Trim() -and $entries -notcontains $_ }) -join ';'); $good++
      } catch { Write-Host "  PATH: $($_.Exception.Message)" -ForegroundColor Red; $bad++ }
    }
    if ($shortcuts.Count -eq 0) { $none++ } else {
      try { Remove-Item -LiteralPath $shortcuts -ErrorAction Stop; $good++ }
      catch { Write-Host "  Start menu: $($_.Exception.Message)" -ForegroundColor Red; $bad++ }
    }
    if (-not $there) { $none++ } else {
      try { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction Stop; $good++ }
      catch { Write-Host "  could not remove all of $dest (is the program running?)" -ForegroundColor Red; $bad++ }
    }
  }
  Write-Host ''
  Write-Banner 'Summary'
  if ($DryRun) { Write-Host 'Dry run: nothing was changed' }
  elseif ($bad -eq 0) { Write-Host "$Remove is removed" -ForegroundColor Green }
  Write-Host ''
  if ($DryRun) { Write-Totals 'steps' $good 0 (3 - $good) 'would do' } else { Write-Totals 'steps' $good $bad $none }
  if ($bad -gt 0) { exit 1 } else { exit 0 }
}

################################################################################
# installing: the archive is unpacked first, in a folder of %TEMP% (on the same drive as
# %LOCALAPPDATA%, so that the folder can be moved there), to see what is in it; the folder
# goes when the script ends, also when nothing was installed
if (-not (Test-Path -LiteralPath $Archive -PathType Leaf)) { Write-Host "Not a file: $Archive"; exit 1 }
$Archive = (Resolve-Path -LiteralPath $Archive).ProviderPath
# the tar of Windows (bsdtar) unpacks a .zip too; the tar of Git, if it comes first on the
# PATH, does not
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
$tmp = Join-Path $env:TEMP "app_archive_install.$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
$unpacked = Join-Path $tmp 'unpacked'
try {
  Write-Banner 'Archive' '' "  $Archive ($(Format-Size (Get-Item -LiteralPath $Archive).Length))"
  Write-Host '  unpacking it to see what is in it...'
  $null = New-Item -ItemType Directory -Path $unpacked -Force
  if (Test-Path -LiteralPath $tar) {
    & $tar -xf $Archive -C $unpacked
    if ($LASTEXITCODE -ne 0) { throw 'tar failed' }
  } elseif ($Archive -match '\.zip$') {
    Expand-Archive -LiteralPath $Archive -DestinationPath $unpacked -ErrorAction Stop
  } else {
    throw 'this Windows has no tar.exe'
  }
} catch {
  Write-Host "  could not unpack it: is it an archive, and is there room on the disk? ($_)" -ForegroundColor Red
  Remove-Temporary $tmp; exit 1
}

# the rest runs in try/finally, so that the unpacked folder goes however the script ends (an
# exit too runs finally)
try {
  # the program's folder: the one folder of the archive, or what the archive holds when it has
  # more than one thing at its top
  $top = @(Get-ChildItem -LiteralPath $unpacked -Force)
  if ($top.Count -eq 0) { Write-Host '  the archive is empty' -ForegroundColor Red; exit 1 }
  if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $prog = $top[0].FullName; $inner = $top[0].Name }
  else { $prog = $unpacked; $inner = Split-Path -Leaf $Archive }
  Write-Host "  $(Format-Size (Get-FolderSize $prog)) in $inner"

  # the name of the program, without the archive's ending, the system, the processor and the
  # version: VSCode-win32-x64-1.151.1 gives VSCode
  $display = $inner -replace '\.(tar\.[a-z0-9]+|tgz|tbz2?|txz|zip)$', ''
  $display = $display -replace '[-_.](win32|win64|windows|win|x64|x86_64|x86-64|amd64|arm64|aarch64|ia32|stable|portable|release)\b', ''
  $display = $display -replace '[-_.]v?[0-9][0-9.]*([-_.].*)?$', ''
  if (-not $Name) { $Name = $display.ToLower() }
  if (-not (Test-Name $Name)) { Write-Host "  no name for it from `"$inner`": give one with -Name" -ForegroundColor Red; exit 1 }
  if (-not $display) { $display = $Name }
  $dest = Join-Path $programs $Name

  ##############################################################################
  # what becomes of Programs\<name>: made, or replaced (with its data folder kept)
  Write-Host ''
  Write-Banner 'Folder'
  $problems = 0; $keepData = $false
  if (Test-Path -LiteralPath $dest -PathType Leaf) {
    Write-Host "  $dest is there and is not a folder: move it away, then run this again" -ForegroundColor Red
    Write-Host ''; Write-Banner 'Summary'; Write-Host 'Nothing was changed'; Write-Host ''
    Write-Totals 'steps' 0 1 0; exit 1
  }
  $replace = Test-Path -LiteralPath $dest
  if ($replace) {
    Write-Host "  $dest is replaced: the copy there, from $((Get-Item -LiteralPath $dest).LastWriteTime.ToString('dd/MM/yyyy')), is removed once the new one is in place"
    if ((Test-Path -LiteralPath "$dest\data" -PathType Container) -and -not (Test-Path -LiteralPath "$prog\data")) {
      $keepData = $true
      Write-Host "  its data folder ($(Format-Size (Get-FolderSize "$dest\data")); settings and extensions, for a portable VS Code) moves into the new copy"
    }
  } else {
    Write-Host "  $dest is made"
  }

  # the commands: the programs of bin, or, with no bin, the program named like the folder; the
  # folder they are in goes on the PATH
  Write-Host ''
  Write-Banner 'Commands' '' '  (on the PATH of your user)'
  $kinds = '.exe', '.cmd', '.bat', '.com'
  $commandFolder = 'bin'
  $commands = @(Get-ChildItem -LiteralPath (Join-Path $prog 'bin') -File -ErrorAction SilentlyContinue | Where-Object { $kinds -contains $_.Extension.ToLower() })
  if ($commands.Count -eq 0) {
    $commandFolder = ''
    $commands = @(Get-ChildItem -LiteralPath $prog -File | Where-Object { $kinds -contains $_.Extension.ToLower() -and $_.BaseName -eq $Name })
  }
  $pathEntry = if ($commandFolder) { Join-Path $dest $commandFolder } else { $dest }
  $onPath = @((Get-UserPath) -split ';' | Where-Object { $_.Trim() -and (Get-Plain $_) -eq $pathEntry }).Count -gt 0
  foreach ($command in $commands) {
    Write-Host ('  {0,-16} {1}' -f $command.BaseName, (Join-Path $pathEntry $command.Name))
    # the same command elsewhere on the PATH: that copy runs, as this one goes at the end
    $other = @(Get-Command -Name $command.BaseName -CommandType Application -All -ErrorAction SilentlyContinue |
        Where-Object { -not $_.Source.StartsWith("$dest\", [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if ($other) {
      Write-Host "    $($command.BaseName) is also $($other.Source): two copies, one name" -ForegroundColor Yellow
      Write-Host "    typing $($command.BaseName) runs that one, which comes first on the PATH" -ForegroundColor Yellow
    }
  }
  if ($commands.Count -eq 0) { Write-Host "  no bin folder and no program called $Name at its top: no command" }
  elseif ($onPath) { Write-Host "  $pathEntry is on your PATH already" }
  else { Write-Host "  $pathEntry goes at the end of your PATH" }

  # the Start menu shortcut: for a program of the top folder named like one of the commands,
  # or like the folder (Code.exe for VS Code)
  Write-Host ''
  Write-Banner 'Start menu'
  $names = @($commands | ForEach-Object { $_.BaseName }) + $Name
  $main = Get-ChildItem -LiteralPath $prog -File -Filter '*.exe' | Where-Object { $names -contains $_.BaseName } | Select-Object -First 1
  $shortcut = Join-Path $startMenu "$display.lnk"
  $menuDo = 'none'
  if (-not $main) {
    Write-Host '  no program named like it at the top of the archive: no Start menu entry'
  } elseif ((Test-Path -LiteralPath $shortcut) -and -not (Test-OwnShortcut $shortcut $dest)) {
    Write-Host "  $shortcut is there already and is not from this script: left alone" -ForegroundColor Red
    $problems++
  } else {
    $menuDo = 'write'
    Write-Host "  `"$display`" in the Start menu starts $(Join-Path $dest $main.Name)"
  }

  ##############################################################################
  # asking, then doing it
  $commandsDo = $commands.Count -gt 0 -and -not $onPath
  $todo = 1 + [int]$commandsDo + [int]($menuDo -eq 'write')
  if (-not $DryRun -and -not $Yes) {
    Write-Host ''
    if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to install it'; exit 1 }
    if (-not (Test-Yes "Install $Name as above?")) { Write-Host 'Nothing was changed'; exit 0 }
  }

  # a step with a problem has failed already, whatever else is done in it
  $good = 0; $bad = $problems; $installed = $false
  if (-not $DryRun) {
    Write-Host ''
    Write-Banner 'Installing'
    # the old copy is moved aside, the new one put in its place, the data folder moved over;
    # the old copy is removed last, and comes back if the new one cannot be put in place
    try {
      $null = New-Item -ItemType Directory -Path $programs -Force
      if ($replace) {
        $old = Join-Path $programs ".$Name.old.$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
        try { Move-Item -LiteralPath $dest -Destination $old -ErrorAction Stop }
        catch { throw 'could not move the old copy aside (is the program running?): nothing was changed' }
        try { Move-Item -LiteralPath $prog -Destination $dest -ErrorAction Stop }
        catch { Move-Item -LiteralPath $old -Destination $dest; throw 'could not put the new copy in place: the old one is back' }
        if ($keepData) {
          try { Move-Item -LiteralPath "$old\data" -Destination "$dest\data" -ErrorAction Stop }
          catch { throw "could not move the data folder over: it is still in $old\data" }
        }
        Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue
      } else {
        Move-Item -LiteralPath $prog -Destination $dest -ErrorAction Stop
      }
      $installed = $true
      Write-Host "  folder: $dest" -ForegroundColor Green; $good++
    } catch {
      Write-Host "  folder: $_" -ForegroundColor Red; $bad++
    }

    if ($commandsDo) {
      if (-not $installed) { Write-Host '  PATH: not changed, as the folder is not in place' -ForegroundColor Red; $bad++ }
      else {
        try {
          Set-UserPath ((@((Get-UserPath).TrimEnd(';')) + $pathEntry | Where-Object { $_.Trim() }) -join ';')
          $env:Path = "$env:Path;$pathEntry"
          Write-Host "  PATH: $pathEntry added" -ForegroundColor Green; $good++
        } catch { Write-Host "  PATH: $($_.Exception.Message)" -ForegroundColor Red; $bad++ }
      }
    }

    if ($menuDo -eq 'write') {
      if (-not $installed) { Write-Host '  Start menu: no entry, as the folder is not in place' -ForegroundColor Red; $bad++ }
      else {
        try {
          $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
          $link.TargetPath = Join-Path $dest $main.Name
          $link.WorkingDirectory = $dest
          $link.Description = "Installed by app_archive_install.ps1 from $(Split-Path -Leaf $Archive)"
          $link.Save()
          Write-Host "  Start menu: $shortcut" -ForegroundColor Green; $good++
        } catch { Write-Host "  Start menu: $($_.Exception.Message)" -ForegroundColor Red; $bad++ }
      }
    }
  }

  Write-Host ''
  Write-Banner 'Summary'
  if ($DryRun) { Write-Host 'Dry run: nothing was changed' }
  elseif ($installed) {
    Write-Host "$Name is installed in $dest" -ForegroundColor Green
    if ($commands.Count -gt 0) { Write-Host "Start it with: $($commands[0].BaseName) (in a new window)" }
    Write-Host 'To update it, download the new archive and run this again; to take it away:'
    Write-Host "  setup\app_archive_install.ps1 -Remove $Name"
  }
  Write-Host ''
  if ($DryRun) { Write-Totals 'steps' $todo $problems (3 - $todo - $problems) 'would do' }
  else { Write-Totals 'steps' $good $bad (3 - $good - $bad) }
  if ($bad -gt 0) { exit 1 } else { exit 0 }
} finally {
  Remove-Temporary $tmp
}
