# .SYNOPSIS
# Sets up RStudio on this computer as this repository keeps it, from the files in the folder
# next to it, setup\rstudio\: the settings (rstudio-prefs.json), and where that folder has
# them keybindings\*.json, snippets\*.snippets, themes\*.rstheme and dictionaries\custom\*.
# RStudio keeps its files in %APPDATA%\RStudio on Windows (RSTUDIO_CONFIG_HOME, which RStudio
# reads too, comes first); on Linux and macOS, in ~/.config/rstudio (XDG_CONFIG_HOME is read).
# The settings file of the repository holds only the choices that suit every computer (theme,
# panes, diagnostics, ...): never paths or programs (git, python, the working folder). They are
# merged into the file of this computer, key by key: the keys of the repository's file are
# set, and the keys only this computer has stay as they are. The other files are copied whole
# when they differ; files only this computer has are left alone. It shows what would change
# (key: old -> new, or a diff) and asks first. A file that is replaced is kept next to it
# (rstudio-prefs.json.2026-12-17_164300.bak) first; one that is a link (into a folder of
# dotfiles, say) is left alone; a settings file that is not valid JSON stops it, changing
# nothing. RStudio is not installed by it: the files are set up anyway, and RStudio uses them
# when it starts.
#   setup\rstudio_setup.ps1             asks first
#   setup\rstudio_setup.ps1 -Yes        without asking
#   setup\rstudio_setup.ps1 -DryRun     only shows what it would do
# Close RStudio first: it writes its settings back when you change one in Tools > Global
# Options, which can undo the new ones, and it reads keybindings, snippets, themes and
# dictionaries when it starts. Running it again changes nothing. When you change your
# settings in RStudio, copy the keys that suit every computer to setup\rstudio\rstudio-prefs.json
# too (document_author, the paths and the Python settings are not kept there, nor Copilot, which
# sends code to GitHub: it is turned on by hand where wanted). The exit code is 1 if a step
# failed.

param(
  [switch]$Yes,
  [switch]$DryRun
)

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# an option or argument it does not take stops it here, before anything is done: PowerShell
# itself puts an unknown -h in $args and goes on
foreach ($arg in $args) {
  if ("$arg" -like '-*') { Write-Host "Unknown option: $arg (help: rstudio_setup.ps1 -?)"; exit 1 }
}
if ($args.Count -gt 0) { Write-Host "Unknown option: $($args[0]) (help: rstudio_setup.ps1 -?)"; exit 1 }

$utf8 = New-Object System.Text.UTF8Encoding($false)
$windows = $env:OS -eq 'Windows_NT'

# the files kept in this repository, and where RStudio looks for its own
$here = Join-Path $PSScriptRoot 'rstudio'
if ($env:RSTUDIO_CONFIG_HOME) {
  $config = $env:RSTUDIO_CONFIG_HOME
} elseif ($windows) {
  $config = Join-Path $env:APPDATA 'RStudio'
} elseif ($env:XDG_CONFIG_HOME) {
  $config = Join-Path $env:XDG_CONFIG_HOME 'rstudio'
} else {
  $config = Join-Path (Join-Path $HOME '.config') 'rstudio'
}
$prefsRepo = Join-Path $here 'rstudio-prefs.json'
$prefs = Join-Path $config 'rstudio-prefs.json'

# a path as it is shown: with ~ for the home folder
function Get-Short([string]$path) {
  $sep = [IO.Path]::DirectorySeparatorChar
  if ($path.StartsWith("$HOME$sep", [StringComparison]::OrdinalIgnoreCase)) { return '~' + $path.Substring($HOME.Length) }
  return $path
}

# the JSON text of a settings file as an object with the settings as properties; $null when
# the text is not valid JSON or not an object. Nothing in a file with only white space: {}
function Read-Settings([string]$path) {
  $text = [IO.File]::ReadAllText($path, $utf8)
  if ($text -notmatch '\S') { return [pscustomobject]@{} }
  try {
    # ConvertFrom-Json of PowerShell 7 also takes a comma after the last setting, and comments
    if ($PSVersionTable.PSVersion.Major -ge 7) { $null = [Text.Json.JsonDocument]::Parse($text) }
    $object = ConvertFrom-Json -InputObject $text -ErrorAction Stop
  } catch { return $null }
  if ($null -eq $object -or $object.GetType().FullName -ne 'System.Management.Automation.PSCustomObject') { return $null }
  return $object
}

