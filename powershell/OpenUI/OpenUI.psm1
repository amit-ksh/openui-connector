# OpenUI module: compiles the C# core (src\*.cs) at import with Add-Type and loads it.
#
# Windows PowerShell 5.1 compiles with the .NET Framework CodeDom compiler (C# 5 only);
# PowerShell 7 uses Roslyn. The sources stay inside the C# 5 subset so both work.
# The compiled DLL is cached under %LOCALAPPDATA%\OpenUI\cache, keyed by the source hash
# and the PowerShell edition, so later imports only load it.

Set-StrictMode -Version 2.0

$script:ModuleRoot = $PSScriptRoot
$script:CoreSources = @(Get-ChildItem -Path (Join-Path $PSScriptRoot 'src') -Filter '*.cs' | Sort-Object Name | ForEach-Object { $_.FullName })
$script:CoreAssemblyPath = $null

function Get-OpenUISourceHash {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $ms = New-Object System.IO.MemoryStream
        $tag = [System.Text.Encoding]::UTF8.GetBytes(('{0}|{1}|' -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion.Major))
        $ms.Write($tag, 0, $tag.Length)
        foreach ($f in $script:CoreSources) {
            $b = [System.IO.File]::ReadAllBytes($f)
            $ms.Write($b, 0, $b.Length)
        }
        $ms.Position = 0
        return ([System.BitConverter]::ToString($sha.ComputeHash($ms)) -replace '-', '').Substring(0, 16).ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-OpenUICacheDirectory {
    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = [System.IO.Path]::GetTempPath() }
    $dir = Join-Path (Join-Path $base 'OpenUI') 'cache'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $dir
}

function Initialize-OpenUICore {
    # Compile (or load the cached build of) the C# core. Safe to call repeatedly.
    if ('OpenUI.Core.Library' -as [type]) { return }
    $refs = @()
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $refs = @('System.dll', 'System.Core.dll') }

    $dll = $null
    try {
        $dll = Join-Path (Get-OpenUICacheDirectory) ("OpenUI.Core-{0}.dll" -f (Get-OpenUISourceHash))
    } catch { $dll = $null }

    if ($dll -and (Test-Path -LiteralPath $dll)) {
        try {
            Add-Type -Path $dll -ErrorAction Stop
            $script:CoreAssemblyPath = $dll
            return
        } catch {
            Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue
        }
    }
    if ($dll) {
        try {
            Add-Type -Path $script:CoreSources -ReferencedAssemblies $refs -OutputAssembly $dll -ErrorAction Stop
            if (-not ('OpenUI.Core.Library' -as [type])) { Add-Type -Path $dll -ErrorAction Stop }
            $script:CoreAssemblyPath = $dll
            return
        } catch {
            if ('OpenUI.Core.Library' -as [type]) { return }
            Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue
        }
    }
    # Fallback: compile in memory (cache directory not writable).
    Add-Type -Path $script:CoreSources -ReferencedAssemblies $refs -ErrorAction Stop
}

function Get-OpenUICoreInfo {
    <#
    .SYNOPSIS
    Returns information about the loaded OpenUI C# core (assembly path, edition).
    #>
    [CmdletBinding()]
    param()
    [pscustomobject]@{
        Edition      = $PSVersionTable.PSEdition
        PSVersion    = $PSVersionTable.PSVersion.ToString()
        AssemblyPath = $script:CoreAssemblyPath
        Assembly     = ([OpenUI.Core.Library]).Assembly.FullName
        Sources      = $script:CoreSources.Count
    }
}

Initialize-OpenUICore
Export-ModuleMember -Function Get-OpenUICoreInfo
