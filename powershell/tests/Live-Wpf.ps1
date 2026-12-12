# OPT-IN live end-to-end test against a real model. Not part of tools\test.ps1 / CI.
#
#   bash tools/live_test.sh powershell
#   $env:NEBIUS_API_KEY = '...'; powershell -NoProfile -STA -File powershell\tests\Live-Wpf.ps1   (or pwsh)
#
# Runs the real module: Show-OpenUI -Provider Nebius with the demo tools, the model's stream through the
# real LlmClient, runtime and WPF reconciler (window off screen). Then it presses a Stop button and
# checks that stop_process ran (the demo tool is a dry run: nothing is stopped). The stream is
# recorded to OpenUI\samples\live\ when the program has zero diagnostics. Hard failures: API error, nothing rendered, no Stop call.
# Program diagnostics and node identity are measured and reported. The key is never printed.
param([switch]$NoRelaunch)
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and -not $NoRelaunch) {
    $exe = if ($PSVersionTable.PSEdition -eq 'Core') { (Get-Process -Id $PID).Path } else { 'powershell.exe' }
    & $exe -NoProfile -STA -ExecutionPolicy Bypass -File $MyInvocation.MyCommand.Path -NoRelaunch
    exit $LASTEXITCODE
}
Set-StrictMode -Version 2.0
$psRoot = Split-Path -Parent $PSScriptRoot
if (-not $env:NEBIUS_API_KEY -and -not $env:OPENUI_API_KEY) {
    Write-Host 'SKIP Live-Wpf: no API key (set NEBIUS_API_KEY or OPENUI_API_KEY)'
    exit 0
}
Import-Module (Join-Path $psRoot 'OpenUI\OpenUI.psd1') -Force

$prompt = 'Dashboard of the top 10 processes by memory with a total, a table, a bar chart and a Stop button per process'
$liveDir = Join-Path $psRoot 'OpenUI\samples\live'
New-Item -ItemType Directory -Force -Path $liveDir | Out-Null
$finalPath = Join-Path $liveDir 'process_dashboard.stream.json'
$recPath = $finalPath + '.tmp'   # raw recording; becomes the sample only when the program is error free
$failures = New-Object System.Collections.ArrayList
function Fail([string]$what) { [void]$failures.Add($what); Write-Host "  FAIL $what" }

$m = [ordered]@{ scenario = ('ps ' + $PSVersionTable.PSEdition); ttft_ms = -1; first_control_ms = -1; total_ms = -1; chunks = 0; reconciles = 0
    identity_kept = $false; errors = 0; interaction = ''; api_error = '' }
