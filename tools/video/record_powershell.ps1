# Records the real footage for the PowerShell entry's demo video. Run with PowerShell 7 on Windows:
#
#   pwsh -NoProfile -File tools\video\record_powershell.ps1 [-Takes 3] [-Out dist\video\powershell\raw]
#
# What it does (nothing is faked):
#   1. Install: copies dist\openui-powershell-0.1.0.zip to a fresh folder, then really runs Unblock-File,
#      Expand-Archive, Import-Module, Get-OpenUISample and Show-OpenUI -Offline from the extracted copy.
#      The console output of every command is captured to transcript.json (rendered later as terminal cards).
#   2. The offline window is captured with RenderTargetBitmap on its own dispatcher (tools\video\OuiCapture.cs).
#   3. Live takes: a sysadmin dashboard from piped Get-Process objects with the live model, streamed into the
#      window, then a click on Stop, the -Mutation confirm dialog, and the dry-run result.
# The API key is read from .env.local into THIS process's environment only; it is never printed or written.
param(
    [int]$Takes = 3,
    [string]$Out = '',
    [string]$Zip = ''
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Out) { $Out = Join-Path $repo 'dist\video\powershell\raw' }
if (-not $Zip) { $Zip = Join-Path $repo 'dist\openui-powershell-0.1.0.zip' }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path $Out).Path

# --- key into this process only -----------------------------------------------------------
$envFile = Join-Path $repo '.env.local'
foreach ($l in Get-Content -LiteralPath $envFile) {
    if ($l -match '^\s*NEBIUS_API_KEY\s*=\s*(.+?)\s*$') { $env:NEBIUS_API_KEY = $Matches[1].Trim('"', "'") }
}
if (-not $env:NEBIUS_API_KEY) { throw 'NEBIUS_API_KEY missing from .env.local' }
Remove-Item Env:OPENUI_API_KEY -ErrorAction SilentlyContinue

# --- compile the capture helper -----------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$refs = @([System.Windows.Window].Assembly.Location, [System.Windows.UIElement].Assembly.Location,
    [System.Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlType].Assembly.Location,
    'System.Runtime', 'System.Collections', 'System.Collections.Concurrent', 'System.Threading', 'System.Threading.Thread',
    'System.Runtime.Extensions', 'System.Linq', 'System.Memory', 'System.ObjectModel', 'System.Diagnostics.Process',
    'System.ComponentModel', 'System.ComponentModel.Primitives', 'System.Console', 'System.Text.Encoding.Extensions')
Add-Type -Path (Join-Path $PSScriptRoot 'OuiCapture.cs') -ReferencedAssemblies $refs

# --- 1. install, really, from the release zip ----------------------------------------------
$work = 'D:\ouidemo'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
Copy-Item -LiteralPath $Zip -Destination $work
Set-Location $work
$zipName = Split-Path -Leaf $Zip

$transcript = New-Object System.Collections.ArrayList
function Invoke-Shown([string]$Cmd, [string]$Mark = '') {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $o = ''
    try { $o = (. { Invoke-Expression $Cmd } 2>&1 | Out-String -Width 100).TrimEnd() }
    catch { $o = $_.Exception.Message }
    [void]$transcript.Add([ordered]@{ cwd = (Get-Location).Path; cmd = $Cmd; output = $o; ms = $sw.ElapsedMilliseconds; mark = $Mark })
}
$ErrorActionPreference = 'Stop'
Invoke-Shown "Unblock-File .\$zipName"
Invoke-Shown "Expand-Archive .\$zipName -DestinationPath .\openui"
Invoke-Shown 'Get-ChildItem .\openui\OpenUI | Select-Object Name'
Invoke-Shown 'Import-Module .\openui\OpenUI\OpenUI.psd1'
Invoke-Shown 'Get-OpenUISample | Format-Table Name, HasStream'

