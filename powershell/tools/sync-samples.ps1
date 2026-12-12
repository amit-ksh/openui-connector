# Copies the Godot samples (*.oui and recorded *.stream.json) into the module's samples folder.
# process_dashboard.* is PowerShell-specific and is never overwritten. When Python is available
# the stream of process_dashboard.oui is regenerated with tools\make_stream.py (fixed seed).
#   powershell -NoProfile -File powershell\tools\sync-samples.ps1
$ErrorActionPreference = 'Stop'
$psRoot = Split-Path -Parent $PSScriptRoot
$repo = Split-Path -Parent $psRoot
$from = Join-Path $repo 'godot\addons\openui\samples'
$to = Join-Path $psRoot 'OpenUI\samples'
New-Item -ItemType Directory -Force -Path $to | Out-Null
$n = 0
foreach ($f in (Get-ChildItem -Path $from -File | Where-Object { $_.Extension -in '.oui', '.json' })) {
    if ($f.BaseName -like 'process_dashboard*') { continue }
    Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $to $f.Name) -Force
    $n++
}
Write-Host "copied $n sample files from godot\addons\openui\samples"
$oui = Join-Path $to 'process_dashboard.oui'
$stream = Join-Path $to 'process_dashboard.stream.json'
$py = Get-Command python -ErrorAction SilentlyContinue
if ($py -and (Test-Path -LiteralPath $oui)) {
    & $py.Source (Join-Path $repo 'tools\make_stream.py') $oui $stream
    Write-Host 'regenerated process_dashboard.stream.json'
}
