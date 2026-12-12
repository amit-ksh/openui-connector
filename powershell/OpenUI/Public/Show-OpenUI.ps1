function Show-OpenUI {
    <#
    .SYNOPSIS
    Opens a native WPF window that renders an OpenUI Lang interface.

    .DESCRIPTION
    The UI can come from a model (-Prompt, needs Set-OpenUIEndpoint, -Provider or the OPENUI_* environment
    variables), from a program you give (-Source), from a recorded stream (-Stream or
    -Sample) or, with -Offline, from the bundled samples and from piped objects.

    Safety: model output is parsed as OpenUI Lang and rendered with native controls; it is
    never executed and never parsed as XAML. It can only call tools you registered with
    Register-OpenUITool; tools that change things ask for confirmation first.

    By default the window opens without blocking and a handle object is returned
    (handle.Close(), .Source, .StateJson, .HostEventsJson, .WaitForClose(ms)).
    With -Wait the command blocks until the window is closed, runs registered tools in your
    own runspace meanwhile, and returns the final state and host events.

    .PARAMETER Prompt
    What to build, or (in an open window) the first message.

    .PARAMETER Source
    A complete OpenUI Lang program to show.

    .PARAMETER Stream
    Path of a recorded stream, a JSON array of {"t": milliseconds, "text": chunk}.

    .PARAMETER Sample
    Name of a bundled sample (see Get-OpenUISample).

    .PARAMETER InputObject
    Objects (or an OpenUI.Context from ConvertTo-OpenUI) used as data for the prompt.

    .PARAMETER Provider
    Use this provider preset (Nebius, NebiusPro, OpenAI) for this window instead of the
    session endpoint (see Set-OpenUIEndpoint). The key comes from the session key,
    OPENUI_API_KEY or the preset's variable (NEBIUS_API_KEY, OPENAI_API_KEY).

    .PARAMETER Record
    Path of a file that receives the model's stream as a replayable recording
    ([{"t": ms, "text": chunk}]) when a generation finishes.

    .PARAMETER Offline
    No model: pick a recorded sample for the prompt, or build a dashboard from piped objects.

    .PARAMETER Wait
    Block until the window closes; return the final state and host events.

    .PARAMETER PassThru
    With -Wait, return the window handle instead of the result.

    .PARAMETER Theme
    Light (default), Dark, or Auto (follows the Windows app theme).

    .PARAMETER ReplaySpeed
    Speed factor for recorded streams (default 1).

    .PARAMETER TimeoutSeconds
    With -Wait: close the window after this many seconds (0 = never). Useful in scripts and tests.

    .PARAMETER Offscreen
    Open the window far outside the screen (tests and automation).

    .PARAMETER AutoConfirm
    For automation and tests only: Allow or Deny mutating tool calls without asking.

    .EXAMPLE
    Show-OpenUI -Sample dashboard -Offline

    .EXAMPLE
    Show-OpenUI -Prompt 'A settings form with a dark mode switch and a volume slider'

    .EXAMPLE
    Get-Process | ConvertTo-OpenUI -Property Name, Id, CPU, WS | Show-OpenUI -Prompt 'Dashboard of the heaviest processes'

    .EXAMPLE
    Register-OpenUIDemoTools
    $r = Show-OpenUI -Sample process_dashboard -Wait
    $r.HostEvents
    #>
    [CmdletBinding()]
    [OutputType('OpenUI.Result', 'OpenUI.Window')]
    param(
        [Parameter(Position = 0)][string]$Prompt = '',
        [string]$Source = '',
        [string]$Stream = '',
        [ValidateSet('Nebius', 'NebiusPro', 'OpenAI')][string]$Provider,
        [string]$Record = '',
        [string]$Sample = '',
        [Parameter(ValueFromPipeline)][AllowNull()][object]$InputObject,
        [switch]$Offline,
        [switch]$Wait,
        [switch]$PassThru,
        [string]$Title = 'OpenUI',
        [ValidateSet('Auto', 'Light', 'Dark')][string]$Theme = 'Light',
        [double]$ReplaySpeed = 1.0,
        [string[]]$Property,
        [int]$MaxItems = 50,
        [ValidateSet('Ask', 'Allow', 'Deny')][string]$AutoConfirm = 'Ask',
        [switch]$Offscreen,
        [int]$TimeoutSeconds = 0
    )
    begin { $items = New-Object System.Collections.ArrayList }
    process { if ($PSBoundParameters.ContainsKey('InputObject')) { [void]$items.Add($InputObject) } }
    end {
        Initialize-OpenUIWpf
        $lib = [OpenUI.Core.Library]::LoadFile($script:LibraryPath)
        $o = New-Object OpenUI.Wpf.SurfaceOptions
        $o.Lib = $lib
        $o.Title = $Title
        $o.ThemeName = $Theme
        $o.Offline = [bool]$Offline
        $o.SamplesDir = $script:SamplesDir
        $o.Source = $Source
        $o.StreamPath = $Stream
        $o.Prompt = $Prompt
        $o.ReplaySpeed = $ReplaySpeed
        $o.Offscreen = [bool]$Offscreen
        if ($Record) { $o.RecordPath = $Record }

        if ($Sample) {
            $s = @(Get-OpenUISample $Sample)
            if ($s.Count -eq 0) { throw "No sample named '$Sample'. Try Get-OpenUISample." }
            if ($s[0].HasStream) { $o.StreamPath = $s[0].StreamPath } else { $o.Source = $s[0].Source }
        }
        if ($o.StreamPath -and -not (Test-Path -LiteralPath $o.StreamPath)) { throw "Stream file not found: $($o.StreamPath)" }

        $ctx = $null
        if ($items.Count -eq 1 -and $items[0] -is [psobject] -and $items[0].PSObject.TypeNames -contains 'OpenUI.Context') { $ctx = $items[0] }
        elseif ($items.Count -gt 0) { $ctx = New-OpenUIContext -Items $items -Property $Property -MaxItems $MaxItems }
        if ($ctx) { $o.Context = $ctx.Data; $o.ContextJson = $ctx.Json }

        $hasProgram = ($o.Source -ne '') -or ($o.StreamPath -ne '')
        if (-not $Offline -and -not $hasProgram) {
            $ep = Resolve-OpenUIEndpoint -Provider $Provider
            $local = $false
            $u = $null
            if ([Uri]::TryCreate($ep.BaseUrl, [UriKind]::Absolute, [ref]$u)) { $local = $u.IsLoopback }
            if ($ep.Model -and ($ep.ApiKey -or $local)) { $o.Llm = New-OpenUILlmOptions $ep }
            elseif ($Prompt) {
                throw 'No model endpoint is configured. Run Set-OpenUIEndpoint -Provider Nebius (key in NEBIUS_API_KEY or OPENUI_API_KEY) or Set-OpenUIEndpoint -BaseUrl <url> -Model <name> -ApiKey <SecureString> (or set OPENUI_BASE_URL, OPENUI_MODEL and OPENUI_API_KEY), or add -Offline to use the bundled samples.'
            }
            else { $o.Offline = $true }
        }
        elseif (-not $Offline) {
            # A program or stream was given: a model is optional (used for follow-ups).
            $ep = Resolve-OpenUIEndpoint -Provider $Provider
            if ($ep.Model -and $ep.ApiKey) { $o.Llm = New-OpenUILlmOptions $ep }
            else { $o.Offline = $true }
        }

        $broker = New-OpenUIBroker -CallerMode:$Wait -ConfirmPolicy $AutoConfirm
        $o.Broker = $broker
        $w = [OpenUI.Wpf.OpenUIWindow]::Open($o)

        if (-not $Wait) { return $w }
        try {
            $deadline = if ($TimeoutSeconds -gt 0) { [DateTime]::UtcNow.AddSeconds($TimeoutSeconds) } else { [DateTime]::MaxValue }
            while ($w.IsOpen -and [DateTime]::UtcNow -lt $deadline) {
                $call = $broker.TryTake(100)
                while ($null -ne $call) {
                    try {
                        $out = @(& $call.Def.Script $call.ArgsTable)
                        if ($out.Count -eq 0) { $call.Complete($null) }
                        elseif ($out.Count -eq 1) { $call.Complete($out[0]) }
                        else { $call.Complete($out) }
                    }
                    catch { $call.Fail($_.Exception.Message) }
                    $call = $broker.TryTake(0)
                }
            }
        }
        finally { if ($w.IsOpen) { $w.Close() } }
        if ($PassThru) { return $w }
        $state = $w.StateJson | ConvertFrom-Json
        $events = @($w.HostEventsJson | ConvertFrom-Json)
        [pscustomobject]@{
            PSTypeName  = 'OpenUI.Result'
            Closed      = $true
            Source      = $w.Source
            State       = $state
            HostEvents  = $events
            Diagnostics = @($w.Diagnostics)
            ToolCalls   = @($broker.Log)
        }
    }
}