# --- 2. offline window, captured ------------------------------------------------------------
function New-Capture($ui, [string]$dir) {
    $c = [OuiCapture]::new($ui.Win, $dir, 1920, 1080)
    $c.SizeClient(1440, 810)
    return $c
}
$offDir = Join-Path $Out 'offline'
if (Test-Path $offDir) { Remove-Item -Recurse -Force $offDir }
$offCmd = '$ui = Show-OpenUI -Sample dashboard -Offline -Theme Dark'
[void]$transcript.Add([ordered]@{ cwd = (Get-Location).Path; cmd = $offCmd; output = ''; ms = 0; mark = 'window' })
$ui = Show-OpenUI -Sample dashboard -Offline -Theme Dark -Offscreen
$cap = New-Capture $ui $offDir
$cap.Start()
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt 30) { if (-not $ui.IsBusy -and $sw.ElapsedMilliseconds -gt 500) { break }; Start-Sleep -Milliseconds 50 }
[void]$ui.WaitIdle(5000)
Start-Sleep -Milliseconds 2200
$offFrames = $cap.Stop()
$offDump = $ui.TextDump()
$ui.Close(); [void]$ui.WaitForClose(5000)
Write-Host "offline: $offFrames frames, max tick $($cap.MaxTickMs) ms, avg $([int]($cap.TotalTickMs / [Math]::Max(1,$cap.Ticks))) ms (render $($cap.RenderMs) copy $($cap.CopyMs) of $($cap.TotalTickMs) over $($cap.Ticks) ticks)"

