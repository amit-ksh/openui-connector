# Shared setup for the test scripts: imports the module and compiles the C# test helpers.
Set-StrictMode -Version 2.0
$script:PsRoot = Split-Path -Parent $PSScriptRoot
$script:RepoRoot = Split-Path -Parent $script:PsRoot
$script:FixturesDir = Join-Path $script:RepoRoot 'spec-fixtures\1.0'
$script:GoldenDir = Join-Path $script:RepoRoot 'godot\tests\golden'

Import-Module (Join-Path $script:PsRoot 'OpenUI\OpenUI.psd1') -Force

$env:OPENUI_NO_ANIMATION = '1'
function Initialize-TestHelpers {
    if ('OpenUI.Tests.Conformance' -as [type]) { return }
    $info = Get-OpenUICoreInfo
    $core = ([OpenUI.Core.Library]).Assembly.Location
    $refs = @($core)
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $refs += @('System.dll', 'System.Core.dll') }
    else { $refs += @('System.Text.RegularExpressions', 'System.Collections', 'System.Net.HttpListener', 'System.Net.Primitives', 'System.Net.Sockets', 'System.Threading', 'System.Threading.Thread', 'System.Runtime', 'System.IO', 'System.Text.Encoding.Extensions', 'System.Collections.Specialized') }
    $src = @(Get-ChildItem -Path (Join-Path $PSScriptRoot 'src') -Filter '*.cs' | ForEach-Object { $_.FullName })
    Add-Type -Path $src -ReferencedAssemblies $refs -ErrorAction Stop
}
