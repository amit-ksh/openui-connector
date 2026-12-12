function Get-OpenUISample {
    <#
    .SYNOPSIS
    Lists the bundled sample programs (OpenUI Lang) and their recorded streams.

    .DESCRIPTION
    Samples work offline: Show-OpenUI -Sample NAME replays the recorded stream (or shows the
    static program) with no model and no key. Run powershell\tools\sync-samples.ps1 to refresh
    the copies of the Godot samples.

    .PARAMETER Name
    Sample name or wildcard. Default: all.

    .EXAMPLE
    Get-OpenUISample | Format-Table Name, HasStream

    .EXAMPLE
    (Get-OpenUISample process_dashboard).Source
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Name = '*')
    foreach ($f in (Get-ChildItem -Path $script:SamplesDir -Filter '*.oui' -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $n = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        if ($n -notlike $Name) { continue }
        $stream = Join-Path $script:SamplesDir ($n + '.stream.json')
        [pscustomobject]@{
            PSTypeName = 'OpenUI.Sample'
            Name       = $n
            HasStream  = (Test-Path -LiteralPath $stream)
            Path       = $f.FullName
            StreamPath = if (Test-Path -LiteralPath $stream) { $stream } else { $null }
            Source     = [System.IO.File]::ReadAllText($f.FullName)
        }
    }
}
