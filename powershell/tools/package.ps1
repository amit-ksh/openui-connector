# Builds dist/openui-powershell-<version>.zip: the OpenUI module folder, ready to unzip into a
# PowerShell module path (or anywhere, then Import-Module .\OpenUI\OpenUI.psd1).
#
#   pwsh -NoProfile -File powershell/tools/package.ps1        (also runs on Windows PowerShell 5.1)
#
# Contents: OpenUI/ (psd1, psm1, Public, src, libraries, samples) plus LICENSE,
# THIRD_PARTY_NOTICES.md and LICENSE-openui inside OpenUI/. Tests and tools are not included.
# Fixed timestamps and sorted order make the build reproducible. Pure ASCII source.
param([string]$OutDir = '')

$ErrorActionPreference = 'Stop'
$ps = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $ps
$mod = Join-Path $ps 'OpenUI'
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$psd1 = [System.IO.File]::ReadAllText((Join-Path $mod 'OpenUI.psd1'))
$m = [regex]::Match($psd1, "ModuleVersion\s*=\s*'([^']+)'")
if (-not $m.Success) { throw 'ModuleVersion not found in OpenUI.psd1' }
$version = $m.Groups[1].Value
$zipPath = Join-Path $OutDir ("openui-powershell-{0}.zip" -f $version)
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# (archive name, source file) pairs
$entries = New-Object System.Collections.Generic.List[object]
$modFull = (Resolve-Path -LiteralPath $mod).Path.TrimEnd('\', '/')
foreach ($f in (Get-ChildItem -LiteralPath $modFull -Recurse -File)) {
    $rel = $f.FullName.Substring($modFull.Length).TrimStart('\', '/').Replace('\', '/')
    if ($rel -match '(^|/)(tests|__pycache__)/' -or $f.Extension -in '.tmp', '.dll') { continue }
    $entries.Add([pscustomobject]@{ Name = "OpenUI/$rel"; Path = $f.FullName })
}
$entries.Add([pscustomobject]@{ Name = 'OpenUI/LICENSE'; Path = (Join-Path $root 'LICENSE') })
$entries.Add([pscustomobject]@{ Name = 'OpenUI/THIRD_PARTY_NOTICES.md'; Path = (Join-Path $root 'THIRD_PARTY_NOTICES.md') })
$entries.Add([pscustomobject]@{ Name = 'OpenUI/LICENSE-openui'; Path = (Join-Path $root 'spec-fixtures/LICENSE-openui') })
$sorted = @($entries | Sort-Object { $_.Name } -CaseSensitive)

$stamp = New-Object System.DateTimeOffset(2026, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
$fs = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::CreateNew)
try {
    $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($e in $sorted) {
            $entry = $zip.CreateEntry($e.Name, [System.IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $stamp
            $s = $entry.Open()
            try { $b = [System.IO.File]::ReadAllBytes($e.Path); $s.Write($b, 0, $b.Length) } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
} finally { $fs.Dispose() }

$z = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    $names = @($z.Entries | ForEach-Object { $_.FullName })
    foreach ($need in 'OpenUI/OpenUI.psd1', 'OpenUI/OpenUI.psm1', 'OpenUI/LICENSE', 'OpenUI/THIRD_PARTY_NOTICES.md', 'OpenUI/LICENSE-openui') {
        if ($names -notcontains $need) { throw "package is missing $need" }
    }
    if (@($names | Where-Object { $_ -match 'tests/' }).Count -gt 0) { throw 'package contains tests' }
    $kb = [int](($z.Entries | Measure-Object Length -Sum).Sum / 1024)
    Write-Host ("built {0}" -f $zipPath)
    Write-Host ("{0} files, {1} KB uncompressed" -f $names.Count, $kb)
} finally { $z.Dispose() }
