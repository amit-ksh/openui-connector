function ConvertTo-OpenUI {
    <#
    .SYNOPSIS
    Turns pipeline objects into a compact, size-capped data context for Show-OpenUI.

    .DESCRIPTION
    Collects the objects, keeps a chosen set of scalar properties (by default the first 12
    scalar ones), caps rows and characters, and returns an OpenUI.Context object. Pipe it to
    Show-OpenUI: with a model the data goes into the prompt as JSON, with -Offline a dashboard
    (metrics, chart, table) is built from it locally.

    .PARAMETER InputObject
    Objects from the pipeline.

    .PARAMETER Property
    Properties to keep (wildcards allowed). Default: the first 12 scalar properties.

    .PARAMETER Name
    A label for the data set. Default: the type name of the first object.

    .PARAMETER MaxItems
    Most rows kept (default 50).

    .PARAMETER MaxChars
    Most characters of JSON kept; rows are dropped from the end to fit (default 12000).

    .EXAMPLE
    Get-Process | ConvertTo-OpenUI -Property Name, Id, CPU, WS -MaxItems 25 | Show-OpenUI -Prompt 'Dashboard of the heaviest processes'

    .EXAMPLE
    Get-Service | ConvertTo-OpenUI -Property Name, Status | Show-OpenUI -Offline
    #>
    [CmdletBinding()]
    [OutputType('OpenUI.Context')]
    param(
        [Parameter(ValueFromPipeline)][AllowNull()][object]$InputObject,
        [string[]]$Property,
        [string]$Name,
        [ValidateRange(1, 1000)][int]$MaxItems = 50,
        [ValidateRange(500, 200000)][int]$MaxChars = 12000
    )
    begin { $items = New-Object System.Collections.ArrayList }
    process { if ($PSBoundParameters.ContainsKey('InputObject')) { [void]$items.Add($InputObject) } }
    end { New-OpenUIContext -Items $items -Property $Property -Name $Name -MaxItems $MaxItems -MaxChars $MaxChars }
}

function New-OpenUIContext {
    param([System.Collections.IList]$Items, [string[]]$Property, [string]$Name, [int]$MaxItems = 50, [int]$MaxChars = 12000)
    Initialize-OpenUIWpf
    if (-not $Name) {
        $Name = 'items'
        if ($Items.Count -gt 0 -and $null -ne $Items[0]) {
            $t = $Items[0]
            if ($t -is [psobject] -and $t.PSObject.TypeNames.Count -gt 0) { $Name = $t.PSObject.TypeNames[0].Split('.')[-1] }
        }
    }
    $table = [OpenUI.Wpf.PsConvert]::Table($Items, $Property, $Name, $MaxItems, $MaxChars)
    [pscustomobject]@{
        PSTypeName = 'OpenUI.Context'
        Name       = $Name
        Count      = [int]$table.Get('count')
        Shown      = [int]$table.Get('shown')
        Truncated  = [bool]$table.Get('truncated')
        Columns    = @($table.Get('columns'))
        Json       = [OpenUI.Core.Json]::Stringify($table)
        Data       = $table
    }
}