# a value as JSON on one line, cut at 60 characters; Windows PowerShell 5.1 escapes ' < > &
function Format-Value($value, [bool]$cut) {
  $json = ConvertTo-Json -InputObject $value -Compress -Depth 20
  $json = $json -replace '\\u0027', "'" -replace '\\u003c', '<' -replace '\\u003e', '>' -replace '\\u0026', '&'
  if ($cut -and $json.Length -gt 60) { $json = $json.Substring(0, 57) + '...' }
  return $json
}

# the parts of a setting as path -> value; a setting that holds a group (panes) in its parts, as
# panes.sidebar_visible
function Get-Leaves($value, [string]$path, $into) {
  if ($value -is [pscustomobject] -and @($value.PSObject.Properties).Count -gt 0) {
    foreach ($property in $value.PSObject.Properties) { Get-Leaves $property.Value "$path.$($property.Name)" $into }
  } else {
    $into[$path] = $value
  }
}

# the lines that differ between two files, as - (the old one) and + (the new one): what is
# left between the lines that both start with and the lines that both end with; at most 40
function Get-Lines([string]$path) {
  $text = [IO.File]::ReadAllText($path, $utf8)
  if ($text -eq '') { return @() }
  $lines = @($text -split "`r?`n")
  if ($lines[-1] -eq '') { $lines = @($lines | Select-Object -SkipLast 1) }
  return $lines
}
function Show-Diff([string]$oldPath, [string]$newPath) {
  $old = @(Get-Lines $oldPath); $new = @(Get-Lines $newPath)
  $start = 0
  while ($start -lt $old.Count -and $start -lt $new.Count -and $old[$start] -ceq $new[$start]) { $start++ }
  $oldEnd = $old.Count; $newEnd = $new.Count
  while ($oldEnd -gt $start -and $newEnd -gt $start -and $old[$oldEnd - 1] -ceq $new[$newEnd - 1]) { $oldEnd--; $newEnd-- }
  $lines = @()
  for ($k = $start; $k -lt $oldEnd; $k++) { $lines += "- $($old[$k])" }
  for ($k = $start; $k -lt $newEnd; $k++) { $lines += "+ $($new[$k])" }
  if ($lines.Count -eq 0) {
    Write-Host '    (only the line endings or the end of the file differ)'
  } else {
    $lines | Select-Object -First 40 | ForEach-Object { Write-Host "    $_" }
    if ($lines.Count -gt 40) { Write-Host "    ... ($($lines.Count) lines in all)" }
  }
}

# whether two files have the same bytes
function Test-Same([string]$a, [string]$b) {
  return (Get-FileHash -LiteralPath $a -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $b -Algorithm SHA256).Hash
}

# the target of a link, nothing for a file or folder that is none
function Get-LinkTarget([string]$path) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and $item.LinkType) { return "$($item.Target)" }
}

# RStudio Desktop is installed, and is running
function Test-RStudioInstalled {
  if (Get-Command rstudio -ErrorAction SilentlyContinue) { return $true }
  if (Test-Path -LiteralPath '/Applications/RStudio.app') { return $true }
  if (Test-Path -LiteralPath '/usr/lib/rstudio/rstudio') { return $true }
  if ($windows) {
    foreach ($root in $env:ProgramFiles, "$env:LOCALAPPDATA\Programs") {
      if ($root -and (Test-Path -LiteralPath "$root\RStudio\rstudio.exe")) { return $true }
      if ($root -and (Test-Path -LiteralPath "$root\RStudio\bin\rstudio.exe")) { return $true }
    }
  }
  return $false
}
function Test-RStudioRunning { return [bool](Get-Process -Name rstudio -ErrorAction SilentlyContinue) }

if (-not (Test-Path -LiteralPath $prefsRepo -PathType Leaf)) {
  Write-Host "The settings are missing: $prefsRepo"; exit 1
}
$repoSettings = Read-Settings $prefsRepo
if ($null -eq $repoSettings) {
  Write-Host "The settings are not a valid JSON object (empty keys, or keys that differ only in case, are not kept): $prefsRepo"; exit 1
}
$repoNames = @($repoSettings.PSObject.Properties.Name)

Write-Host "Comparing the RStudio of this computer with $(Get-Short $here)"
if ($DryRun) { Write-Host 'Dry run: nothing is changed' }

