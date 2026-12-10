## Source preparation (language.md §1.2), implicit closing (§4) and the
## statement splitter (§1.4).
class_name OUISource
extends RefCounted

const T := OUILexer.T

static var _stmt_start_re: RegEx
static var _fence_re: RegEx
static var _tag_eq_re: RegEx
static var _lead_comments_re: RegEx


static func _init_regex() -> void:
	if _stmt_start_re != null:
		return
	_stmt_start_re = RegEx.create_from_string("^\\s*\\$?[A-Za-z_]\\w*\\s*=(?!=)")
	_fence_re = RegEx.create_from_string("^[ \\t]*```[ \\t]*([\\w.+-]*)[ \\t]*(.*?)[ \\t]*\\r?$")
	_tag_eq_re = RegEx.create_from_string("^=(?!=)")
	_lead_comments_re = RegEx.create_from_string("^(\\s*(//|#)[^\\n]*\\n)+")


static func starts_statement(line: String) -> bool:
	_init_regex()
	return _stmt_start_re.search(line) != null


static func _opener_code(tag: String, rest: String) -> Variant:
	if starts_statement(rest):
		return rest
	if tag != "" and _tag_eq_re.search(rest) != null:
		return tag + " " + rest
	return null


static func _scan_code(line: String, state: Dictionary) -> void:
	var i := 0
	var n := line.length()
	while i < n:
		var c := line[i]
		if state["open"]:
			if c == "\\":
				i += 1
			elif c == "\"":
				state["open"] = false
		elif c == "\"":
			state["open"] = true
		elif c == "(" or c == "[" or c == "{":
			state["depth"] += 1
		elif (c == ")" or c == "]" or c == "}") and state["depth"] > 0:
			state["depth"] -= 1
		i += 1


static func _starts_program(block: String) -> bool:
	_init_regex()
	var stripped := _lead_comments_re.sub(block, "", false)
	return starts_statement(stripped)


## Extract the program from markdown code fences, or return the input.
static func strip_fences(input: String) -> String:
	_init_regex()
	if not input.contains("```"):
		return input
	var blocks: Array[String] = []
	var outside: PackedStringArray = []
	var body: Variant = null  # PackedStringArray or null
	var script := false
	var scan := {"open": false, "depth": 0}
	for line in input.split("\n"):
		var fence: RegExMatch = null if scan["open"] else _fence_re.search(line)
		if fence == null:
			if script:
				continue
			if body != null:
				body.append(line)
			else:
				outside.append(line)
			if scan["open"] or scan["depth"] > 0 or body != null or starts_statement(line):
				_scan_code(line, scan)
			continue
		scan["depth"] = 0
		var tag := fence.get_string(1)
		var rest := fence.get_string(2)
		if body != null:
			if not script:
				blocks.append("\n".join(body))
			body = null
			script = false
			continue
		if rest.contains("```"):
			continue
		var code: Variant = _opener_code(tag, rest)
		script = tag.to_lower() == "openui-js"
		body = PackedStringArray() if code == null else PackedStringArray([code])
	if body != null and not script:
		blocks.append("\n".join(body))
	for b in blocks:
		if _starts_program(b):
			return "\n".join(blocks)
	var unfenced := false
	for l in outside:
		if starts_statement(l):
			unfenced = true
			break
	var all_empty := true
	for b in blocks:
		if b.strip_edges() != "":
			all_empty = false
			break
	return "\n".join(outside) if (unfenced or all_empty) else "\n".join(blocks)


## Strip // and # comments outside strings (string state carries across lines).
static func strip_comments(input: String) -> String:
	var in_str := ""
	var out_lines: PackedStringArray = []
	for line in input.split("\n"):
		var result := line
		var i := 0
		var n := line.length()
		while i < n:
			var c := line[i]
			if in_str != "":
				if c == "\\" and i + 1 < n:
					i += 2
					continue
				if c == in_str:
					in_str = ""
				i += 1
				continue
			if c == "\"" or c == "'":
				in_str = c
				i += 1
				continue
			if c == "/" and i + 1 < n and line[i + 1] == "/":
				result = line.substr(0, i).rstrip(" \t\r\n")
				break
			if c == "#":
				result = line.substr(0, i).rstrip(" \t\r\n")
				break
			i += 1
		out_lines.append(result)
	return "\n".join(out_lines)


