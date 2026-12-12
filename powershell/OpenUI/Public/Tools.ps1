function Register-OpenUITool {
    <#
    .SYNOPSIS
    Registers a named tool that generated OpenUI programs may call with Query() or Mutation().

    .DESCRIPTION
    The model never supplies code. It can only call tools you register here, by name, with
    arguments that arrive as a hashtable. Windows opened afterwards by Show-OpenUI can use them.

    Where the script block runs:
      * Show-OpenUI (no -Wait): in a private runspace on a worker thread, from the script text.
        It sees the default cmdlets only; closures and $using: are not available.
      * Show-OpenUI -Wait: in YOUR runspace, on the calling thread, while the window is open
        (closures, imported modules and variables work).

    A -Mutation tool changes things. Each call first shows a confirmation dialog that names
    the exact tool and its arguments; nothing runs unless the user presses "Run it".

    .PARAMETER Name
    Tool name as the model writes it, e.g. get_processes (letters, digits, underscore).

    .PARAMETER ScriptBlock
    Receives one hashtable of arguments (param($Arguments) or $args[0]). Return a value, a
    hashtable or objects; they are converted to plain data. Throw to report an error.

    .PARAMETER Description
    Told to the model.

    .PARAMETER InputSchema
    JSON-schema-like hashtable (or JSON string), e.g. @{ type='object'; properties=@{ top=@{ type='number' } } }.

    .PARAMETER OutputSchema
    Optional shape of the result; the model uses it for Query defaults.

    .PARAMETER Mutation
    The tool changes state. Requires user confirmation on every call.

    .EXAMPLE
    Register-OpenUITool -Name get_services -Description 'Running services' -ScriptBlock {
        param($a)
        @{ rows = @(Get-Service | Where-Object Status -eq Running | Select-Object -First 10 | ForEach-Object { @{ name = $_.Name } }) }
    } -InputSchema @{ type = 'object'; properties = @{} }

    .EXAMPLE
    Register-OpenUITool -Name restart_service -Mutation -Description 'Restart a Windows service' `
        -InputSchema @{ type = 'object'; properties = @{ name = @{ type = 'string' } }; required = @('name') } `
        -ScriptBlock { param($a) Restart-Service -Name $a.name -ErrorAction Stop; @{ message = "restarted $($a.name)" } }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z_][A-Za-z0-9_]*$')][string]$Name,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [string]$Description = '',
        [object]$InputSchema = @{ type = 'object'; properties = @{} },
        [object]$OutputSchema,
        [switch]$Mutation,
        [switch]$PassThru
    )
    $script:Tools[$Name] = [pscustomobject]@{
        PSTypeName   = 'OpenUI.Tool'
        Name         = $Name
        Description  = $Description
        InputSchema  = $InputSchema
        OutputSchema = $OutputSchema
        Mutation     = [bool]$Mutation
        ScriptBlock  = $ScriptBlock
    }
    if ($PassThru) { $script:Tools[$Name] }
}

function Unregister-OpenUITool {
    <#
    .SYNOPSIS
    Removes a registered tool (wildcards allowed).
    .EXAMPLE
    Unregister-OpenUITool get_services
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Name)
    foreach ($k in @($script:Tools.Keys)) { if ($k -like $Name) { $script:Tools.Remove($k) } }
}

function Get-OpenUITool {
    <#
    .SYNOPSIS
    Lists the registered tools.
    .EXAMPLE
    Get-OpenUITool | Format-Table Name, Mutation, Description
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Name = '*')
    foreach ($t in $script:Tools.Values) { if ($t.Name -like $Name) { $t } }
}

function ConvertTo-OpenUISchema {
    param([object]$Schema)
    if ($null -eq $Schema) { return $null }
    $json = if ($Schema -is [string]) { $Schema } else { ConvertTo-Json -InputObject $Schema -Depth 12 -Compress }
    $o = [OpenUI.Core.Json]::Parse($json)
    if ($o -isnot [OpenUI.Core.OMap]) { throw 'A tool schema must be a JSON object.' }
    return , $o
}