Write-Host ''
Write-Banner 'RStudio'
if (Test-RStudioInstalled) {
  Write-Host '  RStudio is ' -NoNewline; Write-Host 'installed' -ForegroundColor Green
} else {
  Write-Host '  RStudio is ' -NoNewline; Write-Host 'not installed' -ForegroundColor Yellow -NoNewline
  Write-Host ': setup/machine_new.sh installs it on Linux; on Windows,'
  Write-Host '  get it from https://posit.co/download/rstudio-desktop/. The files are set up anyway:'
  Write-Host '  RStudio uses them when it starts'
}
$rstudioRunning = $false
if (Test-RStudioRunning) {
  $rstudioRunning = $true
  Write-Host '  ' -NoNewline; Write-Host 'RStudio is running' -ForegroundColor Yellow -NoNewline
  Write-Host ': close it first (it writes its own settings back, which can'
  Write-Host '  undo the new ones), and start it again after: it reads the other files when it starts'
}

# what becomes of the settings file: nothing, made, merged, or a problem to solve by hand first
Write-Host ''
Write-Banner 'Settings' $null "  (in $(Get-Short $prefs))"
$settingsDo = 'none'; $changes = @(); $computer = $null
$shownPrefs = Get-Short $prefs
$link = Get-LinkTarget $prefs
if ($link) {
  $settingsDo = 'link'
  Write-Host "  $shownPrefs is a link to ${link}: left alone"
} elseif (-not (Test-Path -LiteralPath $prefs)) {
  $settingsDo = 'make'
  Write-Host "  $shownPrefs is missing: it is made with the $(Format-Count $repoNames.Count 'setting') of the repository"
} elseif (-not (Test-Path -LiteralPath $prefs -PathType Leaf)) {
  $settingsDo = 'problem'
  Write-Host "  $shownPrefs is not a file:" -ForegroundColor Red -NoNewline
  Write-Host ' move it away, then run this again'
} else {
  $computer = Read-Settings $prefs
  if ($null -eq $computer) {
    $settingsDo = 'problem'
    Write-Host "  $shownPrefs is not valid JSON, or not a JSON object (empty keys, or keys that differ only in case, are not kept):" -ForegroundColor Red -NoNewline
    Write-Host ' fix it or move it away,'
    Write-Host '  then run this again. Nothing is changed meanwhile'
  } elseif (@($computer.PSObject.Properties).Count -eq 0 -and ([IO.File]::ReadAllText($prefs, $utf8) -notmatch '\S')) {
    $settingsDo = 'make'
    Write-Host "  $shownPrefs is empty: it is made with the $(Format-Count $repoNames.Count 'setting') of the repository"
  } else {
    foreach ($name in $repoNames) {
      $new = $repoSettings.$name
      $current = $computer.PSObject.Properties[$name]
      if ($null -eq $current) {
        $changes += "${name}: (not set) -> $(Format-Value $new $true)"
        continue
      }
      $n = [ordered]@{}; $o = [ordered]@{}
      Get-Leaves $new $name $n
      Get-Leaves $current.Value $name $o
      foreach ($path in (@($n.Keys) + @($o.Keys | Where-Object { -not $n.Contains($_) }))) {
        if ($o.Contains($path) -and $n.Contains($path) -and (Format-Value $o[$path] $false) -ceq (Format-Value $n[$path] $false)) { continue }
        $was = if ($o.Contains($path)) { Format-Value $o[$path] $true } else { '(not set)' }
        $now = if ($n.Contains($path)) { Format-Value $n[$path] $true } else { '(removed)' }
        $changes += "${path}: $was -> $now"
      }
    }
    $onlyHere = @($computer.PSObject.Properties.Name | Where-Object { $repoNames -cnotcontains $_ }) -join ', '
    if ($changes.Count -eq 0) {
      Write-Host "  $shownPrefs has the $(Format-Count $repoNames.Count 'setting') of the repository"
    } else {
      $settingsDo = 'merge'
      Write-Host "  $shownPrefs differs (key: old -> new):"
      $changes | ForEach-Object { Write-Host "    $_" }
    }
    if ($onlyHere) {
      Write-Host '  Only this computer has these, so they stay as they are:'
      Write-Host "    $onlyHere"
    }
    if ($settingsDo -eq 'merge') { Write-Host "  The old file is kept as $shownPrefs.<date and time>.bak" }
  }
}

