## Input validation rules (language.md §5.4).
class_name OUIRules
extends RefCounted

static var _email_re: RegEx
static var _scheme_re: RegEx

const _SPECIAL_SCHEMES := ["http", "https", "ftp", "ws", "wss"]


static func _init_regex() -> void:
	if _email_re != null:
		return
	_email_re = RegEx.create_from_string("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$")
	_scheme_re = RegEx.create_from_string("^([A-Za-z][A-Za-z0-9+.\\-]*):(.*)$")


## {required: true, minLength: 3} -> [{type, arg?}]
static func parse_structured(rules: Variant) -> Array:
	var out: Array = []
	if typeof(rules) != TYPE_DICTIONARY:
		return out
	for key in rules:
		var v: Variant = rules[key]
		if v == null or (typeof(v) == TYPE_BOOL and v == false):
			continue
		if typeof(v) == TYPE_BOOL and v == true:
			out.append({"type": key})
		else:
			out.append({"type": key, "arg": v})
	return out


static func is_empty_value(v: Variant) -> bool:
	match typeof(v):
		TYPE_NIL:
			return true
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v) == ""
		TYPE_ARRAY:
			return v.is_empty()
		TYPE_DICTIONARY:
			if v.has("value"):
				return is_empty_value(v["value"])
			return v.is_empty()
	return false


static func _is_url(s: String) -> bool:
	_init_regex()
	var m := _scheme_re.search(OUIEcma.js_trim(s))
	if m == null:
		return false
	var scheme := m.get_string(1).to_lower()
	var rest := m.get_string(2)
	if scheme in _SPECIAL_SCHEMES:
		var r := rest.lstrip("/\\")
		var host := r
		for sep in ["/", "?", "#", "\\"]:
			var at := host.find(sep)
			if at >= 0:
				host = host.substr(0, at)
		var at_sign := host.rfind("@")
		if at_sign >= 0:
			host = host.substr(at_sign + 1)
		return host != "" and not host.contains(" ")
	return true


## Returns an error message, or "" when the value passes every rule.
static func validate(value: Variant, rules: Array) -> String:
	_init_regex()
	for rule in rules:
		var err := _check(rule["type"], value, rule.get("arg"))
		if err != "":
			return err
	return ""


static func _check(type: String, value: Variant, arg: Variant) -> String:
	match type:
		"required":
			if is_empty_value(value):
				return "This field is required"
			if typeof(value) == TYPE_DICTIONARY and not value.is_empty():
				var all_bool := true
				var any_true := false
				for v in value.values():
					if typeof(v) != TYPE_BOOL:
						all_bool = false
					elif v:
						any_true = true
				if all_bool and not any_true:
					return "At least one option is required"
			return ""
		"email":
			if is_empty_value(value):
				return ""
			if not OUIEcma.is_string(value) or _email_re.search(String(value)) == null:
				return "Please enter a valid email"
			return ""
		"url":
			if is_empty_value(value):
				return ""
			if not OUIEcma.is_string(value) or not _is_url(String(value)):
				return "Please enter a valid URL"
			return ""
		"numeric":
			if is_empty_value(value):
				return ""
			if OUIEcma.is_number(value) and not is_nan(float(value)):
				return ""
			if OUIEcma.is_string(value) and not is_nan(OUIEcma.parse_float(String(value))) and String(value).strip_edges() != "":
				return ""
			return "Must be a number"
		"min", "max":
			if is_empty_value(value):
				return ""
			var n: float = float(value) if OUIEcma.is_number(value) else OUIEcma.parse_float(OUIEcma.to_js_string(value))
			if is_nan(n):
				return ""
			var lim := OUIEcma.js_number(arg)
			if type == "min":
				return "" if n >= lim else "Must be at least %s" % OUIEcma.number_to_string(lim)
			return "" if n <= lim else "Must be no more than %s" % OUIEcma.number_to_string(lim)
		"minLength", "maxLength":
			if is_empty_value(value) or not OUIEcma.is_string(value):
				return ""
			var lim := OUIEcma.js_number(arg)
			var len := String(value).length()
			if type == "minLength":
				return "" if len >= lim else "Must be at least %s characters" % OUIEcma.number_to_string(lim)
			return "" if len <= lim else "Must be no more than %s characters" % OUIEcma.number_to_string(lim)
		"pattern":
			if is_empty_value(value) or not OUIEcma.is_string(value) or not OUIEcma.is_string(arg):
				return ""
			var re := RegEx.new()
			if re.compile(String(arg)) != OK:
				return ""
			return "" if re.search(String(value)) != null else "Invalid format"
	return ""