function New-OpenUIBroker {
    # A ToolBroker holding every registered tool (the window host calls it on the UI thread).
    param([switch]$CallerMode, [string]$ConfirmPolicy = 'Ask')
    Initialize-OpenUIWpf
    $b = New-Object OpenUI.Wpf.ToolBroker
    $b.CallerMode = [bool]$CallerMode
    $b.ConfirmPolicy = $ConfirmPolicy
    foreach ($t in $script:Tools.Values) {
        $d = New-Object OpenUI.Wpf.ToolDef
        $d.Name = $t.Name
        $d.Description = $t.Description
        $d.InputSchema = ConvertTo-OpenUISchema $t.InputSchema
        $d.OutputSchema = ConvertTo-OpenUISchema $t.OutputSchema
        $d.Mutation = $t.Mutation
        $d.Script = $t.ScriptBlock
        $d.ScriptText = $t.ScriptBlock.ToString()
        $b.Add($d)
    }
    return , $b
}

function Register-OpenUIDemoTools {
    <#
    .SYNOPSIS
    Registers the demo tools used by the process_dashboard sample: get_processes and stop_process.

    .DESCRIPTION
    get_processes lists the busiest processes (read only). stop_process is a SAFE FAKE by
    default: it only reports what it would do. Pass -AllowMutations to make it really call
    Stop-Process (the confirmation dialog still appears for every call, and critical system
    processes and the PowerShell host itself are always refused).

    .PARAMETER AllowMutations
    Let stop_process actually stop the process.

    .EXAMPLE
    Register-OpenUIDemoTools
    Show-OpenUI -Sample process_dashboard -Offline

    .EXAMPLE
    Register-OpenUIDemoTools -AllowMutations   # really stops processes, after confirmation
    #>
    [CmdletBinding()]
    param([switch]$AllowMutations)
    Register-OpenUITool -Name get_processes -Description 'Busiest processes: count and rows of {name, id, cpu (seconds), memoryMB}.' -InputSchema @{
        type = 'object'; properties = @{ top = @{ type = 'number'; description = 'How many rows (max 25).' } }
    } -OutputSchema @{
        type = 'object'; properties = @{ count = @{ type = 'number' }; rows = @{ type = 'array'; items = @{ type = 'object'; properties = @{
            name = @{ type = 'string' }; id = @{ type = 'number' }; cpu = @{ type = 'number' }; memoryMB = @{ type = 'number' } } } } }
    } -ScriptBlock {
        param($a)
        $top = 8
        if ($a -and $a.top) { $top = [Math]::Max(1, [Math]::Min([int]$a.top, 25)) }
        $rows = @(Get-Process | Sort-Object CPU -Descending | Select-Object -First $top | ForEach-Object {
            @{ name = $_.ProcessName; id = $_.Id; cpu = [Math]::Round([double]$_.CPU, 1); memoryMB = [Math]::Round($_.WorkingSet64 / 1MB, 1) } })
        @{ count = $rows.Count; rows = $rows }
    }
    $real = if ($AllowMutations) { '$true' } else { '$false' }
    $body = @'
param($a)
$real = __REAL__
$id = 0
if (-not $a -or -not [int]::TryParse([string]$a.id, [ref]$id) -or $id -le 4) { throw 'Enter the numeric id of a process (greater than 4).' }
if ($id -eq $PID) { throw 'Refusing to stop the PowerShell host process.' }
$p = Get-Process -Id $id -ErrorAction SilentlyContinue
if (-not $p) { throw "No process with id $id." }
$protected = 'system','idle','csrss','wininit','winlogon','services','lsass','smss','svchost','dwm','explorer','registry','memory compression'
if ($protected -contains $p.ProcessName.ToLowerInvariant()) { throw "Refusing to stop the protected process $($p.ProcessName)." }
if (-not $real) {
    @{ dryRun = $true; message = "Dry run: would stop $($p.ProcessName) (pid $id). Nothing was changed. Register the demo tools with -AllowMutations to really stop it." }
} else {
    Stop-Process -Id $id -ErrorAction Stop
    @{ dryRun = $false; message = "Stopped $($p.ProcessName) (pid $id)." }
}
'@
    $body = $body.Replace('__REAL__', $real)
    Register-OpenUITool -Name stop_process -Mutation -Description 'Stop a process by id.' -InputSchema @{
        type = 'object'; properties = @{ id = @{ type = 'number'; description = 'Process id.' } }; required = @('id')
    } -ScriptBlock ([scriptblock]::Create($body))
}
