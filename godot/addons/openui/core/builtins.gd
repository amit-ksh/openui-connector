## Built-in functions, action steps and reserved call names (language.md §3.4, §6.3).
class_name OUIBuiltins
extends RefCounted

## name -> [kind, param names, lazy]
const CALLS := {
	"Count": ["function", ["array"], false],
	"First": ["function", ["array"], false],
	"Last": ["function", ["array"], false],
	"Sum": ["function", ["numbers"], false],
	"Avg": ["function", ["numbers"], false],
	"Min": ["function", ["numbers"], false],
	"Max": ["function", ["numbers"], false],
	"Sort": ["function", ["array", "field", "direction"], false],
	"Filter": ["function", ["array", "field", "operator", "value"], false],
	"Round": ["function", ["number", "decimals"], false],
	"Abs": ["function", ["number"], false],
	"Floor": ["function", ["number"], false],
	"Ceil": ["function", ["number"], false],
	"Each": ["function", ["array", "varName", "template"], true],
	"Run": ["action", ["ref"], true],
	"ToAssistant": ["action", ["message", "context"], false],
	"OpenUrl": ["action", ["url"], false],
	"Set": ["action", ["variable", "value"], true],
	"Reset": ["action", ["variable"], true],
	"Action": ["action", ["steps"], true],
}

const RESERVED := ["Query", "Mutation"]

## Parser-level step names -> runtime step types.
const STEP_TYPES := {
	"Run": "run", "ToAssistant": "continue_conversation", "OpenUrl": "open_url",
	"Set": "set", "Reset": "reset",
}

## Action $defs every library has (used to classify `$ref`s as data, not components).
const ACTION_DEF_NAMES := ["ActionExpression", "OpenUrl", "ToAssistant"]


static func is_builtin(name: String) -> bool:
	return CALLS.has(name)


static func is_reserved(name: String) -> bool:
	return name in RESERVED


static func is_builtin_function(name: String) -> bool:
	return CALLS.has(name) and CALLS[name][0] == "function"


static func is_step(name: String) -> bool:
	return CALLS.has(name) and CALLS[name][0] == "action"


## CallDef: {kind, params: [ParamDef], builtin, lazy}
static func builtin_call_defs() -> Dictionary:
	var out := {}
	for name in CALLS:
		var spec: Array = CALLS[name]
		var params: Array = []
		for p in spec[1]:
			params.append({"name": p, "required": name == "Action"})
		out[name] = {"kind": spec[0], "params": params, "builtin": true, "lazy": spec[2]}
	return out


static func _resolve_field(obj: Variant, path: String) -> Variant:
	if path == "" or obj == null:
		return null
	var cur: Variant = obj
	for p in path.split("."):
		if cur == null:
			return null
		cur = OUIEval.member_of(cur, p)
	return cur


static func _is_numeric_value(v: Variant) -> bool:
	if OUIEcma.is_number(v):
		return true
	return OUIEcma.is_string(v) and String(v) != "" and not is_nan(OUIEcma.string_to_number(String(v)))


static func _elementwise(value: Variant, fn: Callable) -> Variant:
	if typeof(value) == TYPE_ARRAY:
		var out: Array = []
		for item in value:
			out.append(_elementwise(item, fn))
		return out
	return fn.call(OUIEcma.to_number(value))


static func _sum(arr: Array) -> float:
	var s := 0.0
	for v in arr:
		s += OUIEcma.to_number(v)
	return s