# the other files of the repository: keybindings, snippets, themes, the custom dictionary
Write-Host ''
Write-Banner 'Files' $null '  (keybindings, snippets, themes, dictionaries)'
$groups = @(@('keybindings', '*.json'), @('snippets', '*.snippets'), @('themes', '*.rstheme'), @('dictionaries/custom', '*'))
$names = @(); $fileDo = @(); $filesProblem = 0
if ($settingsDo -eq 'problem') {
  Write-Host '  nothing is copied until the settings file is solved'
} else {
  foreach ($group in $groups) {
    $folder = Join-Path $here $group[0]
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { continue }
    $found = @(Get-ChildItem -LiteralPath $folder -File -Filter $group[1] | Where-Object { -not $_.Name.StartsWith('.') } | ForEach-Object { $_.Name })
    [Array]::Sort($found, [StringComparer]::Ordinal)
    foreach ($file in $found) { $names += "$($group[0])/$file" }
  }
  foreach ($name in $names) {
    $from = Join-Path $here $name; $to = Join-Path $config $name
    $linkTo = Get-LinkTarget $to
    if ($linkTo) {
      $fileDo += 'link'
      Write-Host "  ${name}: $(Get-Short $to) is a link to ${linkTo}: left alone"
    } elseif (-not (Test-Path -LiteralPath $to)) {
      $fileDo += 'make'
      Write-Host "  ${name}: is missing: it is copied"
    } elseif (-not (Test-Path -LiteralPath $to -PathType Leaf)) {
      $fileDo += 'problem'; $filesProblem = 1
      Write-Host "  ${name}: " -NoNewline
      Write-Host "$(Get-Short $to) is not a file:" -ForegroundColor Red -NoNewline
      Write-Host ' move it away, then run this again'
    } elseif (Test-Same $from $to) {
      $fileDo += 'none'
      Write-Host "  ${name}: is as in the repository"
    } else {
      $fileDo += 'replace'
      Write-Host "  ${name}: differs (- what it has, + what it gets):"
      Show-Diff $to $from
      Write-Host "  It is replaced, and the old one kept as $name.<date and time>.bak"
    }
  }
  if ($filesProblem -eq 1) {
    Write-Host '  ' -NoNewline; Write-Host 'no file is copied' -ForegroundColor Red -NoNewline; Write-Host ' until the one above is solved'
  }
  if ($names.Count -eq 0) { Write-Host '  the repository keeps no keybindings, snippets, themes or dictionaries' }
}

# the steps there is something to do in, and the steps that cannot be done
$todo = @()
if ($settingsDo -in 'make', 'merge') { $todo += 'settings' }
# one file that cannot be solved holds the whole step back
if ($filesProblem -eq 0 -and (($fileDo -contains 'make') -or ($fileDo -contains 'replace'))) { $todo += 'files' }
$problems = $filesProblem
if ($settingsDo -eq 'problem') { $problems++; $todo = @() }

if ($todo.Count -gt 0 -and -not $DryRun -and -not $Yes) {
  Write-Host ''
  if ([Console]::IsInputRedirected) { Write-Host 'Not a terminal, so nothing can be asked: add -Yes to set it up'; exit 1 }
  if (-not (Test-Yes 'Set up RStudio as above?')) { Write-Host 'Nothing was changed'; exit 0 }
}

# the steps that went well and those that failed, for the table at the end
$good = 0; $bad = 0; $changed = $false
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'

