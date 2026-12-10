## Tokenizer for OpenUI Lang (language.md §1.3). Lexing never fails.
class_name OUILexer
extends RefCounted

enum T {
	NEWLINE, LPAREN, RPAREN, LBRACK, RBRACK, LBRACE, RBRACE, COMMA, COLON, EQUALS,
	K_TRUE, K_FALSE, K_NULL, EOF, STR, NUM, IDENT, TYPE, STATEVAR, DOT,
	PLUS, MINUS, STAR, SLASH, PERCENT, EQEQ, NOTEQ, GT, LT, GTE, LTE,
	AND, OR, NOT, QUESTION, BUILTIN,
}

const _C_NL := 10
const _C_CR := 13
const _C_TAB := 9
const _C_SPACE := 32


static func _is_digit(c: int) -> bool:
	return c >= 48 and c <= 57


static func _is_alpha(c: int) -> bool:
	return (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or c == 95


static func _is_alnum(c: int) -> bool:
	return _is_alpha(c) or _is_digit(c)


static func _tok(t: int, start: int, v: Variant = null) -> Dictionary:
	return {"t": t, "v": v, "start": start}


static func tokenize(src: String) -> Array:
	var tokens: Array = []
	var i := 0
	var n := src.length()
	while i < n:
		while i < n:
			var w := src.unicode_at(i)
			if w == _C_SPACE or w == _C_TAB or w == _C_CR:
				i += 1
			else:
				break
		if i >= n:
			break
		var c := src.unicode_at(i)
		var nx := src.unicode_at(i + 1) if i + 1 < n else -1
		var s := i
		match c:
			10:
				tokens.append(_tok(T.NEWLINE, s)); i += 1; continue
			40:
				tokens.append(_tok(T.LPAREN, s)); i += 1; continue
			41:
				tokens.append(_tok(T.RPAREN, s)); i += 1; continue
			91:
				tokens.append(_tok(T.LBRACK, s)); i += 1; continue
			93:
				tokens.append(_tok(T.RBRACK, s)); i += 1; continue
			123:
				tokens.append(_tok(T.LBRACE, s)); i += 1; continue
			125:
				tokens.append(_tok(T.RBRACE, s)); i += 1; continue
			44:
				tokens.append(_tok(T.COMMA, s)); i += 1; continue
			58:
				tokens.append(_tok(T.COLON, s)); i += 1; continue
			61:  # =
				if nx == 61:
					tokens.append(_tok(T.EQEQ, s)); i += 2
				else:
					tokens.append(_tok(T.EQUALS, s)); i += 1
				continue
			33:  # !
				if nx == 61:
					tokens.append(_tok(T.NOTEQ, s)); i += 2
				else:
					tokens.append(_tok(T.NOT, s)); i += 1
				continue
			62:  # >
				if nx == 61:
					tokens.append(_tok(T.GTE, s)); i += 2
				else:
					tokens.append(_tok(T.GT, s)); i += 1
				continue
			60:  # <
				if nx == 61:
					tokens.append(_tok(T.LTE, s)); i += 2
				else:
					tokens.append(_tok(T.LT, s)); i += 1
				continue
			38:  # & or &&
				tokens.append(_tok(T.AND, s)); i += 2 if nx == 38 else 1; continue
			124:  # | or ||
				tokens.append(_tok(T.OR, s)); i += 2 if nx == 124 else 1; continue
			46:
				tokens.append(_tok(T.DOT, s)); i += 1; continue
			63:
				tokens.append(_tok(T.QUESTION, s)); i += 1; continue
			43:
				tokens.append(_tok(T.PLUS, s)); i += 1; continue
			42:
				tokens.append(_tok(T.STAR, s)); i += 1; continue
			35:  # # comment
				while i < n and src.unicode_at(i) != _C_NL:
					i += 1
				continue
			47:  # / or // comment
				if nx == 47:
					while i < n and src.unicode_at(i) != _C_NL:
						i += 1
				else:
					tokens.append(_tok(T.SLASH, s)); i += 1
				continue
			37:
				tokens.append(_tok(T.PERCENT, s)); i += 1; continue
			34:  # "
				i = _lex_double_string(src, i, tokens)
				continue
			39:  # '
				i = _lex_single_string(src, i, tokens)
				continue
		if c == 45:  # -
			var prev_t: int = tokens[-1]["t"] if tokens.size() > 0 else -1
			var after_value := prev_t in [T.NUM, T.STR, T.IDENT, T.TYPE, T.RPAREN, T.RBRACK,
				T.K_TRUE, T.K_FALSE, T.K_NULL, T.STATEVAR, T.BUILTIN]
			if after_value or not _is_digit(nx):
				tokens.append(_tok(T.MINUS, s)); i += 1
				continue
		if _is_digit(c) or (c == 45 and _is_digit(nx)):
			if c == 45:
				i += 1
			while i < n and _is_digit(src.unicode_at(i)):
				i += 1
			if i < n and src.unicode_at(i) == 46 and i + 1 < n and _is_digit(src.unicode_at(i + 1)):
				i += 1
				while i < n and _is_digit(src.unicode_at(i)):
					i += 1
			if i < n and (src.unicode_at(i) == 101 or src.unicode_at(i) == 69):
				i += 1
				if i < n and (src.unicode_at(i) == 43 or src.unicode_at(i) == 45):
					i += 1
				while i < n and _is_digit(src.unicode_at(i)):
					i += 1
			tokens.append(_tok(T.NUM, s, OUIEcma.string_to_number(src.substr(s, i - s))))
			continue
		if c == 36 and _is_alpha(nx):  # $name
			i += 1
			while i < n and _is_alnum(src.unicode_at(i)):
				i += 1
			tokens.append(_tok(T.STATEVAR, s, src.substr(s, i - s)))
			continue
		if _is_alpha(c):
			while i < n and _is_alnum(src.unicode_at(i)):
				i += 1
			var word := src.substr(s, i - s)
			if word == "true":
				tokens.append(_tok(T.K_TRUE, s))
			elif word == "false":
				tokens.append(_tok(T.K_FALSE, s))
			elif word == "null":
				tokens.append(_tok(T.K_NULL, s))
			else:
				var kind := T.TYPE if (c >= 65 and c <= 90) else T.IDENT
				tokens.append(_tok(kind, s, word))
			continue
		if c == 64 and _is_alpha(nx):  # @name
			i += 1
			var ns := i
			while i < n and _is_alnum(src.unicode_at(i)):
				i += 1
			tokens.append(_tok(T.BUILTIN, s, src.substr(ns, i - ns)))
			continue
		i += 1  # skip any other character
	tokens.append(_tok(T.EOF, n))
	return tokens


static func _lex_double_string(src: String, i: int, tokens: Array) -> int:
	var start := i
	var n := src.length()
	i += 1
	var closed := false
	while i < n:
		var c := src.unicode_at(i)
		if c == 92:
			i += 2
		elif c == 34:
			i += 1
			closed = true
			break
		else:
			i += 1
	if i > n:
		i = n
	var raw := src.substr(start, i - start)
	var candidate := raw if closed else raw + "\""
	var decoded: Variant = json_string_decode(candidate)
	if decoded == null:
		# Same fallback as the reference: strip a leading and a trailing quote.
		var stripped := raw
		if stripped.begins_with("\""):
			stripped = stripped.substr(1)
		if stripped.ends_with("\""):
			stripped = stripped.substr(0, stripped.length() - 1)
		decoded = stripped
	tokens.append(_tok(T.STR, start, decoded))
	return i


static func _lex_single_string(src: String, i: int, tokens: Array) -> int:
	var start := i
	var n := src.length()
	i += 1
	var out := ""
	while i < n:
		var ch := src[i]
		if ch == "\\":
			i += 1
			if i < n:
				var esc := src[i]
				match esc:
					"'": out += "'"
					"\\": out += "\\"
					"n": out += "\n"
					"t": out += "\t"
					_: out += esc
				i += 1
		elif ch == "'":
			i += 1
			break
		else:
			out += ch
			i += 1
	tokens.append(_tok(T.STR, start, out))
	return i


## Strict JSON string literal decoding (like JSON.parse on a quoted string).
## Returns null when the literal is not valid JSON.
static func json_string_decode(lit: String) -> Variant:
	var n := lit.length()
	if n < 2 or lit[0] != "\"" or lit[n - 1] != "\"":
		return null
	var out := ""
	var i := 1
	while i < n - 1:
		var c := lit.unicode_at(i)
		if c == 34:
			return null  # unescaped quote inside
		if c < 32:
			return null  # raw control character
		if c != 92:
			out += lit[i]
			i += 1
			continue
		if i + 1 >= n - 1:
			return null
		var e := lit[i + 1]
		match e:
			"\"": out += "\""
			"\\": out += "\\"
			"/": out += "/"
			"b": out += "\b"
			"f": out += "\f"
			"n": out += "\n"
			"r": out += "\r"
			"t": out += "\t"
			"u":
				if i + 6 > n - 1:
					return null
				var hex := lit.substr(i + 2, 4)
				if not hex.is_valid_hex_number(false):
					return null
				var code := hex.hex_to_int()
				# Surrogate pair
				if code >= 0xD800 and code <= 0xDBFF and i + 12 <= n - 1 and lit.substr(i + 6, 2) == "\\u":
					var hex2 := lit.substr(i + 8, 4)
					if hex2.is_valid_hex_number(false):
						var low := hex2.hex_to_int()
						if low >= 0xDC00 and low <= 0xDFFF:
							out += char(0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00))
							i += 12
							continue
				out += char(code)
				i += 6
				continue
			_:
				return null
		i += 2
	return out