$h = $null
try {
    Register-OpenUIDemoTools   # stop_process is a dry run
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $h = Show-OpenUI -Provider Nebius -Prompt $prompt -Offscreen -AutoConfirm Allow -Record $recPath -PassThru
    $marked = $false
    # Show-OpenUI returns right after the request starts: times are measured from here (setup, window and
    # library load are not model latency).
    $sw.Restart()
    while ($sw.Elapsed.TotalSeconds -lt 120) {
        $now = [int]$sw.ElapsedMilliseconds
        if ($m.ttft_ms -lt 0 -and $h.FirstChunkMs -ge 0) { $m.ttft_ms = [int]$h.FirstChunkMs }
        if ($m.first_control_ms -lt 0 -and $h.TextDump().Length -gt 0) { $m.first_control_ms = $now }
        if (-not $marked -and $h.MarkFirstControl()) { $marked = $true }
        if (-not $h.IsBusy -and $now -gt 300) { break }
        Start-Sleep -Milliseconds 25
    }
    [void]$h.WaitIdle(5000)
    $m.total_ms = [int]$sw.ElapsedMilliseconds
    Start-Sleep -Milliseconds 400   # the last reconcile pass
    if ($h.Status -like 'Failed*') { $m.api_error = $h.Status; Fail ('generation failed: ' + $h.Status) }
    $m.chunks = $h.RecordedChunks
    $m.reconciles = $h.ReconcileCount
    $m.identity_kept = $marked -and $h.FirstControlKept()
    $diag = @($h.Diagnostics)
    $m.errors = $diag.Count
    $dump = $h.TextDump()
    if ($dump.Length -lt 40) { Fail 'nothing was rendered' }
    if ($h.Source -notmatch 'Stop') { Fail 'the program has no Stop button' }

    # Interaction: press a Stop button; the tool must be called (dry run, after the automatic confirmation).
    $labels = @($dump -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^(Stop|Kill|End)\b' -and $_.Length -le 24 } | Select-Object -Unique)
    $label = ''
    $stateBefore = $h.StateJson
    foreach ($l in $labels) { if ($h.Press($l)) { $label = $l; break } }
    if ($label -eq '') { Fail ("no enabled Stop button (candidates: " + ($labels -join ', ') + ')') }
    else {
        $until = [DateTime]::UtcNow.AddSeconds(8)
        $calls = @()
        while ([DateTime]::UtcNow -lt $until) {
            $calls = @($h.ToolLog | Where-Object { $_ -like 'stop_process*' })
            if ($calls.Count -gt 0) { break }
            Start-Sleep -Milliseconds 100
        }
        if ($calls.Count -eq 0 -and $h.StateJson -ne $stateBefore) {
            # A two-step design: the button opened a confirmation (Modal) instead of calling the tool.
            $m.interaction = "press '$label': opened a confirmation step (state changed)"
        }
        elseif ($calls.Count -eq 0) {
            Fail "pressing '$label' did not call stop_process (tool log: $(@($h.ToolLog) -join ' | '))"
            Write-Host $h.Source.Substring(0, [Math]::Min(3500, $h.Source.Length))
        }
        else {
            $m.interaction = "press '$label': " + ($calls[0] -replace '\s+ok$', ' ok')
            Start-Sleep -Milliseconds 500
            if ($h.TextDump() -match 'Dry run') { $m.interaction += '; dry-run result shown' }
        }
    }
    # Samples: recording shifted so the replay starts at once, plus the final program.
    if (($diag.Count -gt 0 -or $m.interaction -eq '') -and (Test-Path -LiteralPath $recPath)) {
        Remove-Item -LiteralPath $recPath   # the offline tests parse every recording: keep only error-free ones
        Write-Host '  (sample not saved: errors or the Stop button did not work)'
    }
    elseif (Test-Path -LiteralPath $recPath) {
        $ev = [OpenUI.Core.Json]::Parse([System.IO.File]::ReadAllText($recPath))
        $t0 = 0.0
        if ($ev.Count -gt 0) { $t0 = [double]$ev[0].Get('t') }
        foreach ($e in $ev) { $e.Set('t', [Math]::Floor([double]$e.Get('t') - $t0)) }
        [System.IO.File]::WriteAllText($finalPath, [OpenUI.Core.Json]::Stringify($ev), (New-Object System.Text.UTF8Encoding($false)))
        Remove-Item -LiteralPath $recPath
        $src = ($h.Source -replace '(?m)^```.*$', '').Trim() + "`n"
        [System.IO.File]::WriteAllText((Join-Path $liveDir 'process_dashboard.oui'), $src, (New-Object System.Text.UTF8Encoding($false)))
    }
}
catch { Fail ('exception: ' + $_.Exception.Message) }
finally {
    if ($h -and $h.IsOpen) { $h.Close(); [void]$h.WaitForClose(5000) }
}
Write-Host ('LIVE_RESULT ' + (ConvertTo-Json $m -Compress))
Write-Host ''
Write-Host ('{0,-14} {1,-9} {2,-9} {3,-9} {4,-7} {5,-10} {6,-9} {7,-6} {8}' -f 'powershell', 'ttft_ms', 'ctrl_ms', 'total_ms', 'chunks', 'reconciles', 'identity', 'errors', 'interaction')
Write-Host ('{0,-14} {1,-9} {2,-9} {3,-9} {4,-7} {5,-10} {6,-9} {7,-6} {8}' -f $m.scenario, $m.ttft_ms, $m.first_control_ms, $m.total_ms, $m.chunks, $m.reconciles, $m.identity_kept, $m.errors, $m.interaction)
if ($m.errors -gt 0 -and $h) { Write-Host ('  diagnostics: ' + ((@($h.Diagnostics) -join ' | ') + '').Substring(0, [Math]::Min(400, ((@($h.Diagnostics) -join ' | ') + '').Length))) }
if ($failures.Count -gt 0) { exit 1 }
exit 0
