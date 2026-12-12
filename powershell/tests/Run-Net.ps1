# Offline tests of the net layer: SSE parser (split mid-line and mid-code-point), event
# parsing and the stored-message protocol. Prints "net N/N". Nonzero exit on failure.
. (Join-Path $PSScriptRoot 'TestCommon.ps1')

$script:total = 0
$script:passed = 0
function Check([string]$name, [bool]$cond, [string]$detail = '') {
    $script:total++
    if ($cond) { $script:passed++ } else { Write-Host ("FAIL {0} {1}" -f $name, $detail) }
}
function U([int[]]$cps) { ($cps | ForEach-Object { [char]::ConvertFromUtf32($_) }) -join '' }
function Bytes([string]$s) { , ([System.Text.Encoding]::UTF8.GetBytes($s)) }
function Join-Events($events) { ($events | ForEach-Object { [OpenUI.Net.SseParser]::ParseEvent($_).Text }) -join '' }
function Json([object]$o) { [OpenUI.Core.Json]::Stringify($o) }

# ---- SSE split everywhere ---------------------------------------------------------------
$e = [char]0xE9; $o = [char]0xF6; $dash = [char]0x2014
$ja = U 0x65E5, 0x672C, 0x8A9E
$smile = U 0x1F600
$pieces = @("h${e}llo ", "w${o}rld $dash ", "$ja ", $smile, ' done')
$text = "h${e}llo w${o}rld $dash $ja $smile done"
$stream = ''
foreach ($p in $pieces) {
    $d = New-Object OpenUI.Core.OMap
    [void]$d.Put('content', $p)
    $ch = New-Object OpenUI.Core.OMap
    [void]$ch.Put('delta', $d)
    $lst = New-Object 'System.Collections.Generic.List[object]'
    $lst.Add($ch)
    $m = New-Object OpenUI.Core.OMap
    [void]$m.Put('choices', $lst)
    $stream += 'data: ' + (Json $m) + "`n`n"
}
$stream += "data: [DONE]`n`n"
$all = [System.Text.Encoding]::UTF8.GetBytes($stream)
foreach ($size in 1, 2, 3, 5, 7, 4096) {
    $p = New-Object OpenUI.Net.SseParser
    $events = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $all.Length; $i += $size) {
        $n = [Math]::Min($size, $all.Length - $i)
        $events.AddRange($p.Feed($all, $i, $n))
    }
    $events.AddRange($p.Finish())
    Check "sse split $size event count" ($events.Count -eq 6) "$($events.Count)"
    Check "sse split $size text intact" ((Join-Events $events) -ceq $text) (Join-Events $events)
    Check "sse split $size DONE last" ($events[$events.Count - 1] -ceq '[DONE]')
}

# ---- misc SSE ---------------------------------------------------------------------------
$p = New-Object OpenUI.Net.SseParser
$ev = @($p.Feed((Bytes (": keep-alive`r`nevent: message`r`ndata:no-space`r`ndata: second`r`n`r`ndata: x`n`n"))))
Check 'sse crlf/comment/multiline data' (($ev.Count -eq 2) -and ($ev[0] -ceq "no-space`nsecond") -and ($ev[1] -ceq 'x')) ($ev -join '|')
$p = New-Object OpenUI.Net.SseParser
Check 'sse no event before blank line' (@($p.Feed((Bytes "data: a`n"))).Count -eq 0)
$f = @($p.Finish())
Check 'sse finish flushes' (($f.Count -eq 1) -and ($f[0] -ceq 'a'))
$p = New-Object OpenUI.Net.SseParser
[void]$p.Feed((Bytes 'data: tail'))
$f = @($p.Finish())
Check 'sse finish flushes unterminated line' (($f.Count -eq 1) -and ($f[0] -ceq 'tail'))

# ---- event parsing ----------------------------------------------------------------------
$r = [OpenUI.Net.SseParser]::ParseEvent('{"choices":[{"delta":{"content":"hi"}}]}')
Check 'event text' (($r.Text -ceq 'hi') -and -not $r.Done)
$r = [OpenUI.Net.SseParser]::ParseEvent('{"choices":[{"delta":{"role":"assistant","content":null}}]}')
Check 'event null content' ($r.Text -ceq '')
$r = [OpenUI.Net.SseParser]::ParseEvent('{"choices":[]}')
Check 'event empty choices' (($r.Text -ceq '') -and ($r.Error -ceq ''))
Check 'event done' ([OpenUI.Net.SseParser]::ParseEvent(' [DONE] ').Done)
$r = [OpenUI.Net.SseParser]::ParseEvent('{"error":{"message":"bad key"}}')
Check 'event error' ($r.Error -ceq 'bad key')
$r = [OpenUI.Net.SseParser]::ParseEvent('{"choices":[{"message":{"content":"whole"}}]}')
Check 'event non-streaming message' ($r.Text -ceq 'whole')
Check 'event garbage ignored' ([OpenUI.Net.SseParser]::ParseEvent('not json').Text -ceq '')

# ---- messages ---------------------------------------------------------------------------
$M = [OpenUI.Net.Messages]
$stored = $M::WrapStored('root = A()', 'demo lib', '1.0.0', $true)
Check 'wrap_stored' ($stored -ceq "]]>openui:content?library=demo+lib%401.0.0`nroot = A()`n]]>openui:end") $stored
Check 'assistant strips markers' ($M::AssistantForModel($stored) -ceq 'root = A()')
$multi = "]]>openui:content`nold`n]]>openui:context`n{}`n]]>openui:end`n]]>openui:content`nnew`nline2`n]]>openui:context`n{`"a`":1}"
Check 'last content wins, context dropped' ($M::AssistantForModel($multi) -ceq "new`nline2")
Check 'mid-line content marker' ($M::AssistantForModel("root = A(`n]]>openui:content`nroot = B()") -ceq 'root = B()')
Check 'plain text untouched' ($M::AssistantForModel("root = A()`n") -ceq "root = A()`n")
$fs = New-Object OpenUI.Core.OMap; [void]$fs.Put('note', 'x')
$ctx = New-Object OpenUI.Core.OMap; [void]$ctx.Put('id', [double]42)
$u = $M::WrapUserAction('Save', $fs, $ctx)
Check 'wrap_user_action' ($u -ceq "]]>openui:content`nSave`n]]>openui:context`n[`"User clicked: Save`",{`"note`":`"x`"},{`"id`":42}]") $u
Check 'user for model' ($M::UserForModel($u) -ceq "Save`ncontext and form values = [`"User clicked: Save`",{`"note`":`"x`"},{`"id`":42}]")
$turns = New-Object 'System.Collections.Generic.List[object]'
foreach ($t in @(@('user', 'make ui'), @('assistant', $stored), @('user', $u))) {
    $tm = New-Object OpenUI.Core.OMap; [void]$tm.Put('role', $t[0]); [void]$tm.Put('content', $t[1]); $turns.Add($tm)
}
$b = $M::Build('SYS', $turns)
Check 'build order' (($b.Count -eq 4) -and ($b[0].Get('role') -ceq 'system') -and ($b[1].Get('content') -ceq 'make ui') -and ($b[2].Get('content') -ceq 'root = A()') -and ($b[3].Get('role') -ceq 'user'))

Write-Host ('net {0}/{1}' -f $script:passed, $script:total)
if ($script:passed -ne $script:total) { exit 1 }
exit 0
