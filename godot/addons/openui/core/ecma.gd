## ECMAScript value semantics required by OpenUI Lang (language.md §3.1).
##
## OpenUI Lang defines coercion, loose equality and number formatting by
## ECMA-262, so every number-to-string, comparison and truthiness check in the
## core goes through this file. Numbers are always floats inside the core.
class_name OUIEcma
extends RefCounted

const _JS_WS := " \t\n\r\u000b\u000c ﻿  "

static var _decimal_re: RegEx
static var _hex_re: RegEx
static var _bin_re: RegEx
static var _oct_re: RegEx
static var _parse_float_re: RegEx


static func _init_regex() -> void:
	if _decimal_re != null:
		return
	_decimal_re = RegEx.create_from_string("^[+-]?(?:\\d+\\.?\\d*(?:[eE][+-]?\\d+)?|\\.\\d+(?:[eE][+-]?\\d+)?)$")
	_hex_re = RegEx.create_from_string("^0[xX][0-9a-fA-F]+$")
	_bin_re = RegEx.create_from_string("^0[bB][01]+$")
	_oct_re = RegEx.create_from_string("^0[oO][0-7]+$")
	_parse_float_re = RegEx.create_from_string("^[+-]?(?:Infinity|\\d+\\.?\\d*(?:[eE][+-]?\\d+)?|\\.\\d+(?:[eE][+-]?\\d+)?)")


static func is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT


static func is_string(v: Variant) -> bool:
	return typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME


static func js_trim(s: String) -> String:
	var a := 0
	var b := s.length()
	while a < b and _JS_WS.contains(s[a]):
		a += 1
	while b > a and _JS_WS.contains(s[b - 1]):
		b -= 1
	return s.substr(a, b - a)


## ECMA-262 StringToNumber. Returns NAN when the text is not numeric.
static func string_to_number(s: String) -> float:
	_init_regex()
	var t := js_trim(s)
	if t == "":
		return 0.0
	if t == "Infinity" or t == "+Infinity":
		return INF
	if t == "-Infinity":
		return -INF
	if _decimal_re.search(t) != null:
		return t.to_float()
	if _hex_re.search(t) != null:
		return float(t.substr(2).hex_to_int())
	if _bin_re.search(t) != null:
		return float(t.substr(2).bin_to_int())
	if _oct_re.search(t) != null:
		var n := 0
		for ch in t.substr(2):
			n = n * 8 + int(ch)
		return float(n)
	return NAN


## Number(v) with NaN kept.
static func js_number(v: Variant) -> float:
	match typeof(v):
		TYPE_FLOAT, TYPE_INT:
			return float(v)
		TYPE_STRING, TYPE_STRING_NAME:
			return string_to_number(String(v))
		TYPE_BOOL:
			return 1.0 if v else 0.0
		TYPE_NIL:
			return 0.0
		TYPE_ARRAY:
			return string_to_number(to_js_string(v))
	return NAN


## OpenUI toNumber: number itself, numeric string or 0, true is 1, else 0. Never NaN.
static func to_number(v: Variant) -> float:
	match typeof(v):
		TYPE_FLOAT, TYPE_INT:
			return float(v)
		TYPE_STRING, TYPE_STRING_NAME:
			var n := string_to_number(String(v))
			return 0.0 if is_nan(n) else n
		TYPE_BOOL:
			return 1.0 if v else 0.0
	return 0.0


## JavaScript parseFloat: the longest numeric prefix, else NAN.
static func parse_float(s: String) -> float:
	_init_regex()
	var t := js_trim(s)
	var m := _parse_float_re.search(t)
	if m == null:
		return NAN
	var txt := m.get_string()
	if txt.ends_with("Infinity"):
		return -INF if txt.begins_with("-") else INF
	return txt.to_float()


## JavaScript ToBoolean.
static func truthy(v: Variant) -> bool:
	match typeof(v):
		TYPE_NIL:
			return false
		TYPE_BOOL:
			return v
		TYPE_FLOAT, TYPE_INT:
			var f := float(v)
			return not (f == 0.0 or is_nan(f))
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v) != ""
	return true


## ECMA-262 Number::toString(10).
static func number_to_string(x: float) -> String:
	if is_nan(x):
		return "NaN"
	if x == 0.0:
		return "0"
	if is_inf(x):
		return "Infinity" if x > 0 else "-Infinity"
	var neg := x < 0
	var sci := String.num_scientific(absf(x))
	# Split into digits and decimal exponent.
	var mant := sci
	var exp10 := 0
	var epos := sci.find("e")
	if epos >= 0:
		mant = sci.substr(0, epos)
		exp10 = sci.substr(epos + 1).to_int()
	var dot := mant.find(".")
	var int_part := mant if dot < 0 else mant.substr(0, dot)
	var frac_part := "" if dot < 0 else mant.substr(dot + 1)
	var digits := int_part + frac_part
	var point := int_part.length() + exp10  # n in ECMA-262
	# strip leading zeros
	while digits.length() > 1 and digits.begins_with("0"):
		digits = digits.substr(1)
		point -= 1
	# strip trailing zeros
	while digits.length() > 1 and digits.ends_with("0"):
		digits = digits.substr(0, digits.length() - 1)
	var k := digits.length()
	var n := point
	var out := ""
	if k <= n and n <= 21:
		out = digits + "0".repeat(n - k)
	elif 0 < n and n <= 21:
		out = digits.substr(0, n) + "." + digits.substr(n)
	elif -6 < n and n <= 0:
		out = "0." + "0".repeat(-n) + digits
	else:
		var e := n - 1
		var es := ("+" if e >= 0 else "-") + str(absi(e))
		if k == 1:
			out = digits + "e" + es
		else:
			out = digits.substr(0, 1) + "." + digits.substr(1) + "e" + es
	return ("-" + out) if neg else out


