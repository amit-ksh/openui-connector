# Byte-exact golden test of the system prompt builder against the output of lang-core's
# generateSystemPrompt (godot/tests/golden/*). Prints "prompt N/N". Nonzero exit on failure.
. (Join-Path $PSScriptRoot 'TestCommon.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
function Read-Utf8([string]$path) { [System.IO.File]::ReadAllText($path, $utf8) }

$cases = New-Object System.Collections.ArrayList
$libText = Read-Utf8 (Join-Path $script:FixturesDir 'library.json')
[void]$cases.Add(@{ Name = 'library'; Library = [OpenUI.Core.Json]::Parse($libText); Options = $null; Golden = Join-Path $script:GoldenDir 'prompt_library.txt' })
$upstream = Join-Path $script:RepoRoot 'godot\addons\openui\libraries\upstream\openui-react-ui.spec.json'
[void]$cases.Add(@{ Name = 'react_ui'; Library = [OpenUI.Core.Json]::Parse((Read-Utf8 $upstream)); Options = $null; Golden = Join-Path $script:GoldenDir 'prompt_react_ui.txt' })
foreach ($f in (Get-ChildItem -Path $script:GoldenDir -Filter '*.case.json' | Sort-Object Name)) {
    $c = [OpenUI.Core.Json]::Parse((Read-Utf8 $f.FullName))
    $base = $f.Name.Substring(0, $f.Name.Length - '.case.json'.Length)
    [void]$cases.Add(@{ Name = $base; Library = $c.Get('library'); Options = $c.Get('promptOptions'); Golden = Join-Path $script:GoldenDir ($base + '.txt') })
}

$passed = 0
foreach ($c in $cases) {
    $want = Read-Utf8 $c.Golden
    $got = [OpenUI.Net.PromptBuilder]::Generate($c.Library, $c.Options)
    if ([string]::Equals($got, $want, [System.StringComparison]::Ordinal)) { $passed++ }
    else {
        $n = [Math]::Min($got.Length, $want.Length)
        $at = 0
        while ($at -lt $n -and $got[$at] -eq $want[$at]) { $at++ }
        $from = [Math]::Max(0, $at - 40)
        Write-Host ("FAIL {0}: first difference at {1}: got [{2}] want [{3}] (lengths {4}/{5})" -f $c.Name, $at,
            $got.Substring($from, [Math]::Min(80, $got.Length - $from)), $want.Substring($from, [Math]::Min(80, $want.Length - $from)), $got.Length, $want.Length)
    }
}
Write-Host ('prompt {0}/{1}' -f $passed, $cases.Count)
if ($passed -ne $cases.Count) { exit 1 }
exit 0