## Runs a non-lazy built-in function on named, evaluated args.
static func call_function(name: String, args: Dictionary) -> Variant:
	match name:
		"Count":
			var a = args.get("array")
			return float(a.size()) if typeof(a) == TYPE_ARRAY else 0.0
		"First":
			var a = args.get("array")
			return a[0] if typeof(a) == TYPE_ARRAY and a.size() > 0 else null
		"Last":
			var a = args.get("array")
			return a[-1] if typeof(a) == TYPE_ARRAY and a.size() > 0 else null
		"Sum":
			var a = args.get("numbers")
			return _sum(a) if typeof(a) == TYPE_ARRAY else 0.0
		"Avg":
			var a = args.get("numbers")
			return _sum(a) / a.size() if typeof(a) == TYPE_ARRAY and a.size() > 0 else 0.0
		"Min", "Max":
			var a = args.get("numbers")
			if typeof(a) != TYPE_ARRAY or a.size() == 0:
				return 0.0
			var acc := OUIEcma.to_number(a[0])
			for v in a:
				var x := OUIEcma.to_number(v)
				acc = minf(acc, x) if name == "Min" else maxf(acc, x)
			return acc
		"Sort":
			return _sort(args)
		"Filter":
			return _filter(args)
		"Round":
			var dv = args.get("decimals")
			var d := OUIEcma.to_number(dv) if dv != null else 0.0
			var factor := pow(10.0, d)
			return _elementwise(args.get("number"), func(x: float) -> float:
				return OUIEcma.math_round(x * factor) / factor)
		"Abs":
			return _elementwise(args.get("number"), func(x: float) -> float: return absf(x))
		"Floor":
			return _elementwise(args.get("number"), func(x: float) -> float: return floorf(x))
		"Ceil":
			return _elementwise(args.get("number"), func(x: float) -> float: return ceilf(x))
	return null


static func _sort(args: Dictionary) -> Variant:
	var arr = args.get("array")
	if typeof(arr) != TYPE_ARRAY:
		return arr
	var f := "" if args.get("field") == null else OUIEcma.to_js_string(args.get("field"))
	var dir = args.get("direction")
	var desc := (OUIEcma.to_js_string(dir) if dir != null else "asc") == "desc"
	# Decorate with index: Godot's sort_custom is not stable.
	var items: Array = []
	for i in arr.size():
		items.append([arr[i], i])
	items.sort_custom(func(x: Array, y: Array) -> bool:
		var av = _resolve_field(x[0], f) if f != "" else x[0]
		var bv = _resolve_field(y[0], f) if f != "" else y[0]
		var cmp := 0.0
		if _is_numeric_value(av) and _is_numeric_value(bv):
			cmp = OUIEcma.to_number(av) - OUIEcma.to_number(bv)
		else:
			var sa := "" if av == null else OUIEcma.to_js_string(av)
			var sb := "" if bv == null else OUIEcma.to_js_string(bv)
			cmp = float(OUIEcma.locale_compare(sa, sb))
		if desc:
			cmp = -cmp
		if cmp == 0.0:
			return x[1] < y[1]
		return cmp < 0.0)
	var out: Array = []
	for it in items:
		out.append(it[0])
	return out


static func _filter(args: Dictionary) -> Variant:
	var arr = args.get("array")
	if typeof(arr) != TYPE_ARRAY:
		return []
	var f := "" if args.get("field") == null else OUIEcma.to_js_string(args.get("field"))
	var o := "==" if args.get("operator") == null else OUIEcma.to_js_string(args.get("operator"))
	var value = args.get("value")
	var out: Array = []
	for item in arr:
		var v = _resolve_field(item, f) if f != "" else item
		var keep := false
		match o:
			"==": keep = OUIEcma.loose_equals(v, value)
			"!=": keep = not OUIEcma.loose_equals(v, value)
			">": keep = OUIEcma.to_number(v) > OUIEcma.to_number(value)
			"<": keep = OUIEcma.to_number(v) < OUIEcma.to_number(value)
			">=": keep = OUIEcma.to_number(v) >= OUIEcma.to_number(value)
			"<=": keep = OUIEcma.to_number(v) <= OUIEcma.to_number(value)
			"contains":
				var sv := "" if v == null else OUIEcma.to_js_string(v)
				var sq := "" if value == null else OUIEcma.to_js_string(value)
				keep = sv.contains(sq)
		if keep:
			out.append(item)
	return out
