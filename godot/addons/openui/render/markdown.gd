## Minimal, safe Markdown -> BBCode for a RichTextLabel (used by `MarkDownRenderer`).
##
## Safety rule: every character of model text is escaped BEFORE any formatting is added, so
## BBCode typed by the model ("[url=...]", "[img]res://...[/img]", "[color=...]") can only ever
## show up as literal text. The only tags this file emits are [b] [i] [code] [font_size=N]
## (and their closers), plus [lb]/[rb] for literal brackets. Links and images in Markdown are
## not interpreted: `[text](url)` renders as the plain text `[text](url)`.
##
## Supported: # to ###### headings, **bold**, *italic*, `inline code`, fenced ``` code blocks,
## "-", "*" and "+" bullet lists, "1." numbered lists, "> " quotes and "---" rules.
class_name OUIMarkdown
extends RefCounted

const HEADING_SIZES := [0, 26, 22, 19, 17, 16, 15]


## Escape `s` so that RichTextLabel shows it literally.
static func escape(s: String) -> String:
	var out := ""
	for i in s.length():
		var ch := s[i]
		if ch == "[":
			out += "[lb]"
		elif ch == "]":
			out += "[rb]"
		else:
			out += ch
	return out


static func to_bbcode(markdown: String) -> String:
	var lines := markdown.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var out := PackedStringArray()
	var in_fence := false
	for line in lines:
		if line.strip_edges().begins_with("```"):
			if in_fence:
				out.append("[/code]")
			else:
				out.append("[code]")
			in_fence = not in_fence
			continue
		if in_fence:
			out.append(escape(line))
			continue
		out.append(_block(line))
	if in_fence:
		out.append("[/code]")  # unterminated fence while streaming
	return "\n".join(out)


static func _block(line: String) -> String:
	var t := line.strip_edges(false, true)
	var stripped := t.strip_edges()
	if stripped == "":
		return ""
	if stripped.length() >= 3 and (stripped.replace("-", "") == "" or stripped.replace("*", "") == "" or stripped.replace("_", "") == ""):
		return "--------------------"
	var level := 0
	while level < t.length() and t[level] == "#":
		level += 1
	if level >= 1 and level <= 6 and t.length() > level and t[level] == " ":
		return "[font_size=%d][b]%s[/b][/font_size]" % [HEADING_SIZES[level], _inline(t.substr(level + 1).strip_edges())]
	var indent := t.length() - t.strip_edges(true, false).length()
	var pad := " ".repeat(mini(indent, 8))
	var body := t.strip_edges(true, false)
	if body.length() > 2 and body[0] in ["-", "*", "+"] and body[1] == " ":
		return pad + "• " + _inline(body.substr(2))
	var digits := 0
	while digits < body.length() and body[digits] >= "0" and body[digits] <= "9":
		digits += 1
	if digits > 0 and digits < 10 and body.length() > digits + 1 and body[digits] == "." and body[digits + 1] == " ":
		return pad + body.substr(0, digits + 1) + " " + _inline(body.substr(digits + 2))
	if body.begins_with("> "):
		return "[i]" + _inline(body.substr(2)) + "[/i]"
	return _inline(t)


## Inline code first (its content stays raw), then **bold**, then *italic*, each one only
## when properly closed, so tags never interleave.
static func _inline(s: String) -> String:
	var parts := s.split("`")
	if parts.size() % 2 == 0:
		# Unclosed backtick: it is literal text.
		parts = _rejoin_last(parts, "`")
	var out := ""
	for i in parts.size():
		if i % 2 == 1:
			out += "[code]" + escape(parts[i]) + "[/code]"
		else:
			out += _emphasis(parts[i], "**", "b", true)
	return out


static func _emphasis(s: String, marker: String, tag: String, nested: bool) -> String:
	var parts := s.split(marker)
	if parts.size() % 2 == 0:
		parts = _rejoin_last(parts, marker)
	var out := ""
	for i in parts.size():
		var piece := _emphasis(parts[i], "*", "i", false) if nested else escape(parts[i])
		if i % 2 == 1 and parts[i] != "":
			out += "[%s]%s[/%s]" % [tag, piece, tag]
		elif i % 2 == 1:
			out += marker + marker
		else:
			out += piece
	return out


static func _rejoin_last(parts: PackedStringArray, marker: String) -> PackedStringArray:
	var n := parts.size()
	var merged := parts.slice(0, n - 2)
	merged.append(parts[n - 2] + marker + parts[n - 1])
	return merged
