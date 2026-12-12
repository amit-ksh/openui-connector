# Runs every test script and the ASCII-source check in a fresh child process of the
# current PowerShell edition (works under powershell.exe 5.1 and pwsh 7). Nonzero exit on failure.
#   powershell -NoProfile -File powershell\tools\test.ps1
#   pwsh -NoProfile -File powershell\tools\test.ps1
param([string]$HostExe = '')

$root = Split-Path -Parent $PSScriptRoot
if (-not $HostExe) {
    if ($PSVersionTable.PSEdition -eq 'Core') { $HostExe = (Get-Process -Id $PID).Path } else { $HostExe = 'powershell.exe' }
}
Write-Host ("== PowerShell {0} ({1})" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition)

$failed = 0

# Source files must stay pure ASCII (Windows PowerShell reads BOM-less files as ANSI).
$bad = @()
foreach ($f in (Get-ChildItem -Path $root -Recurse -Include '*.cs', '*.ps1', '*.psm1', '*.psd1')) {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    foreach ($b in $bytes) { if ($b -gt 127) { $bad += $f.FullName; break } }
}
if ($bad.Count -gt 0) { Write-Host ("FAIL ascii: " + ($bad -join ', ')); $failed++ } else { Write-Host 'ascii OK' }

foreach ($t in 'Run-Conformance.ps1', 'Run-Prompt.ps1', 'Run-Net.ps1', 'Run-Wpf.ps1') {
    # WPF needs an STA thread (Run-Wpf.ps1 also re-launches itself with -STA when needed).
    $sta = @(); if ($t -eq 'Run-Wpf.ps1') { $sta = @('-STA') }
    & $HostExe -NoProfile @sta -ExecutionPolicy Bypass -File (Join-Path $root "tests\$t")
    if ($LASTEXITCODE -ne 0) { Write-Host "FAIL $t (exit $LASTEXITCODE)"; $failed++ }
}
if ($failed -gt 0) { Write-Host "$failed test script(s) failed"; exit 1 }
Write-Host 'all tests passed'
exit 0
