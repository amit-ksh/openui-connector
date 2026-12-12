# WPF renderer and window host tests. Runs on a single STA thread without showing windows
# (the Modal test and the Show-OpenUI tests open windows far off screen and close them).
# Prints "wpf N/N". Nonzero exit on failure. Re-launches itself with -STA when needed.
param([switch]$NoRelaunch)
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and -not $NoRelaunch) {
    $exe = if ($PSVersionTable.PSEdition -eq 'Core') { (Get-Process -Id $PID).Path } else { 'powershell.exe' }
    & $exe -NoProfile -STA -ExecutionPolicy Bypass -File $MyInvocation.MyCommand.Path -NoRelaunch
    exit $LASTEXITCODE
}
. (Join-Path $PSScriptRoot 'TestCommon.ps1')
Initialize-TestHelpers
$script:ModuleInfo = Get-Module OpenUI
& $script:ModuleInfo { Initialize-OpenUIWpf }

$script:total = 0
$script:passed = 0
function Check([string]$name, [bool]$cond, [string]$detail = '') {
    $script:total++
    if ($cond) { $script:passed++ } else { Write-Host ("FAIL {0} {1}" -f $name, $detail) }
}

$disp = [System.Windows.Threading.Dispatcher]::CurrentDispatcher
$lib = [OpenUI.Core.Library]::LoadFile((Join-Path $script:PsRoot 'OpenUI\libraries\openui-wpf.library.json'))
$samples = Join-Path $script:PsRoot 'OpenUI\samples'
$theme = [OpenUI.Wpf.Theme]::Light()
function Pump([int]$ms = 150) { $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt $ms) { [OpenUI.Wpf.WpfHost]::DoEvents($disp); Start-Sleep -Milliseconds 5 } }
function Pump-Until([scriptblock]$cond, [int]$ms = 8000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $ms) { if (& $cond) { return $true }; [OpenUI.Wpf.WpfHost]::DoEvents($disp); Start-Sleep -Milliseconds 5 }
    return [bool](& $cond)
}