## JS String.prototype.trim() equivalent for program text.
static func js_trim(s: String) -> String:
	return OUIEcma.js_trim(s)


static func preprocess(input: String) -> String:
	return js_trim(strip_comments(strip_fences(js_trim(input))))


## Close unterminated strings and brackets. Returns {text, incomplete}.
static func auto_close(input: String) -> Dictionary:
	var stack: Array[String] = []
	var in_str := ""
	var esc := false
	for c in input:
		if esc:
			esc = false
			continue
		if c == "\\" and in_str != "":
			esc = true
			continue
		if in_str != "":
			if c == in_str:
				in_str = ""
			continue
		if c == "\"" or c == "'":
			in_str = c
			continue
		if c == "(" or c == "[" or c == "{":
			stack.append(c)
		elif c == ")" and not stack.is_empty() and stack[-1] == "(":
			stack.pop_back()
		elif c == "]" and not stack.is_empty() and stack[-1] == "[":
			stack.pop_back()
		elif c == "}" and not stack.is_empty() and stack[-1] == "{":
			stack.pop_back()
	var incomplete := in_str != "" or not stack.is_empty()
	if not incomplete:
		return {"text": input, "incomplete": false}
	var out := input
	if in_str != "":
		if esc:
			out += "\\"
		out += in_str
	for j in range(stack.size() - 1, -1, -1):
		out += ")" if stack[j] == "(" else ("]" if stack[j] == "[" else "}")
	return {"text": out, "incomplete": true}


## Split a token stream into raw statements: {id, id_t, tokens, start, end}.
static func split(tokens: Array) -> Array:
	var stmts: Array = []
	var pos := 0
	var count := tokens.size()
	while pos < count:
		while pos < count and tokens[pos]["t"] == T.NEWLINE:
			pos += 1
		if pos >= count or tokens[pos]["t"] == T.EOF:
			break
		var tok: Dictionary = tokens[pos]
		var tt: int = tok["t"]
		if tt != T.IDENT and tt != T.TYPE and tt != T.STATEVAR:
			while pos < count and tokens[pos]["t"] != T.NEWLINE and tokens[pos]["t"] != T.EOF:
				pos += 1
			continue
		pos += 1
		if pos >= count or tokens[pos]["t"] != T.EQUALS:
			while pos < count and tokens[pos]["t"] != T.NEWLINE and tokens[pos]["t"] != T.EOF:
				pos += 1
			continue
		pos += 1
		var expr: Array = []
		var depth := 0
		var ternary := 0
		while pos < count and tokens[pos]["t"] != T.EOF:
			var et: int = tokens[pos]["t"]
			if et == T.NEWLINE and depth <= 0 and ternary <= 0:
				var peek := pos + 1
				while peek < count and tokens[peek]["t"] == T.NEWLINE:
					peek += 1
				var next_t: int = tokens[peek]["t"] if peek < count else T.EOF
				if next_t == T.QUESTION or (next_t == T.COLON and ternary > 0):
					pos += 1
					continue
				break
			if et == T.NEWLINE:
				pos += 1
				continue
			if et == T.LPAREN or et == T.LBRACK or et == T.LBRACE:
				depth += 1
			elif (et == T.RPAREN or et == T.RBRACK or et == T.RBRACE) and depth > 0:
				depth -= 1
			elif et == T.QUESTION and depth == 0:
				ternary += 1
			elif et == T.COLON and depth == 0 and ternary > 0:
				ternary -= 1
			expr.append(tokens[pos])
			pos += 1
		if not expr.is_empty():
			var end_pos: int = tokens[pos]["start"] if pos < count else -1
			stmts.append({"id": tok["v"], "id_t": tt, "tokens": expr, "start": tok["start"], "end": end_pos})
	return stmts
