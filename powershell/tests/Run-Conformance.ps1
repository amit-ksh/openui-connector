[CmdletBinding()]
param(
    [string]$Case = '',
    [switch]$Verbose2
)
# Runs the official OpenUI 1.0 fixtures: program cases (Level 1) and interactions (Level 2).
# Prints "program N/N" and "interactions N/N". Nonzero exit on any failure.
. (Join-Path $PSScriptRoot 'TestCommon.ps1')
Initialize-TestHelpers

$lines = New-Object 'System.Collections.Generic.List[string]'
$prog = (New-Object OpenUI.Tests.Conformance($script:FixturesDir, $lines)).RunAll($Case, [bool]$Verbose2)
$inter = (New-Object OpenUI.Tests.Interactions($script:FixturesDir, $lines)).RunAll($Case, [bool]$Verbose2)
foreach ($l in $lines) { Write-Host $l }
Write-Host ('program {0}/{1}' -f $prog[0], $prog[1])
Write-Host ('interactions {0}/{1}' -f $inter[0], $inter[1])
if ($prog[0] -ne $prog[1] -or $inter[0] -ne $inter[1]) { exit 1 }
exit 0