function New-Surface($tools = $null, [bool]$auto = $false) {
    $s = [pscustomobject]@{ Panel = New-Object System.Windows.Controls.StackPanel; Rt = (New-Object OpenUI.Core.Runtime -ArgumentList $lib); Rec = (New-Object OpenUI.Wpf.WpfReconciler -ArgumentList $theme); Events = (New-Object System.Collections.ArrayList) }
    $s.Rec.AutoSchedule = $auto
    $s.Rec.Ctx.Offscreen = $true
    if ($tools) { $s.Rt.Tools = $tools }
    $ev = $s.Events
    $handler = { param($e) [void]$ev.Add($e) }.GetNewClosure()
    $s.Rt.add_HostEvent([Action[OpenUI.Core.OMap]]$handler)
    $s.Rec.Bind($s.Rt, $s.Panel)
    return $s
}
function Show($s, [string]$src) { $s.Rt.SetSource($src, $false); $s.Rec.Flush(); $s.Rec.Reconcile() }
function Errors($s) { $s.Rt.GetErrors($s.Rec.LastErrors) }
function Walk($d, $acc) {
    [void]$acc.Add($d)
    foreach ($c in [System.Windows.LogicalTreeHelper]::GetChildren($d)) { if ($c -is [System.Windows.DependencyObject]) { Walk $c $acc } }
}
function All-Controls($s) { $a = New-Object System.Collections.ArrayList; Walk $s.Panel $a; return $a }
function Of-Type($s, [type]$t) { All-Controls $s | Where-Object { $_ -is $t } }
function Json([string]$t) { , [OpenUI.Core.Json]::Parse($t) }
function Click($btn) { $btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Texts($s) { Of-Type $s ([System.Windows.Controls.TextBlock]) | ForEach-Object { $_.Text } }
function Render-Offscreen($panel) {
    $panel.Measure((New-Object System.Windows.Size -ArgumentList 900, 4000))
    $panel.Arrange((New-Object System.Windows.Rect -ArgumentList 0, 0, 900, $panel.DesiredSize.Height))
    $panel.UpdateLayout()
    $h = [Math]::Max(10, [Math]::Min(4000, [int]$panel.DesiredSize.Height))
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap -ArgumentList 900, $h, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($panel)
    return $bmp
}
function Native([scriptblock]$sb, [string]$name, [bool]$mutation = $false) {
    $d = New-Object OpenUI.Wpf.ToolDef
    $d.Name = $name; $d.Mutation = $mutation
    $d.Native = [Func[OpenUI.Core.OMap, object]]$sb
    return $d
}
function Fake-Tools {
    $b = New-Object OpenUI.Wpf.ToolBroker
    $b.Ui = $disp
    $b.ConfirmPolicy = 'Allow'
    $b.Add((Native { param($a) Json '{"count":3,"rows":[{"name":"alpha","id":10,"cpu":12.5,"memoryMB":300},{"name":"beta","id":11,"cpu":3,"memoryMB":120},{"name":"gamma","id":12,"cpu":1,"memoryMB":80}]}' } 'get_processes'))
    $b.Add((Native { param($a) Json '{"message":"Dry run"}' } 'stop_process' $true))
    $b.Add((Native { param($a) Json '{"count":1,"nodes":[{"name":"Player","class":"Node2D","path":".","props":{}}]}' } 'get_selection'))
    $b.Add((Native { param($a) Json '{"ok":true}' } 'set_node_property' $true))
    return , $b
}

# ---- 1. component coverage -------------------------------------------------------------------
$rec0 = New-Object OpenUI.Wpf.WpfReconciler -ArgumentList $theme
$dataOnly = 'Col', 'SelectItem', 'CheckBoxItem', 'RadioItem', 'SwitchItem', 'TabItem', 'AccordionItem', 'StepsItem', 'Series'
$missing = @($lib.ComponentNames | Where-Object { ($dataOnly -notcontains $_) -and (-not $rec0.Ctx.Components.ContainsKey($_)) })
Check 'library has 50 components' ($lib.ComponentNames.Count -eq 50) "$($lib.ComponentNames.Count)"
Check 'every renderable component has a WPF renderer' ($missing.Count -eq 0) ($missing -join ',')
Check 'themes build' (([OpenUI.Wpf.Theme]::DarkTheme()).Dark -and -not ([OpenUI.Wpf.Theme]::Light()).Dark)
Check 'Light is the default theme' (-not ([OpenUI.Wpf.Theme]::Create('Light')).Dark -and -not ([OpenUI.Wpf.Theme]::Create('')).Dark -and ([OpenUI.Wpf.Theme]::Create('Dark')).Dark -and (New-Object OpenUI.Wpf.SurfaceOptions).ThemeName -ceq 'Light' -and (Get-Command Show-OpenUI).Parameters['Theme'].Attributes.Where({ $_ -is [System.Management.Automation.ValidateSetAttribute] }).ValidValues -contains 'Dark')
$lt = [OpenUI.Wpf.Theme]::Light(); $dk = [OpenUI.Wpf.Theme]::DarkTheme()
function Hexof($b) { $b.Color.ToString() }
$tok = Get-Content -Raw -LiteralPath (Join-Path $script:PsRoot 'OpenUI\design\tokens.json') | ConvertFrom-Json
$drift = @()
foreach ($pair in @(@('light', $lt), @('dark', $dk))) {
    foreach ($p in $tok.color.PSObject.Properties) {
        $want = $p.Value.($pair[0]).ToUpperInvariant()
        $got = $pair[1].TokenHex($p.Name)
        if ($null -eq $got -or $got.ToUpperInvariant() -ne $want) { $drift += "$($pair[0]).$($p.Name): json $want theme $got" }
    }
    foreach ($n in [OpenUI.Wpf.Theme]::TokenNames) { if (-not $tok.color.PSObject.Properties[$n]) { $drift += "$($pair[0]).$n missing in tokens.json" } }
}
Check 'design tokens: Theme.cs colours equal design/tokens.json (light and dark)' ($drift.Count -eq 0) ($drift -join '; ')
function Brush-Is($b, [string]$hex) { $b -is [System.Windows.Media.SolidColorBrush] -and $b.Color.ToString().Substring(3).ToUpperInvariant() -eq $hex.Substring(1).ToUpperInvariant() }
Check 'theme brushes come from the tokens (light)' ((Brush-Is $lt.Window $tok.color.canvas.light) -and (Brush-Is $lt.Surface $tok.color.surface.light) -and (Brush-Is $lt.Muted $tok.color.'text-secondary'.light) -and (Brush-Is $lt.TextTertiary $tok.color.'text-tertiary'.light) -and (Brush-Is $lt.Accent $tok.color.accent.light) -and (Brush-Is $lt.Primary $tok.color.'accent-strong'.light) -and (Brush-Is $lt.Danger $tok.color.danger.light) -and (Brush-Is $lt.ChartMuted $tok.color.'chart-muted'.light))
Check 'theme brushes come from the tokens (dark)' ((Brush-Is $dk.Window $tok.color.canvas.dark) -and (Brush-Is $dk.Surface $tok.color.surface.dark) -and (Brush-Is $dk.Text $tok.color.text.dark) -and (Brush-Is $dk.Accent $tok.color.accent.dark) -and (Brush-Is $dk.SuccessSubtle $tok.color.'success-subtle'.dark))
Check 'radius, type and spacing tokens match the theme' ($lt.CardRadius -eq $tok.radius.card -and $lt.ButtonRadius -eq $tok.radius.control -and $lt.InputRadius -eq $tok.radius.control -and $dk.CardRadius -eq $tok.radius.card)
function Lum($h) { $c = 1..3 | ForEach-Object { $v = [Convert]::ToInt32($h.Substring(2 * $_ - 1, 2), 16) / 255.0; if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }; 0.2126 * $c[0] + 0.7152 * $c[1] + 0.0722 * $c[2] }
function Contrast($a, $b) { $x = Lum $a; $y = Lum $b; if ($x -lt $y) { $t = $x; $x = $y; $y = $t }; ($x + 0.05) / ($y + 0.05) }
$bad = @()
foreach ($m in 'light', 'dark') {
    $c = $tok.color
    foreach ($pr in @(
        @('text','canvas',4.5), @('text','surface',4.5), @('text','surface-muted',4.5),
        @('text-secondary','canvas',4.5), @('text-secondary','surface',4.5), @('text-secondary','surface-muted',4.5),
        @('text-tertiary','canvas',4.5), @('text-tertiary','surface',4.5), @('text-tertiary','surface-muted',4.5),
        @('on-accent','accent-strong',4.5), @('on-danger','danger',4.5), @('accent-text','accent-subtle',4.5), @('accent-text','surface',4.5),
        @('success','success-subtle',4.5), @('success','surface',4.5), @('warning','warning-subtle',4.5), @('warning','surface',4.5),
        @('danger','danger-subtle',4.5), @('danger','surface',4.5), @('text','success-subtle',4.5), @('text','warning-subtle',4.5), @('text','danger-subtle',4.5), @('text','accent-subtle',4.5),
        @('chart-muted','surface',3.0), @('chart-strong','surface',3.0), @('data-1','surface',3.0), @('data-2','surface',3.0), @('data-3','surface',3.0), @('data-4','surface',3.0), @('data-5','surface',3.0), @('data-6','surface',3.0))) {
        $r = Contrast $c.($pr[0]).$m $c.($pr[1]).$m
        if ($r -lt $pr[2]) { $bad += ('{0} {1} on {2}: {3:N2} < {4}' -f $m, $pr[0], $pr[1], $r, $pr[2]) }
    }
}
Check 'contrast: text pairs >= 4.5:1 and chart ink >= 3:1 in both themes' ($bad.Count -eq 0) ($bad -join '; ')
Check 'animation is off in tests' (-not [OpenUI.Wpf.Motion]::Enabled)

# ---- 2. every sample streamed in chunks ---------------------------------------------------------
foreach ($name in 'dashboard', 'shop', 'showcase', 'node_tuning', 'process_dashboard') {
    $tools = $null
    if ($name -in 'node_tuning', 'process_dashboard') { $tools = (Fake-Tools).Build() }
    $s = New-Surface $tools
    $chunks = [OpenUI.Wpf.ReplayClient]::Load((Join-Path $samples "$name.stream.json"))
    $text = [OpenUI.Wpf.ReplayClient]::Join($chunks)
    $oui = [System.IO.File]::ReadAllText((Join-Path $samples "$name.oui")).Replace("`r`n", "`n")
    Check "$name stream equals program" ($text -ceq $oui)
    $mid = $null; $i = 0; $midAt = [int]($chunks.Count * 0.6)
    foreach ($c in $chunks) {
        $s.Rt.PushChunk($c.Text, $false)
        $i++
        if ($i % 6 -eq 0) { $s.Rec.Flush() }
        if ($i -eq $midAt) { $s.Rec.Flush(); $mid = @(All-Controls $s) }
    }
    $s.Rt.PushChunk('', $true)
    $s.Rec.Flush(); $s.Rec.Reconcile()
    $errs = @(Errors $s)
    Check "$name zero errors" ($errs.Count -eq 0) (($errs | ForEach-Object { [OpenUI.Core.Json]::Stringify($_) }) -join ' ')
    Check "$name zero render faults" ($s.Rec.Ctx.Faults.Count -eq 0) ($s.Rec.Ctx.Faults -join '; ')
    $final = New-Object 'System.Collections.Generic.HashSet[object]'
    foreach ($x in @(All-Controls $s)) { [void]$final.Add($x) }
    $kept = @($mid | Where-Object { $final.Contains($_) }).Count
    Check "$name controls keep their identity while streaming" ($mid.Count -gt 3 -and $kept -ge [int]($mid.Count * 0.9)) "$kept of $($mid.Count)"
    Check "$name builds controls" (@(All-Controls $s).Count -gt 8) "$(@(All-Controls $s).Count)"
    $bmp = Render-Offscreen $s.Panel
    Check "$name renders offscreen" ($bmp.PixelWidth -eq 900)
}
# recordings of real model runs (tests\Live-Wpf.ps1) must render with zero errors too
$liveDir = Join-Path $samples 'live'
foreach ($f in @(Get-ChildItem -Path $liveDir -Filter '*.stream.json' -ErrorAction SilentlyContinue)) {
    $name = $f.Name -replace '\.stream\.json$', ''
    $s = New-Surface ((Fake-Tools).Build())
    $text = [OpenUI.Wpf.ReplayClient]::Join([OpenUI.Wpf.ReplayClient]::Load($f.FullName))
    foreach ($c in [OpenUI.Wpf.ReplayClient]::Load($f.FullName)) { $s.Rt.PushChunk($c.Text, $false) }
    $s.Rt.PushChunk('', $true)
    $s.Rec.Flush(); $s.Rec.Reconcile()
    Check "live/$name zero errors" (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0 -and $text.Length -gt 100 -and @(All-Controls $s).Count -gt 8) (@(Errors $s | ForEach-Object { [OpenUI.Core.Json]::Stringify($_) }) -join ' ')
    $oui = Join-Path $liveDir "$name.oui"
    if (Test-Path -LiteralPath $oui) {
        $s = New-Surface ((Fake-Tools).Build())
        Show $s ([System.IO.File]::ReadAllText($oui).Replace("`r`n", "`n"))
        Check "live/$name.oui zero errors" (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0) (@(Errors $s | ForEach-Object { [OpenUI.Core.Json]::Stringify($_) }) -join ' ')
    }
}
# the patch stream applies on top of node_tuning (edit mode)
$s = New-Surface ((Fake-Tools).Build())
$base = [System.IO.File]::ReadAllText((Join-Path $samples 'node_tuning.oui')).Replace("`r`n", "`n")
$patch = [OpenUI.Wpf.ReplayClient]::Join([OpenUI.Wpf.ReplayClient]::Load((Join-Path $samples 'node_tuning_reset.stream.json')))
Show $s $base
Show $s ([OpenUI.Core.Merge]::Apply($base, $patch))
Check 'node_tuning_reset patch renders without errors' (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0) (@(Errors $s | ForEach-Object { [OpenUI.Core.Json]::Stringify($_) }) -join ' ')

# ---- 3. typing, state and caret -----------------------------------------------------------------
$s = New-Surface
Show $s '$name = ""
$other = 0
root = Stack([Input("name", "Your name", "text", null, $name), TextContent("Hi " + $name), Button("Bump", Action([@Set($other, $other + 1)])), TextContent("n=" + $other)])'
$tb = @(Of-Type $s ([System.Windows.Controls.TextBox]))[0]
$tb.Text = 'hello'
Check 'typing writes the $name binding' ([string]$s.Rt.Store.GetValue('$name') -ceq 'hello') "$($s.Rt.Store.GetValue('$name'))"
$s.Rec.Flush()
Check 'typed text flows to other controls' (@(Texts $s) -contains 'Hi hello')
$tb.CaretIndex = 3
Click @(Of-Type $s ([System.Windows.Controls.Button]))[0]
$s.Rec.Flush()
$tb2 = @(Of-Type $s ([System.Windows.Controls.TextBox]))[0]
Check 'TextBox identity and caret survive other updates' ([object]::ReferenceEquals($tb, $tb2) -and $tb.CaretIndex -eq 3 -and $tb.Text -ceq 'hello')
Check 'Button click ran @Set' (@(Texts $s) -contains 'n=1')
$s.Rt.Store.SetValue('$name', 'hello world')
$s.Rec.Flush()
Check 'runtime change updates the TextBox and keeps the caret' ($tb.Text -ceq 'hello world' -and $tb.CaretIndex -eq 3)
# form fields (no binding) of every kind
$s = New-Surface
Show $s 'root = Form("f", Buttons([Button("Save", Action([@ToAssistant("save")]))]), [FormControl("Mode", Select("mode", [SelectItem("a", "Alpha"), SelectItem("b", "Beta")], "Pick one")), FormControl("Vol", Slider("vol", "continuous", 0, 10, 1, [3])), FormControl("Opts", CheckBoxGroup("opts", [CheckBoxItem("One", "first", "one", true), CheckBoxItem("Two", "second", "two", false)])), FormControl("Sw", SwitchGroup("sw", [SwitchItem("Dark", "x", "dark", false)])), FormControl("Pick", RadioGroup("rg", [RadioItem("R1", "d", "r1"), RadioItem("R2", "d", "r2")], "r1")), FormControl("Day", DatePicker("day", "single")), FormControl("Notes", TextArea("notes", "type", 3)), FormControl("Pw", Input("pw", "secret", "password"))])'
Check 'form renders without errors' (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0) ($s.Rec.Ctx.Faults -join ';')
$cb = @(Of-Type $s ([System.Windows.Controls.ComboBox]))[0]
$cb.SelectedIndex = 2
Check 'ComboBox writes the form field' ($s.Rt.GetFieldValue('f', 'mode') -ceq 'b') "$($s.Rt.GetFieldValue('f','mode'))"
$sl = @(Of-Type $s ([System.Windows.Controls.Slider]))[0]
$sl.Value = 7
$v = $s.Rt.GetFieldValue('f', 'vol')
Check 'Slider writes [value]' (($v.Count -eq 1) -and $v[0] -eq 7.0)
$checks = @(Of-Type $s ([System.Windows.Controls.CheckBox]))
$checks[1].IsChecked = $true; Click $checks[1]
$rec = $s.Rt.GetFieldValue('f', 'opts')
Check 'CheckBoxGroup writes a record' (($rec.Get('one') -eq $true) -and ($rec.Get('two') -eq $true)) ([OpenUI.Core.Json]::Stringify($rec))
$radios = @(Of-Type $s ([System.Windows.Controls.RadioButton]))
$s.Rec.Flush()
Check 'RadioGroup default applied' ($s.Rt.GetFieldValue('f', 'rg') -ceq 'r1' -and $radios[0].IsChecked -eq $true)
$radios[1].IsChecked = $true; Click $radios[1]
Check 'RadioGroup click writes value' ($s.Rt.GetFieldValue('f', 'rg') -ceq 'r2')
$dp = @(Of-Type $s ([System.Windows.Controls.DatePicker]))[0]
$dp.SelectedDate = [DateTime]'2026-03-04'
Check 'DatePicker writes ISO date' ($s.Rt.GetFieldValue('f', 'day') -ceq '2026-03-04') "$($s.Rt.GetFieldValue('f','day'))"
$pw = @(Of-Type $s ([System.Windows.Controls.PasswordBox]))[0]
$pw.Password = 'p4ss'
Check 'PasswordBox writes the field' ($s.Rt.GetFieldValue('f', 'pw') -ceq 'p4ss')
$sw = @(Of-Type $s ([System.Windows.Controls.Primitives.ToggleButton]) | Where-Object { $_ -isnot [System.Windows.Controls.CheckBox] -and $_ -isnot [System.Windows.Controls.RadioButton] })
$sw[0].IsChecked = $true; Click $sw[0]
Check 'SwitchGroup writes a record' ($s.Rt.GetFieldValue('f', 'sw').Get('dark') -eq $true)
$s.Rec.Flush()
Check 'values survive reconcile' ($cb.SelectedIndex -eq 2 -and $sl.Value -eq 7 -and $dp.SelectedDate -eq [DateTime]'2026-03-04')

# ---- 4. button events ---------------------------------------------------------------------------
$s = New-Surface
Show $s 'root = Stack([Button("Go", Action([@ToAssistant("hello there")]), "primary"), Button("Plain")])'
$btns = @(Of-Type $s ([System.Windows.Controls.Button]))
Click $btns[0]
Check 'Button click raises a continue_conversation host event' ($s.Events.Count -eq 1 -and $s.Events[0].Get('type') -ceq 'continue_conversation' -and $s.Events[0].Get('humanFriendlyMessage') -ceq 'hello there') "$($s.Events.Count)"
Click $btns[1]
Check 'Button without action sends its label' ($s.Events.Count -eq 2 -and $s.Events[1].Get('humanFriendlyMessage') -ceq 'Plain')
$s = New-Surface
$s.Rt.PushChunk('root = Button("Late", Action([@ToAssistant("x")]))', $false)
$s.Rec.Flush()
Check 'Button is disabled while streaming' (@(Of-Type $s ([System.Windows.Controls.Button]))[0].IsEnabled -eq $false)
$s.Rt.PushChunk('', $true); $s.Rec.Flush()
Check 'Button enables when the stream ends' (@(Of-Type $s ([System.Windows.Controls.Button]))[0].IsEnabled -eq $true)

# ---- 5. Query tools: worker runspace and caller runspace -------------------------------------------
& $script:ModuleInfo { $script:Tools.Clear() }
Register-OpenUITool -Name echo_tool -Description 'test' -ScriptBlock { param($a) @{ value = 40 + $a.x - 1; who = 'worker' } }
$broker = & $script:ModuleInfo { New-OpenUIBroker }
$broker.Ui = $disp
$s = New-Surface $broker.Build()
Show $s 'r = Query("echo_tool", {x: 3}, {value: 0, who: "none"})
root = TextContent("v=" + r.value + " " + r.who)'
$ok = Pump-Until { $s.Rec.Flush(); @(Texts $s) -contains 'v=42 worker' }
Check 'registered scriptblock is called by a Query (worker runspace)' $ok (@(Texts $s) -join '|')
Check 'tool call is logged with its args' ($broker.Log.Count -ge 1 -and $broker.Log[0].Name -ceq 'echo_tool' -and $broker.Log[0].ArgsJson -match '"x":3')
$broker.Shutdown()

$broker = & $script:ModuleInfo { New-OpenUIBroker -CallerMode }
$broker.Ui = $disp
$s = New-Surface $broker.Build()
Show $s 'r = Query("echo_tool", {x: 5}, {value: 0})
root = TextContent("c=" + r.value)'
$script:call = $null
[void](Pump-Until { $script:call = $broker.TryTake(0); $null -ne $script:call } 3000)
Check 'caller mode queues the call' ($null -ne $script:call -and $script:call.Def.Name -ceq 'echo_tool')
if ($script:call) { $out = & $script:call.Def.Script $script:call.ArgsTable; $script:call.Complete($out) }
$ok = Pump-Until { $s.Rec.Flush(); @(Texts $s) -contains 'c=44' }
Check 'caller-mode result reaches the UI' $ok (@(Texts $s) -join '|')
Show $s 'r = Query("missing_tool", {}, {value: 1})
root = TextContent("m=" + r.value)'
Check 'unknown tool is reported, not run' (@(Errors $s | Where-Object { $_.Get('code') -eq 'tool-not-found' }).Count -ge 1)
$broker.Shutdown()

# ---- 6. mutation confirmation ---------------------------------------------------------------------
$marker = Join-Path ([System.IO.Path]::GetTempPath()) ('oui-mut-' + [Guid]::NewGuid().ToString('N') + '.txt')
$sbText = 'param($a) Set-Content -LiteralPath ''' + $marker + ''' -Value ($a.n) ; @{ v = $a.n }'
& $script:ModuleInfo { $script:Tools.Clear() }
Register-OpenUITool -Name do_it -Mutation -Description 'writes a file' -ScriptBlock ([scriptblock]::Create($sbText))
$prog = 'm = Mutation("do_it", {n: 5})
root = Stack([Button("Do", Action([@Run(m)])), TextContent(m.status == "success" ? "ok " + m.data.v : (m.status == "error" ? "err " + m.error : "idle"))])'
$broker = & $script:ModuleInfo { New-OpenUIBroker -ConfirmPolicy Deny }
$broker.Ui = $disp
$s = New-Surface $broker.Build()
Show $s $prog
Click @(Of-Type $s ([System.Windows.Controls.Button]))[0]
$ok = Pump-Until { $s.Rec.Flush(); @(Texts $s | Where-Object { $_ -like 'err Denied*' }).Count -eq 1 }
Check 'denied mutation reports Denied and does not run' ($ok -and -not (Test-Path -LiteralPath $marker)) (@(Texts $s) -join '|')
Check 'denied mutation is logged' ($broker.Log.Count -eq 1 -and $broker.Log[0].Outcome -ceq 'denied' -and $broker.Log[0].Mutation)
$broker.Shutdown()
$broker = & $script:ModuleInfo { New-OpenUIBroker -ConfirmPolicy Allow }
$broker.Ui = $disp
$s = New-Surface $broker.Build()
Show $s $prog
Click @(Of-Type $s ([System.Windows.Controls.Button]))[0]
$ok = Pump-Until { $s.Rec.Flush(); @(Texts $s) -contains 'ok 5' }
Check 'allowed mutation runs and returns data' ($ok -and (Test-Path -LiteralPath $marker)) (@(Texts $s) -join '|')
Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
$def = $broker.Defs['do_it']
$desc = [OpenUI.Wpf.ConfirmDialog]::Describe($def, (Json '{"n":5,"path":"C:\\x"}'))
Check 'confirm text names the exact tool and arguments' ($desc.Contains('Tool: do_it') -and $desc.Contains('n = 5') -and $desc.Contains('path = "C:\\x"')) $desc
Check 'mutation tools are described as such to the model' ($broker.Specs()[0].Get('description') -match 'Mutation\(\)')
$broker.Shutdown()
# demo tools: a safe fake unless -AllowMutations
& $script:ModuleInfo { $script:Tools.Clear() }
Register-OpenUIDemoTools
Check 'demo stop_process is a dry run unless -AllowMutations' ((Get-OpenUITool stop_process).ScriptBlock.ToString() -match '\$real = \$false')
$wr = New-Object OpenUI.Wpf.WorkerRunspace
$refuse = $null
try { [void]$wr.Run((Get-OpenUITool stop_process).ScriptBlock.ToString(), (Json ('{"id":' + $PID + '}')), 20000) } catch { $refuse = $_.Exception.Message }
Check 'demo stop_process refuses the PowerShell host itself' ($refuse -match 'Refusing') "$refuse"
$gp = $wr.Run((Get-OpenUITool get_processes).ScriptBlock.ToString(), (Json '{"top":3}'), 30000)
Check 'demo get_processes returns rows from the worker runspace' ($gp.Get('count') -eq 3.0 -and $gp.Get('rows').Count -eq 3 -and $gp.Get('rows')[0].Has('memoryMB'))
$wr.Dispose()
Register-OpenUIDemoTools -AllowMutations
Check 'demo stop_process is real only with -AllowMutations' ((Get-OpenUITool stop_process).ScriptBlock.ToString() -match '\$real = \$true')
& $script:ModuleInfo { $script:Tools.Clear() }

# ---- 7. nothing from model text is ever parsed as XAML ------------------------------------------------
$s = New-Surface
$evil = '<Button Content=\"pwned\"/> {Binding Path=X} <Grid xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\"><Button/></Grid>'
Show $s ('$v = ""
root = Stack([TextContent("' + $evil + '"), Callout("info", "<Button/>", "{Binding}"), MarkDownRenderer("**bold** <Button/> and `{Binding}` [x](javascript:alert(1)) [ok](https://example.com)"), CodeBlock("xml", "<Button/>"), Tag("<Button/>"), Table([Col("<Col>", ["<Button/>", "{x:Null}"])]), Input("n", "<Button/>", "text", null, $v)])')
$texts = Texts $s
Check 'TextContent shows markup literally' ($texts -contains '<Button Content="pwned"/> {Binding Path=X} <Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><Button/></Grid>') ($texts -join '|')
Check 'Callout shows markup literally' (($texts -contains '<Button/>') -and ($texts -contains '{Binding}'))
Check 'table cells show markup literally' (($texts -contains '{x:Null}') -and ($texts -contains '<Col>'))
Check 'no Button was created from model text' (@(Of-Type $s ([System.Windows.Controls.Button])).Count -eq 0)
$md = @(Of-Type $s ([System.Windows.Controls.TextBlock]) | Where-Object { $_.Inlines.Count -gt 2 })[0]
$mdText = (New-Object System.Windows.Documents.TextRange -ArgumentList $md.ContentStart, $md.ContentEnd).Text
Check 'markdown keeps markup as text and renders **bold**' ($mdText.Contains('<Button/>') -and $mdText.Contains('{Binding}') -and -not $mdText.Contains('**')) $mdText
$links = @($md.Inlines | Where-Object { $_ -is [System.Windows.Documents.Hyperlink] })
Check 'only http(s) links are clickable' ($links.Count -eq 1 -and $links[0].ToolTip -ceq 'https://example.com')
$links[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList ([System.Windows.Documents.Hyperlink]::ClickEvent)))
Check 'clicking a link raises open_url for the host to decide' ($s.Events.Count -eq 1 -and $s.Events[0].Get('type') -ceq 'open_url' -and $s.Events[0].Get('params').Get('url') -ceq 'https://example.com')
$tb = @(Of-Type $s ([System.Windows.Controls.TextBox]) | Where-Object { -not $_.IsReadOnly })[0]
$tb.Text = '<Grid/> {Binding}'
Check 'typed markup is stored as a plain string' ([string]$s.Rt.Store.GetValue('$v') -ceq '<Grid/> {Binding}')
# images: local files only
$png = [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
$pngPath = Join-Path ([System.IO.Path]::GetTempPath()) ('oui-' + [Guid]::NewGuid().ToString('N') + '.png')
[System.IO.File]::WriteAllBytes($pngPath, $png)
Check 'local image path is accepted' ([OpenUI.Wpf.StdComponents]::LocalImagePath($pngPath) -ceq $pngPath)
Check 'http, file-share and relative image paths are refused' (($null -eq [OpenUI.Wpf.StdComponents]::LocalImagePath('http://example.com/a.png')) -and ($null -eq [OpenUI.Wpf.StdComponents]::LocalImagePath('\\server\share\a.png')) -and ($null -eq [OpenUI.Wpf.StdComponents]::LocalImagePath('a.png')) -and ($null -eq [OpenUI.Wpf.StdComponents]::LocalImagePath('C:\Windows\notepad.exe')))
$s = New-Surface
Show $s ('root = Stack([Image("local", "' + $pngPath.Replace('\', '\\') + '"), Image("remote", "https://example.com/x.png")])')
$imgs = @(Of-Type $s ([System.Windows.Controls.Image]))
Check 'local image loads, remote one shows alt text' ($imgs.Count -eq 2 -and $null -ne $imgs[0].Source -and $null -eq $imgs[1].Source -and @(Of-Type $s ([System.Windows.Controls.TextBlock]) | Where-Object { $_.Text -eq 'remote' -and $_.Visibility -eq 'Visible' }).Count -eq 1)
Remove-Item -LiteralPath $pngPath -Force -ErrorAction SilentlyContinue

# ---- 8. layout containers: Tabs, reorder, Table, charts, Modal -----------------------------------------------
$s = New-Surface
$tabsSrc = 'root = Stack([Tabs([a, b]), extra])
a = TabItem("a", "First", [TextContent("in a")])
b = TabItem("b", "Second", [TextContent("in b")])
extra = TextContent("one")'
Show $s $tabsSrc
$tc = @(Of-Type $s ([System.Windows.Controls.TabControl]))[0]
$tc.SelectedIndex = 1
Show $s ($tabsSrc.Replace('TextContent("one")', 'TextContent("two")'))
Check 'Tabs keep the selected tab and control' ([object]::ReferenceEquals($tc, @(Of-Type $s ([System.Windows.Controls.TabControl]))[0]) -and $tc.SelectedIndex -eq 1 -and $tc.Items.Count -eq 2)
$s = New-Surface
Show $s 'root = Stack([c1, c2])
c1 = Card([TextContent("one")])
c2 = Card([TextContent("two")])'
$cards = @($s.Panel.Children[0].Children)
Show $s 'root = Stack([c2, c1])
c1 = Card([TextContent("one")])
c2 = Card([TextContent("two")])'
$after = @($s.Panel.Children[0].Children)
Check 'keyed reorder moves controls instead of rebuilding' ($after.Count -eq 2 -and [object]::ReferenceEquals($after[0], $cards[1]) -and [object]::ReferenceEquals($after[1], $cards[0]))
$s = New-Surface
Show $s 'root = Stack([Table([Col("Name", ["a", "b", "c"]), Col("Qty", [1, 2, 3], "number")]), BarChart(["x", "y"], [Series("s1", [1, 2]), Series("s2", [3, 1])], "stacked"), LineChart(["x", "y", "z"], [Series("s", [1, 5, 2])], "natural"), PieChart(["a", "b"], [30, 70], "donut"), AreaChart(["x", "y"], [Series("s", [1, 2])]), HorizontalBarChart(["x"], [Series("s", [4])]), RadarChart(["a", "b", "c"], [Series("s", [1, 2, 3])]), ProgressBar(30, 100, "load"), Metric("m", "10", "+1", "success"), Steps([StepsItem("one", "d1"), StepsItem("two", "d2")]), Accordion([AccordionItem("x", "Open me", [TextContent("body")])]), Carousel([[TextContent("s1")], [TextContent("s2")]]), CodeBlock("ps", "Get-Process"), TagBlock(["a", "b"]), Separator(), Icon("check"), IconButton("go", Icon("play"))])'
Check 'table, charts and the rest build without errors' (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0) ($s.Rec.Ctx.Faults -join ';')
$grid = @(Of-Type $s ([System.Windows.Controls.Grid]) | Where-Object { $_.ColumnDefinitions.Count -eq 2 })[0]
Check 'Table builds a header, 3 rows and row lines' ($grid.RowDefinitions.Count -eq 4 -and $grid.Children.Count -eq (2 + 1 + 3 * 3)) "$($grid.Children.Count)"
$charts = @(Of-Type $s ([OpenUI.Wpf.ChartCanvas]))
Check 'six chart kinds are drawn on ChartCanvas' ($charts.Count -eq 6 -and (@($charts | ForEach-Object { $_.Kind } | Sort-Object -Unique).Count -eq 6)) (($charts | ForEach-Object { $_.Kind }) -join ',')
$bmp = Render-Offscreen $s.Panel
Check 'everything renders offscreen' ($bmp.PixelWidth -eq 900 -and [OpenUI.Wpf.WpfHost]::UnhandledErrors.Count -eq 0)
$s = New-Surface
Show $s '$open = false
root = Stack([Button("Open", Action([@Set($open, true)])), Modal("Dlg", $open, [TextContent("inside")], "sm")])'
Click @(Of-Type $s ([System.Windows.Controls.Button]))[0]
$s.Rec.Flush()
$modalHost = @(All-Controls $s | Where-Object { $_ -is [System.Windows.FrameworkElement] -and $_.Tag -is [OpenUI.Wpf.Meta] -and $_.Tag.TypeName -ceq 'Modal' })[0]
$win = $modalHost.Tag.Data['win']
Check 'Modal opens a window while the binding is true' ($null -ne $win -and $win.Title -ceq 'Dlg')
$win.Close()
Check 'closing the Modal window resets the binding' ($s.Rt.Store.GetValue('$open') -eq $false)

# ---- 9. coalescing: one reconcile per frame --------------------------------------------------------------
$s = New-Surface $null $true
$before = $s.Rec.ReconcileCount
foreach ($i in 1..50) { $s.Rt.PushChunk('x', $false) }
$mid = $s.Rec.ReconcileCount
Pump 200
Check 'chunks coalesce into few reconcile passes' ($mid -eq $before -and ($s.Rec.ReconcileCount - $before) -le 2 -and ($s.Rec.ReconcileCount - $before) -ge 1) "$($s.Rec.ReconcileCount - $before)"

# ---- 10. ConvertTo-OpenUI, endpoint, samples ------------------------------------------------------------------
$objs = 1..100 | ForEach-Object { [pscustomobject]@{ Name = "proc$_"; Id = $_; Cpu = $_ * 1.5; Note = ('x' * 40); Nested = @{ a = 1 } } }
$c = $objs | ConvertTo-OpenUI -MaxItems 20
Check 'ConvertTo-OpenUI caps rows and keeps scalar columns' ($c.Count -eq 100 -and $c.Shown -eq 20 -and $c.Truncated -and ($c.Columns -contains 'Name') -and -not ($c.Columns -contains 'Nested')) "$($c.Count) $($c.Shown) $($c.Columns -join ',')"
$c2 = $objs | ConvertTo-OpenUI -Property Name, Id -MaxChars 600
Check 'ConvertTo-OpenUI selects properties and caps characters' ($c2.Json.Length -le 600 -and $c2.Columns.Count -eq 2 -and $c2.Shown -lt 100) "$($c2.Json.Length) $($c2.Columns.Count) $($c2.Shown)"
$proc = Get-Process | Select-Object -First 5 | ConvertTo-OpenUI -Property Name, Id, CPU
Check 'ConvertTo-OpenUI works on real objects' ($proc.Shown -eq 5 -and $proc.Columns.Count -eq 3) "$($proc.Shown) $($proc.Columns -join ',')"
$s = New-Surface
Show $s ([OpenUI.Wpf.AutoDashboard]::Build($c.Data, $null))
Check 'offline pipeline dashboard parses and renders' (@(Errors $s).Count -eq 0 -and $s.Rec.Ctx.Faults.Count -eq 0 -and @(Of-Type $s ([OpenUI.Wpf.ChartCanvas])).Count -eq 1) (@(Errors $s | ForEach-Object { [OpenUI.Core.Json]::Stringify($_) }) -join ' ')
$sec = ConvertTo-SecureString 'sk-test-secret-123' -AsPlainText -Force
Set-OpenUIEndpoint -BaseUrl 'http://localhost:1234/v1/' -Model 'm1' -ApiKey $sec
$ep = Get-OpenUIEndpoint
Check 'endpoint is session scoped and never prints the key' ($ep.Model -ceq 'm1' -and $ep.HasApiKey -and $ep.BaseUrl -ceq 'http://localhost:1234/v1' -and (($ep | ConvertTo-Json) -notmatch 'sk-test'))
& $script:ModuleInfo { $script:Endpoint.Model = ''; $script:Endpoint.BaseUrl = ''; $script:Endpoint.ApiKey = $null }
# provider presets and key lookup order (explicit -> OPENUI_API_KEY -> provider variable)
$saved = @{}
foreach ($n in 'OPENUI_API_KEY', 'NEBIUS_API_KEY', 'OPENAI_API_KEY', 'OPENUI_BASE_URL', 'OPENUI_MODEL') { $saved[$n] = [Environment]::GetEnvironmentVariable($n); [Environment]::SetEnvironmentVariable($n, $null) }
try {
    $r0 = & $script:ModuleInfo { Resolve-OpenUIEndpoint }
    Check 'no provider and no key: nothing configured' (-not $r0.Model -and -not $r0.ApiKey)
    $env:NEBIUS_API_KEY = 'nk'
    $r1 = & $script:ModuleInfo { Resolve-OpenUIEndpoint }
    Check 'NEBIUS_API_KEY alone selects the Nebius flash preset' ($r1.Provider -ceq 'Nebius' -and $r1.ApiKey -ceq 'nk' -and $r1.Model -ceq 'deepseek-ai/DeepSeek-V4.1-Flash-1017-fast' -and $r1.MaxTokens -eq 12000 -and $r1.BaseUrl -ceq 'https://api.tokenfactory.nebius.com/v1') ($r1 | Out-String)
    $lo = & $script:ModuleInfo { New-OpenUILlmOptions (Resolve-OpenUIEndpoint -Provider NebiusPro) }
    $body = [OpenUI.Wpf.LlmClient]::BuildBody($lo, (New-Object 'System.Collections.Generic.List[object]'))
    Check 'preset body: model, max_tokens and thinking off' ($body.Contains('DeepSeek-V4-Pro-0813') -and $body.Contains('"max_tokens":12000') -and $body.Contains('"chat_template_kwargs":{"thinking":false}')) $body
    $env:OPENAI_API_KEY = 'ok'
    $r2 = & $script:ModuleInfo { Resolve-OpenUIEndpoint -Provider OpenAI }
    Check 'OpenAI preset uses OPENAI_API_KEY and no extra body' ($r2.ApiKey -ceq 'ok' -and $r2.BaseUrl -ceq 'https://api.openai.com/v1' -and -not $r2.ExtraBody)
    $env:OPENUI_API_KEY = 'gen'
    $r3 = & $script:ModuleInfo { Resolve-OpenUIEndpoint -Provider OpenAI }
    Check 'OPENUI_API_KEY beats the provider variable' ($r3.ApiKey -ceq 'gen')
    Set-OpenUIEndpoint -Provider Nebius -ApiKey (ConvertTo-SecureString 'explicit' -AsPlainText -Force)
    $r4 = & $script:ModuleInfo { Resolve-OpenUIEndpoint }
    Check 'explicit key beats the environment; Get-OpenUIEndpoint reports the provider without the key' ($r4.ApiKey -ceq 'explicit' -and (Get-OpenUIEndpoint).Provider -ceq 'Nebius' -and ((Get-OpenUIEndpoint | ConvertTo-Json) -notmatch 'explicit'))
    Set-OpenUIEndpoint -Provider Nebius -Model 'my-model'
    Check 'a model after -Provider overrides the preset model' ((& $script:ModuleInfo { Resolve-OpenUIEndpoint }).Model -ceq 'my-model')
    $thrown = $false
    try { Set-OpenUIEndpoint -BaseUrl 'http://x/v1' } catch { $thrown = $true }
    Check 'a custom endpoint needs BaseUrl and Model' $thrown
}
finally {
    foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
    & $script:ModuleInfo { $script:Endpoint.Provider = ''; $script:Endpoint.Model = ''; $script:Endpoint.BaseUrl = ''; $script:Endpoint.ApiKey = $null }
}
$names = @(Get-OpenUISample | ForEach-Object { $_.Name })
Check 'bundled samples are listed' (($names -contains 'process_dashboard') -and ($names -contains 'dashboard') -and ($names -contains 'showcase') -and (Get-OpenUISample process_dashboard).HasStream)
$lacking = @('Show-OpenUI', 'ConvertTo-OpenUI', 'Set-OpenUIEndpoint', 'Register-OpenUITool', 'Get-OpenUISample') | Where-Object { -not (Get-Command $_ -Module OpenUI -ErrorAction SilentlyContinue) }
Check 'the module exports the documented cmdlets' (@($lacking).Count -eq 0) ($lacking -join ',')
Check 'cmdlets have comment-based help with examples' (@((Get-Help Show-OpenUI -Examples).examples.example).Count -ge 3 -and (Get-Help Register-OpenUITool).Synopsis.Length -gt 10)

# ---- 11. Show-OpenUI: window host --------------------------------------------------------------------------------
$h = Show-OpenUI -Source 'root = Stack([TextContent("smoke"), Button("Ping", Action([@ToAssistant("ping")]))])' -Offscreen -Title 'smoke'
Check 'Show-OpenUI opens a window and returns a handle' ($h.IsOpen -and $h.Title -ceq 'smoke')
Check 'handle exposes the program' ($h.Source.Contains('TextContent("smoke")'))
$h.Close()
Check 'handle closes the window' ($h.WaitForClose(5000) -and -not $h.IsOpen)
$r = Show-OpenUI -Source '$n = 2
root = TextContent("hi " + $n)' -Offscreen -Wait -TimeoutSeconds 1
Check 'Show-OpenUI -Wait returns final state' ($r.Closed -and $r.State.'$n' -eq 2 -and $r.Source.Contains('$n = 2') -and @($r.Diagnostics).Count -eq 0) "$($r.State | ConvertTo-Json -Compress)"
$r = Show-OpenUI -Sample showcase -Offscreen -Wait -TimeoutSeconds 4 -ReplaySpeed 20
Check 'Show-OpenUI replays a sample stream without diagnostics' ($r.Source.Length -gt 1500 -and @($r.Diagnostics).Count -eq 0) "$($r.Source.Length) $($r.Diagnostics -join ';')"
$r = Show-OpenUI 'revenue dashboard with charts' -Offline -Offscreen -Wait -TimeoutSeconds 4 -ReplaySpeed 20
Check 'Show-OpenUI -Offline picks a sample for the prompt' ($r.Source -match 'Players online' -and @($r.Diagnostics).Count -eq 0) "$($r.Source.Length) $($r.Diagnostics -join ';')"
$r = $objs | ConvertTo-OpenUI -MaxItems 12 | Show-OpenUI -Offline -Offscreen -Wait -TimeoutSeconds 2
Check 'pipeline | ConvertTo-OpenUI | Show-OpenUI -Offline builds a dashboard' ($r.Source -match 'BarChart' -and $r.Source -match 'proc1' -and @($r.Diagnostics).Count -eq 0) "$($r.Diagnostics -join ';')"
# -Wait runs registered tools in the caller's runspace (closures work)
$script:seen = 0
Register-OpenUITool -Name closure_tool -Description 'x' -ScriptBlock { param($a) $script:seen++; @{ n = $script:seen } }
$r = Show-OpenUI -Source 'q = Query("closure_tool", {}, {n: 0})
root = TextContent("n=" + q.n)' -Offscreen -Wait -TimeoutSeconds 2
Check 'Show-OpenUI -Wait executes tools in the caller runspace' ($script:seen -ge 1 -and @($r.ToolCalls).Count -ge 1 -and @($r.Diagnostics).Count -eq 0) "$($script:seen) $($r.Diagnostics -join ';')"
Unregister-OpenUITool closure_tool
$threw = $false
$savedEnv = @{}
foreach ($n in 'OPENUI_API_KEY', 'NEBIUS_API_KEY', 'OPENUI_BASE_URL', 'OPENUI_MODEL') { $savedEnv[$n] = [Environment]::GetEnvironmentVariable($n); [Environment]::SetEnvironmentVariable($n, $null) }
try { Show-OpenUI -Prompt 'x' -Offscreen } catch { $threw = $_.Exception.Message -match 'No model endpoint' }
foreach ($n in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($n, $savedEnv[$n]) }
Check 'prompt without endpoint fails with guidance' $threw

# ---- 12. end to end against a local OpenAI-compatible server ------------------------------------------------------
$dashSrc = [System.IO.File]::ReadAllText((Join-Path $samples 'dashboard.oui')).Replace("`r`n", "`n")
$fake = New-Object OpenUI.Tests.FakeLlm
try {
    $fake.Replies.Enqueue($dashSrc)
    $fake.Replies.Enqueue('kpis = Stack([Metric("Players online", "2,000", "+9%", "success")], "row", "l")')
    $key = ConvertTo-SecureString 'sk-e2e-key' -AsPlainText -Force
    Set-OpenUIEndpoint -BaseUrl $fake.BaseUrl -Model 'fake-model' -ApiKey $key
    $h = Show-OpenUI -Prompt 'a dashboard' -Offscreen
    Check 'prompt box shows the -Prompt text' ($h.PromptText -ceq 'a dashboard')
    Check 'LLM stream: generation finishes' ($h.WaitIdle(15000))
    Start-Sleep -Milliseconds 300
    Check 'LLM stream: program received intact' ($h.Source.TrimEnd() -ceq $dashSrc.TrimEnd()) "$($h.Source.Length) vs $($dashSrc.Length)"
    Check 'LLM stream: no diagnostics' (@($h.Diagnostics).Count -eq 0) ($h.Diagnostics -join ';')
    Check 'LLM stream: key sent as bearer header only' ($fake.AuthHeaders[0] -ceq 'Bearer sk-e2e-key' -and -not $fake.Bodies[0].Contains('sk-e2e-key'))
    Check 'LLM stream: request carries the system prompt' ($fake.Bodies[0].Contains('"stream":true') -and $fake.Bodies[0].Contains('openui-lang') -and $fake.Bodies[0].Contains('"model":"fake-model"'))
    $h.Send('make the first metric 2,000')
    Check 'follow-up finishes' ($h.WaitIdle(15000))
    Start-Sleep -Milliseconds 300
    Check 'follow-up is an edit-mode patch merged into the program' ($h.Source.Contains('2,000') -and $h.Source.Contains('root = Stack') -and $h.Source.Contains('overview = TabItem') -and -not $h.Source.Contains('1,284')) $h.Source
    Check 'follow-up request carries the history' ($fake.Bodies.Count -eq 2 -and $fake.Bodies[1].Contains('Players online'))
    $h.Close()
    # an error object inside a 200 event stream is a failure with the provider's message
    $fake.RawReplies.Enqueue("data: {`"error`": {`"message`": `"Insufficient credits`", `"code`": 402}}`n`n")
    $h3 = Show-OpenUI -Prompt 'x' -Offscreen
    Check 'in-stream error: generation ends' ($h3.WaitIdle(15000))
    Check 'in-stream error: status shows the provider message' ($h3.Status -ceq 'Failed: Insufficient credits') $h3.Status
    $h3.Close()
    $h2 = Show-OpenUI -Source 'root = TextContent("x")' -Offscreen
    $fake.Dispose()
    $h2.Send('anything')
    $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.ElapsedMilliseconds -lt 12000 -and $h2.Status -notlike 'Failed*') { Start-Sleep -Milliseconds 200 }
    Check 'connection failure is shown in the status line' ($h2.Status -like 'Failed*' -or $h2.Status -like 'Offline*') $h2.Status
    $h2.Close()
}
finally { $fake.Dispose(); & $script:ModuleInfo { $script:Endpoint.Model = ''; $script:Endpoint.BaseUrl = ''; $script:Endpoint.ApiKey = $null } }
# ---- 13. host chrome follows the theme: tabs, scrollbars, confirm dialog; prompt box shows the prompt ------------------------------
$refsC = @([OpenUI.Wpf.WpfHost].Assembly.Location, ([OpenUI.Core.Library]).Assembly.Location, [System.Windows.Window].Assembly.Location,
    [System.Windows.UIElement].Assembly.Location, [System.Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlType].Assembly.Location)
if ($PSVersionTable.PSEdition -eq 'Desktop') { $refsC += @('System.dll', 'System.Core.dll') }
else { $refsC += @('System.Runtime', 'System.Collections', 'System.Threading', 'System.ObjectModel', 'System.ComponentModel.Primitives') }
if (-not ('OpenUI.Tests.ChromeProbe' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'ChromeProbe.cs') -ReferencedAssemblies $refsC }
function ColorOf($b) { if ($b -is [System.Windows.Media.SolidColorBrush]) { $b.Color.ToString() } else { '-' } }
function Find-Controls($root, [type]$t) { $a = New-Object System.Collections.ArrayList; Walk $root $a; $a | Where-Object { $_ -is $t } }
$cdef = New-Object OpenUI.Wpf.ToolDef
$cdef.Name = 'stop_process'; $cdef.Description = 'Stop a process by id.'; $cdef.Mutation = $true
foreach ($tn in 'Light', 'Dark') {
    $th = if ($tn -eq 'Dark') { [OpenUI.Wpf.Theme]::DarkTheme() } else { [OpenUI.Wpf.Theme]::Light() }
    $dlg = [OpenUI.Wpf.ConfirmDialog]::Build($null, $cdef, (Json '{"id":"4242"}'), $th)
    $btns = @(Find-Controls $dlg ([System.Windows.Controls.Button]))
    $cancel = $btns | Where-Object { $_.Content -eq 'Cancel' }
    $run = $btns | Where-Object { $_.Content -eq 'Run it' }
    $mono = @(Find-Controls $dlg ([System.Windows.Controls.TextBlock]) | Where-Object { $_.FontFamily.Source -ceq $th.FontMono.Source })
    $box = $mono[0].Parent
    Check "$tn dialog: title and window brushes" ($dlg.Title -ceq 'Allow this action?' -and (ColorOf $dlg.Background) -ceq (ColorOf $th.Window))
    Check "$tn dialog: primary button uses the theme primary fill, cancel is the secondary surface" ((ColorOf $run.Background) -ceq (ColorOf $th.Primary) -and (ColorOf $cancel.Background) -ceq (ColorOf $th.Surface) -and (ColorOf $run.Foreground) -ceq (ColorOf $th.PrimaryText))
    Check "$tn dialog: arguments in a themed monospace block" ($mono.Count -eq 1 -and $mono[0].Text.Contains('Tool: stop_process') -and $mono[0].Text.Contains('id = "4242"') -and (ColorOf $box.Background) -ceq (ColorOf $th.Sunk) -and (ColorOf $mono[0].Foreground) -ceq (ColorOf $th.Text))
    Check "$tn dialog: Esc cancels, Enter hits Cancel unless Run it is focused" ($cancel.IsCancel -and $cancel.IsDefault -and -not $run.IsDefault -and -not $run.IsCancel)
    $pr = Show-OpenUI -Source 'root = TextContent("chrome")' -Offscreen -Theme $tn -Title 'chrome'
    $tabs = @([OpenUI.Tests.ChromeProbe]::Tabs($pr))
    $sel = @($tabs | Where-Object { $_ -like '*|True|*' })[0]
    $uns = @($tabs | Where-Object { $_ -like '*|False|*' })[0]
    Check "$tn tabs: segmented control, selected header sits on a surface pill" ($tabs.Count -eq 3 -and $sel -ceq ('UI|#00FFFFFF|' + (ColorOf $th.Text) + '|True|' + (ColorOf $th.Surface))) ($tabs -join ' ; ')
    Check "$tn tabs: unselected header is muted on the track" ($uns -like ('*|#00FFFFFF|' + (ColorOf $th.Muted) + '|False|#00FFFFFF')) ($tabs -join ' ; ')
    Check "$tn scrollbars use the themed style" ([OpenUI.Tests.ChromeProbe]::HasScrollBarStyle($pr))
    $pr.Close(); [void]$pr.WaitForClose(5000)
}

# ---- 14. motion (visual only; on for this block, off everywhere else) ------------------------
[OpenUI.Wpf.Motion]::Enabled = $true
$tb = New-Object System.Windows.Controls.TextBlock
$mt = New-Object OpenUI.Wpf.Meta
[OpenUI.Wpf.Motion]::CountUp($tb, '1,234 MB', $mt)
Check 'count-up: starts below the final value' ($tb.Text -cne '1,234 MB')
[void](Pump-Until { $tb.Text -ceq '1,234 MB' } 2000)
Check 'count-up: ends on the exact text' ($tb.Text -ceq '1,234 MB')
[OpenUI.Wpf.Motion]::CountUp($tb, '12.5%', $mt)
[void](Pump-Until { $tb.Text -ceq '12.5%' } 2000)
Check 'count-up: decimals and suffix survive' ($tb.Text -ceq '12.5%')
[OpenUI.Wpf.Motion]::CountUp($tb, 'n/a', $mt)
Check 'count-up: non-numbers are shown as is' ($tb.Text -ceq 'n/a')
$fe = New-Object System.Windows.Controls.Border
[OpenUI.Wpf.Motion]::Enter($fe)
Check 'enter: fades and slides while running' ($fe.RenderTransform -is [System.Windows.Media.TranslateTransform])
[void](Pump-Until { $fe.RenderTransform.Value.IsIdentity } 2000)
Check 'enter: settles with no leftover transform and full opacity' ($fe.RenderTransform.Value.IsIdentity -and $fe.Opacity -eq 1)
[OpenUI.Wpf.Motion]::Enabled = $false
$fe2 = New-Object System.Windows.Controls.Border
[OpenUI.Wpf.Motion]::Enter($fe2)
Check 'motion switch off: nothing animates' ($fe2.RenderTransform.Value.IsIdentity)

Check 'no unhandled dispatcher exceptions' ([OpenUI.Wpf.WpfHost]::UnhandledErrors.Count -eq 0) (([OpenUI.Wpf.WpfHost]::UnhandledErrors) -join ';')

Write-Host ('wpf {0}/{1}' -f $script:passed, $script:total)
if ($script:passed -ne $script:total) { exit 1 }
exit 0
