# Settings of PSScriptAnalyzer for the .ps1 scripts, which the lint workflow uses:
#   Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
@{
  Severity     = @('Error', 'Warning')
  ExcludeRules = @(
    # the scripts print to the console, in color, for a person to read
    'PSAvoidUsingWriteHost',
    # the names of the functions inside a script say what they do (Get-Volumes, Send-Pings)
    'PSUseSingularNouns',
    # a catch { } skips a step that may fail and does not matter, such as a beep
    'PSAvoidUsingEmptyCatchBlock',
    # functions inside a script, not cmdlets: -Check shows what a script would do, and it asks
    # before it changes anything
    'PSUseShouldProcessForStateChangingFunctions'
  )
  Rules        = @{
    # the scripts run in Windows PowerShell 5.1 and in PowerShell 7
    PSUseCompatibleSyntax = @{
      Enable         = $true
      TargetVersions = @('5.1', '7.0')
    }
  }
}