# a file put in place: written next to its place first and then moved over it, so that it is
# never half written; the one it replaces is copied first. $kind is file (copy $from) or
# prefs (the merged settings), $label what it is called
function Write-Place([string]$kind, [string]$from, [string]$to, [string]$label) {
  $backup = ''
  try {
    New-Item -ItemType Directory -Path (Split-Path -Parent $to) -Force -ErrorAction Stop | Out-Null
  } catch {
    Write-Host "  ${label}: could not make the folder of $(Get-Short $to)" -ForegroundColor Red; return $false
  }
  if ((Test-Path -LiteralPath $to -PathType Leaf) -and ($kind -eq 'file' -or ([IO.File]::ReadAllText($to, $utf8) -match '\S'))) {
    $backup = "$to.$stamp.bak"; $n = 0
    # a backup is never overwritten: a run in the same second gets .1, .2, ...
    while (Test-Path -LiteralPath $backup) { $n++; $backup = "$to.$stamp.$n.bak" }
    try { Copy-Item -LiteralPath $to -Destination $backup -ErrorAction Stop } catch {
      Write-Host "  ${label}: could not keep a copy of $(Get-Short $to): it is as it was" -ForegroundColor Red; return $false
    }
  }
  $tmp = "$to.$([IO.Path]::GetRandomFileName())"
  try {
    if ($kind -eq 'file') {
      Copy-Item -LiteralPath $from -Destination $tmp -ErrorAction Stop
    } else {
      [IO.File]::WriteAllText($tmp, (Get-MergedSettings), $utf8)
    }
    # the file that is replaced keeps its mode (a private one stays private); Windows has none
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) {
      try {
        $mode = if (Test-Path -LiteralPath $to -PathType Leaf) { [IO.File]::GetUnixFileMode($to) } else { [IO.UnixFileMode]'UserRead, UserWrite, GroupRead, OtherRead' }
        [IO.File]::SetUnixFileMode($tmp, $mode)
      } catch { Write-Verbose 'the mode could not be kept' }
    }
    Move-Item -LiteralPath $tmp -Destination $to -Force -ErrorAction Stop
  } catch {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    Write-Host "  ${label}: could not write $(Get-Short $to)" -ForegroundColor Red; return $false
  }
  Write-Host "  ${label}: $(Get-Short $to) is as it should be" -ForegroundColor Green
  if ($backup) { Write-Host "  the old one is in $(Get-Short $backup)" }
  return $true
}
# the settings of the computer with those of the repository set, as JSON with a line at the end
function Get-MergedSettings {
  $merged = $repoSettings
  if ($computer -and @($computer.PSObject.Properties).Count -gt 0) {
    $merged = $computer
    foreach ($name in $repoNames) {
      if ($null -eq $merged.PSObject.Properties[$name]) {
        $merged | Add-Member -NotePropertyName $name -NotePropertyValue $repoSettings.$name
      } else {
        $merged.$name = $repoSettings.$name
      }
    }
  }
  $json = ConvertTo-Json -InputObject $merged -Depth 20
  # 4 spaces a level, as RStudio and the bash twin write them (PowerShell 7 uses 2)
  if ($PSVersionTable.PSVersion.Major -ge 7) { $json = [regex]::Replace($json, '(?m)^( +)', { param($m) $m.Value + $m.Value }) }
  return $json + "`n"
}

if ($todo.Count -gt 0 -and -not $DryRun) {
  Write-Host ''
  Write-Banner 'Setting up'
  if ($todo -contains 'settings') {
    if (Write-Place 'prefs' $prefsRepo $prefs 'settings') { $good++; $changed = $true } else { $bad++ }
  }
  if ($todo -contains 'files') {
    $failed = $false
    for ($i = 0; $i -lt $names.Count; $i++) {
      if ($fileDo[$i] -in 'make', 'replace') {
        if (Write-Place 'file' (Join-Path $here $names[$i]) (Join-Path $config $names[$i]) $names[$i]) { $changed = $true } else { $failed = $true }
      }
    }
    if ($failed) { $bad++ } else { $good++ }
  }
}

Write-Host ''
Write-Banner 'Summary'
$links = @($fileDo | Where-Object { $_ -eq 'link' }).Count + $(if ($settingsDo -eq 'link') { 1 } else { 0 })
if ($todo.Count -eq 0 -and $problems -eq 0 -and $links -gt 0) {
  Write-Host 'Nothing was changed: links were left alone, and what is behind them was not compared'
} elseif ($todo.Count -eq 0 -and $problems -eq 0) {
  Write-Host "RStudio is set up as in $(Get-Short $here): nothing to do"
} elseif ($DryRun) {
  Write-Host 'Dry run: nothing was changed'
} elseif ($bad + $problems -gt 0) {
  Write-Host 'Something failed or needs your action:' -ForegroundColor Red -NoNewline; Write-Host ' see above'
  if ($changed) { Write-Host 'What was written is read when RStudio starts' }
} elseif ($changed) {
  if ($rstudioRunning) {
    Write-Host 'RStudio was running: close it and start it again, to read the new files'
  } else {
    Write-Host 'The settings and files are read when RStudio starts'
  }
}
Write-Host ''
# two steps: settings, files; in a dry run, those there is something to do in
if ($DryRun) {
  Write-Totals 'steps' $todo.Count $problems (2 - $todo.Count - $problems) 'would do'
} else {
  Write-Totals 'steps' $good ($bad + $problems) (2 - $good - $bad - $problems)
}
if ($bad + $problems -eq 0) { exit 0 } else { exit 1 }