# --- 3. live takes ---------------------------------------------------------------------------
# a notepad of our own is the Stop target; only processes started here are ever touched
$npBefore = @(Get-Process -Name notepad -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
Start-Process notepad.exe | Out-Null
Start-Sleep -Seconds 3
$myNotepad = @(Get-Process -Name notepad -ErrorAction SilentlyContinue | Where-Object { $npBefore -notcontains $_.Id })
if ($myNotepad.Count -eq 0) { throw 'could not start notepad' }
$victimId = $myNotepad[0].Id

$liveShown = New-Object System.Collections.ArrayList
$regCmds = @(
    'Register-OpenUIDemoTools   # stop_process is a dry run',
    @'
Register-OpenUITool -Name get_processes -Description 'Common Windows processes: count and rows of {name, id, cpu (seconds), memoryMB}.' -ScriptBlock {
    $rows = @(Get-Process -Name explorer,svchost,dwm,csrss,lsass,services,winlogon,spoolsv,audiodg,SearchHost,RuntimeBroker,notepad -ErrorAction SilentlyContinue |
        Group-Object ProcessName | ForEach-Object { @{ name = $_.Name; id = $_.Group[0].Id; cpu = [Math]::Round(($_.Group | Measure-Object CPU -Sum).Sum, 1); memoryMB = [Math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB, 1) } })
    @{ count = $rows.Count; rows = $rows }
}
'@,
    'Get-OpenUITool | Format-Table Name, Mutation')
foreach ($c in $regCmds) {
    $o = (. { Invoke-Expression $c } 2>&1 | Out-String -Width 100).TrimEnd()
    [void]$liveShown.Add([ordered]@{ cwd = (Get-Location).Path; cmd = $c; output = $o; mark = '' })
}

function Move-Scroll($cap, [double]$from, [double]$to, [int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $ms) {
        $f = $sw.ElapsedMilliseconds / $ms; $f = $f * $f * (3 - 2 * $f)   # ease in/out
        $cap.ScrollTo($from + ($to - $from) * $f); Start-Sleep -Milliseconds 5
    }
    $cap.ScrollTo($to)
}
$liveCmd = @'
$ui = Get-Process -Name explorer,svchost,dwm,csrss,lsass,services,winlogon,spoolsv,audiodg,SearchHost,RuntimeBroker,notepad -ErrorAction SilentlyContinue |
    Select-Object Name, Id, CPU, WS |
    Show-OpenUI -Provider Nebius -Theme Dark -Offscreen -Record $rec -Prompt 'Sysadmin dashboard of these processes, loaded with Query(get_processes), whose rows have the fields name, id, cpu and memoryMB: 3 KPI metrics (row count, the largest memoryMB with its process name, total cpu seconds; memoryMB is already in megabytes), a memory bar chart and a table. Below it a form with a numeric process id input and a destructive Stop button that runs stop_process and shows the message field of the result (stopResult.data.message) in a Callout below the form (give the Callout only variant, title and description, no visible argument).'
'@
$results = New-Object System.Collections.ArrayList
for ($take = 1; $take -le $Takes; $take++) {
    $dir = Join-Path $Out "live$take"
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $rec = Join-Path $dir 'stream.json'
    $ev = [ordered]@{}
    $res = [ordered]@{ take = $take; ok = $false; note = '' }
    $ui = $null; $cap = $null
    try {
        $t0 = [Diagnostics.Stopwatch]::StartNew()
        . { Invoke-Expression $liveCmd }
        $reqMs = $t0.ElapsedMilliseconds
        $cap = New-Capture $ui (Join-Path $dir 'frames')
        $cap.SetFollow($true)
        $cap.Start()
        $ev['capture_start_ms'] = $cap.ElapsedMs
        $sw = [Diagnostics.Stopwatch]::StartNew()    # request just started (Show-OpenUI returned)
        $capAtSw = $cap.ElapsedMs
        $firstCtrl = -1
        while ($sw.Elapsed.TotalSeconds -lt 120) {
            if ($firstCtrl -lt 0 -and $ui.TextDump().Length -gt 0) { $firstCtrl = $sw.ElapsedMilliseconds; $ev['first_control_cap_ms'] = $cap.ElapsedMs }
            if (-not $ui.IsBusy -and $sw.ElapsedMilliseconds -gt 300) { break }
            Start-Sleep -Milliseconds 25
        }
        [void]$ui.WaitIdle(5000)
        $ev['stream_done_cap_ms'] = $cap.ElapsedMs
        $res.ttft_ms = [int]$ui.FirstChunkMs; $res.first_control_ms = $firstCtrl; $res.total_ms = [int]$sw.ElapsedMilliseconds
        $res.chunks = $ui.RecordedChunks; $res.reconciles = $ui.ReconcileCount
        $res.errors = @($ui.Diagnostics).Count; $res.diagnostics = @($ui.Diagnostics)
        if ($ui.Status -like 'Failed*') { throw "generation failed: $($ui.Status)" }
        $cap.SetFollow($false)
        Start-Sleep -Milliseconds 1500
        # look through the finished UI: smooth scroll down, then back up
        $max = $cap.ScrollMax()
        $ev['scroll_start_cap_ms'] = $cap.ElapsedMs
        if ($max -gt 10) {
            Move-Scroll $cap 0 $max 2600
            Start-Sleep -Milliseconds 600
            Move-Scroll $cap $max 0 900
        }
        Start-Sleep -Milliseconds 600
        # the interaction
        $labels = @($cap.ButtonLabels())
        $res.buttons = $labels
        $stop = @($labels | Where-Object { $_ -match '^(Stop|Kill|End)\b' -and $_.Length -le 24 } | Select-Object -First 1)
        if ($stop.Count -eq 0) { throw "no Stop button (buttons: $($labels -join ', '))" }
        $victim = [pscustomobject]@{ Name = 'notepad'; Id = $victimId }
        $res.victim = "$($victim.Name) $($victim.Id)"
        if ($cap.MarkInput($ui.Controller.Host)) {
            $ev['type_start_cap_ms'] = $cap.ElapsedMs
            Start-Sleep -Milliseconds 600
            $txt = ''
            foreach ($ch in ([string]$victim.Id).ToCharArray()) { $txt += $ch; [void]$cap.SetInputText($ui.Controller.Host, $txt); Start-Sleep -Milliseconds 220 }
            Start-Sleep -Milliseconds 500
        }
        [void]$cap.MarkButton($stop[0])
        $ev['click_cap_ms'] = $cap.ElapsedMs
        Start-Sleep -Milliseconds 900
        [void]$cap.Click($stop[0])
        $cap.ClearMarker()
        $until = [DateTime]::UtcNow.AddSeconds(8)
        while ([DateTime]::UtcNow -lt $until -and -not $cap.DialogOpen()) { Start-Sleep -Milliseconds 50 }
        if (-not $cap.DialogOpen()) { throw 'the confirm dialog did not open' }
        $ev['dialog_cap_ms'] = $cap.ElapsedMs
        $res.dialog_text = $cap.DialogText()
        Start-Sleep -Milliseconds 3200
        [void]$cap.MarkDialogButton('Run it')
        Start-Sleep -Milliseconds 900
        [void]$cap.ClickDialog('Run it')
        $cap.ClearMarker()
        $ev['run_cap_ms'] = $cap.ElapsedMs
        $until = [DateTime]::UtcNow.AddSeconds(8)
        $calls = @()
        while ([DateTime]::UtcNow -lt $until) {
            $calls = @($ui.ToolLog | Where-Object { $_ -like 'stop_process*' })
            if ($calls.Count -gt 0) { break }
            Start-Sleep -Milliseconds 100
        }
        if ($calls.Count -eq 0) { throw "stop_process was not called (log: $(@($ui.ToolLog) -join ' | '))" }
        $res.tool_log = @($ui.ToolLog)
        # the Callout shows the message and dismisses itself after 3 s (library behaviour): keep it in view
        $res.dryrun_shown = $false
        $hold = [Diagnostics.Stopwatch]::StartNew()
        while ($hold.ElapsedMilliseconds -lt 3800) { $cap.ScrollTo($cap.ScrollMax()); if (-not $res.dryrun_shown -and $ui.TextDump() -match 'Dry run') { $res.dryrun_shown = $true; $ev['result_cap_ms'] = $cap.ElapsedMs }; Start-Sleep -Milliseconds 40 }
        $dump = $ui.TextDump()
        $res.suspect = [bool]($dump -match '(?m)^\s*(NaN|undefined|Infinity|0(\.0+)? ?(MB|GB|KB|s))\s*$')
        $res.ok = $res.dryrun_shown -and ($res.errors -eq 0) -and (-not $res.suspect)
        $res.state = $ui.StateJson
    }
    catch { $res.note = $_.Exception.Message; Write-Host "take $take failed: $($res.note)" }
    finally {
        if ($cap) { $res.frames = $cap.Stop(); $res.max_tick_ms = $cap.MaxTickMs }
        if ($ui) {
            try { $res.source = $ui.Source; $res.textdump = $ui.TextDump() } catch { }
            if ($ui.IsOpen) { $ui.Close(); [void]$ui.WaitForClose(5000) }
        }
        $res.events = $ev
        [System.IO.File]::WriteAllText((Join-Path $dir 'take.json'), ($res | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
        if ($res.source) { [System.IO.File]::WriteAllText((Join-Path $dir 'program.oui'), $res.source, (New-Object System.Text.UTF8Encoding($false))) }
    }
    [void]$results.Add($res)
    Write-Host ("take {0}: ok={1} ttft={2} first_ctrl={3} total={4} chunks={5} errors={6} frames={7} {8}" -f $take, $res.ok, $res['ttft_ms'], $res['first_control_ms'], $res['total_ms'], $res['chunks'], $res['errors'], $res['frames'], $res.note)
}
[void]$liveShown.Add([ordered]@{ cwd = (Get-Location).Path; cmd = $liveCmd.Replace('-Record $rec ', ''); output = ''; mark = 'window' })

$all = [ordered]@{ install = $transcript; live = $liveShown; offline_dump = $offDump; offline_frames = $offFrames
    ps = $PSVersionTable.PSVersion.ToString(); date = (Get-Date -Format 's') }
[System.IO.File]::WriteAllText((Join-Path $Out 'transcript.json'), ($all | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
Set-Location $repo
# clean up what this script started: our notepad (only that pid) and the install folder
foreach ($p in $myNotepad) { try { Stop-Process -Id $p.Id -ErrorAction Stop } catch { } }
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'recorded:' $Out