## String(v) for OpenUI values.
static func to_js_string(v: Variant) -> String:
	match typeof(v):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if v else "false"
		TYPE_FLOAT, TYPE_INT:
			return number_to_string(float(v))
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v)
		TYPE_ARRAY:
			var parts := PackedStringArray()
			for item in v:
				parts.append("" if item == null else to_js_string(item))
			return ",".join(parts)
		TYPE_DICTIONARY:
			return "[object Object]"
	return str(v)


## JavaScript strict equality (===) for OpenUI values: identity for containers.
static func strict_equals(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	if is_number(a) and is_number(b):
		return float(a) == float(b)
	if is_string(a) and is_string(b):
		return String(a) == String(b)
	if ta != tb:
		return false
	match ta:
		TYPE_NIL:
			return true
		TYPE_BOOL:
			return a == b
		TYPE_ARRAY, TYPE_DICTIONARY, TYPE_OBJECT:
			return is_same(a, b)
	return a == b


static func _is_object_like(v: Variant) -> bool:
	return typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_DICTIONARY


## ECMA-262 IsLooselyEqual for OpenUI values (no undefined).
static func loose_equals(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	# Same type
	if (is_number(a) and is_number(b)) or (is_string(a) and is_string(b)) or ta == tb:
		return strict_equals(a, b)
	if ta == TYPE_NIL or tb == TYPE_NIL:
		return false
	if is_number(a) and is_string(b):
		return float(a) == string_to_number(String(b))
	if is_string(a) and is_number(b):
		return string_to_number(String(a)) == float(b)
	if ta == TYPE_BOOL:
		return loose_equals(1.0 if a else 0.0, b)
	if tb == TYPE_BOOL:
		return loose_equals(a, 1.0 if b else 0.0)
	if (is_number(a) or is_string(a)) and _is_object_like(b):
		return loose_equals(a, to_js_string(b))
	if _is_object_like(a) and (is_number(b) or is_string(b)):
		return loose_equals(to_js_string(a), b)
	return false


## JavaScript Math.round: halves round towards +Infinity.
static func math_round(x: float) -> float:
	if is_nan(x) or is_inf(x):
		return x
	var r := floorf(x)
	if x - r >= 0.5:
		r += 1.0
	return r


# ── Collation (approximation of ICU root locale, as localeCompare uses) ─────

const _FOLD_FROM := "àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňòóôõöøōŏőŕŗřśŝşšţťŧùúûüũūŭůűųŵýÿŷźżžÀÁÂÃÄÅĀĂĄÇĆĈĊČĎĐÈÉÊËĒĔĖĘĚĜĞĠĢĤĦÌÍÎÏĨĪĬĮİĴĶĹĻĽĿŁÑŃŅŇÒÓÔÕÖØŌŎŐŔŖŘŚŜŞŠŢŤŦÙÚÛÜŨŪŬŮŰŲŴÝŸŶŹŻŽ"
const _FOLD_TO := "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnoooooooooorrrsssstttuuuuuuuuuuwyyyzzzAAAAAAAAACCCCCDDEEEEEEEEEGGGGHHIIIIIIIIIJKLLLLLNNNNOOOOOOOOORRRSSSSTTTUUUUUUUUUUWYYYZZZ"

static var _fold_map: Dictionary = {}


static func _fold(c: String) -> String:
	if _fold_map.is_empty():
		for i in _FOLD_FROM.length():
			_fold_map[_FOLD_FROM[i]] = _FOLD_TO[i]
	return _fold_map.get(c, c)


static func _primary_weight(c: String) -> Array:
	# Order classes like ICU root: whitespace/punctuation/symbols < digits < letters.
	var base := _fold(c).to_lower()
	var code := base.unicode_at(0)
	var cls := 0
	if (code >= 48 and code <= 57):
		cls = 1
	elif (code >= 97 and code <= 122) or code > 127:
		cls = 2
	return [cls, base]


## Approximates String.prototype.localeCompare with no arguments (ICU root).
static func locale_compare(a: String, b: String) -> int:
	# Primary: base letters, case and accents ignored.
	var n := mini(a.length(), b.length())
	for i in n:
		var wa := _primary_weight(a[i])
		var wb := _primary_weight(b[i])
		if wa[0] != wb[0]:
			return -1 if wa[0] < wb[0] else 1
		if wa[1] != wb[1]:
			return -1 if wa[1] < wb[1] else 1
	if a.length() != b.length():
		return -1 if a.length() < b.length() else 1
	# Secondary: unaccented before accented.
	for i in n:
		var fa := _fold(a[i]) == a[i]
		var fb := _fold(b[i]) == b[i]
		if fa != fb:
			return -1 if fa else 1
	# Tertiary: lowercase before uppercase.
	for i in n:
		var la := a[i] == a[i].to_lower()
		var lb := b[i] == b[i].to_lower()
		if la != lb:
			return -1 if la else 1
	if a == b:
		return 0
	return -1 if a < b else 1
