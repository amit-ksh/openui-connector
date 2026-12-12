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
    param([string[]]$Files = $script:CoreSources, [string]$Salt = '')
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $ms = New-Object System.IO.MemoryStream
        $tag = [System.Text.Encoding]::UTF8.GetBytes(('{0}|{1}|{2}|' -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion.Major, $Salt))
        $ms.Write($tag, 0, $tag.Length)
        foreach ($f in $Files) {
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

function Initialize-OpenUIWpf {
    # Compile (or load the cached build of) the WPF renderer and window host (src\Wpf\*.cs).
    # Done lazily: only cmdlets that need WPF pay for it, and later imports load the cached DLL.
    if ('OpenUI.Wpf.WpfHost' -as [type]) { return }
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { throw 'OpenUI: the WPF renderer needs Windows.' }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Net.Http
    if ($PSVersionTable.PSEdition -eq 'Desktop') { try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { } }
    $core = ([OpenUI.Core.Library]).Assembly.Location
    if (-not $core) { throw 'OpenUI: the core assembly was compiled in memory; clear %LOCALAPPDATA%\OpenUI\cache and re-import the module.' }
    $refs = @($core,
        [System.Windows.Window].Assembly.Location,
        [System.Windows.UIElement].Assembly.Location,
        [System.Windows.DependencyObject].Assembly.Location,
        [System.Xaml.XamlType].Assembly.Location,
        [System.Management.Automation.PSObject].Assembly.Location,
        [System.Net.Http.HttpClient].Assembly.Location)
    if ($PSVersionTable.PSEdition -eq 'Core') { $refs = @($refs | Where-Object { $_ -notlike '*System.Net.Http.dll' }) }
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $refs += @('System.dll', 'System.Core.dll', [System.Collections.Concurrent.BlockingCollection[object]].Assembly.Location) }
    else {
        $refs += @('System.Collections', 'System.Collections.Concurrent', 'System.Net.Http', 'System.Runtime', 'System.Threading', 'System.Threading.Thread', 'System.Net.Primitives',
            'System.Collections.NonGeneric', 'System.Linq', 'System.Memory', 'Microsoft.Win32.Registry', 'System.Runtime.Extensions',
            'System.ComponentModel.Primitives', 'System.ComponentModel', 'System.ComponentModel.TypeConverter', 'System.ObjectModel',
            'System.Runtime.InteropServices', 'System.Text.Encoding.Extensions', 'System.Console', 'System.Net.Requests', 'System.Xml.ReaderWriter',
            'System.Private.Uri', 'System.Diagnostics.Process')
    }
    $files = @(Get-ChildItem -Path (Join-Path $script:ModuleRoot 'src\Wpf') -Filter '*.cs' | Sort-Object Name | ForEach-Object { $_.FullName })
    $dll = $null
    try { $dll = Join-Path (Get-OpenUICacheDirectory) ('OpenUI.Wpf-{0}.dll' -f (Get-OpenUISourceHash -Files $files -Salt ([System.IO.Path]::GetFileName($core)))) } catch { $dll = $null }
    if ($dll -and (Test-Path -LiteralPath $dll)) {
        try { Add-Type -Path $dll -ErrorAction Stop; return } catch { Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue }
    }
    if ($dll) {
        try {
            Add-Type -Path $files -ReferencedAssemblies $refs -OutputAssembly $dll -IgnoreWarnings -ErrorAction Stop
            if (-not ('OpenUI.Wpf.WpfHost' -as [type])) { Add-Type -Path $dll -ErrorAction Stop }
            return
        } catch {
            if ('OpenUI.Wpf.WpfHost' -as [type]) { return }
            Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue
        }
    }
    Add-Type -Path $files -ReferencedAssemblies $refs -IgnoreWarnings -ErrorAction Stop
}

Initialize-OpenUICore

# ---- session state (never persisted; the API key is only ever held as a SecureString) -------
$script:Endpoint = [pscustomobject]@{ Provider = ''; BaseUrl = ''; Model = ''; ApiKey = $null; Temperature = -1.0 }
$script:Tools = [ordered]@{}
$script:SamplesDir = Join-Path $PSScriptRoot 'samples'
$script:LibraryPath = Join-Path $PSScriptRoot 'libraries\openui-wpf.library.json'

foreach ($f in (Get-ChildItem -Path (Join-Path $PSScriptRoot 'Public') -Filter '*.ps1' -ErrorAction SilentlyContinue | Sort-Object Name)) { . $f.FullName }

Export-ModuleMember -Function Get-OpenUICoreInfo, Show-OpenUI, ConvertTo-OpenUI, Set-OpenUIEndpoint, Get-OpenUIEndpoint,
    Register-OpenUITool, Unregister-OpenUITool, Get-OpenUITool, Register-OpenUIDemoTools, Get-OpenUISample
