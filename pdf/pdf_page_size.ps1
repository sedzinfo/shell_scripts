# .SYNOPSIS
# Prints the page size of a PDF (of its first page, as pdfinfo gives it) in points, inches,
# millimeters and centimeters. Uses pdfinfo (Poppler), installed with winget when missing.
#   pdf_page_size.ps1 file.pdf
# The exit code is 1 if the file is missing or pdfinfo cannot read it.

param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
  [string[]]$Arguments
)

foreach ($arg in $Arguments) {
  if ($arg -like '-*') { Write-Host "Unknown option: $arg (help: pdf_page_size.ps1 -?)"; exit 1 }
}

# the functions that several scripts share
try { . "$PSScriptRoot/../lib/helpers.ps1" } catch { Write-Host $_; exit 1 }

# Check if filename is provided
$File = $Arguments | Select-Object -First 1
if (-not $File) { Write-Host 'Usage: pdf_page_size.ps1 <pdf-file>'; exit 1 }

# Check if the file exists
if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { Write-Host "Error: File '$File' not found."; exit 1 }

if (-not (Get-Command pdfinfo -ErrorAction SilentlyContinue)) {
  Write-Host 'Missing:'
  Write-Host ('  {0,-14} {1,-26} package {2}' -f 'pdfinfo', '(reads PDF files)', 'oschwartz10612.Poppler')
  Install-Program 'oschwartz10612.Poppler'
}
if (-not (Get-Command pdfinfo -ErrorAction SilentlyContinue)) {
  Write-Host 'pdfinfo is missing: winget install oschwartz10612.Poppler, then open a new window'; exit 1
}

$path = (Resolve-Path -LiteralPath $File).ProviderPath
$info = pdfinfo $path 2> $null | Where-Object { $_ -like 'Page size:*' } | Select-Object -First 1
# (an empty result is no string, and -notmatch on it says nothing: hence -not $info)
if (-not $info -or $info -notmatch '^Page size:\s+(\S+) x (\S+)') { Write-Host "Error: pdfinfo cannot read '$File' as a PDF."; exit 1 }
$widthPt = $Matches[1]
$heightPt = $Matches[2]

# Convert from points (72 to the inch), rounded to 2 decimals, with a point as the decimal mark
# in every language
function Convert-Point([string]$pt, [double]$factor) {
  return ([double]$pt / 72 * $factor).ToString('0.00', [cultureinfo]::InvariantCulture)
}

Write-Host "Dimensions for '$File':"
Write-Host "- Points:       $widthPt x $heightPt pt"
Write-Host "- Inches:       $(Convert-Point $widthPt 1) x $(Convert-Point $heightPt 1) in"
Write-Host "- Millimeters:  $(Convert-Point $widthPt 25.4) x $(Convert-Point $heightPt 25.4) mm"
Write-Host "- Centimeters:  $(Convert-Point $widthPt 2.54) x $(Convert-Point $heightPt 2.54) cm"
