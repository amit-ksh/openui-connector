## Schema validation of materialized props and call args (language.md §8).
## Mirrors the reference lang-core validator: report every violation, then at
## each edge use the schema default, drop an optional value, or invalidate.
class_name OUIValidation
extends RefCounted

const SCALAR_TYPEOFS := ["string", "number", "boolean"]


## Materialization context.
class Ctx:
	extends RefCounted
	var syms: Dictionary = {}          # name -> AST
	var lib: OUILibrary = null
	var errors: Array = []
	var unres: Array = []
	var visited: Dictionary = {}
	var partial := false
	var current_statement_id: Variant = null
	var unreached: Variant = null      # Dictionary used as a set, or null
	var memo: Dictionary = {}


static func js_typeof(v: Variant) -> String:
	match typeof(v):
		TYPE_STRING, TYPE_STRING_NAME:
			return "string"
		TYPE_FLOAT, TYPE_INT:
			return "number"
		TYPE_BOOL:
			return "boolean"
		TYPE_NIL:
			return "object"
	return "object"


static func js_type(v: Variant) -> String:
	return "array" if typeof(v) == TYPE_ARRAY else js_typeof(v)


static func _json(v: Variant) -> String:
	if OUIEcma.is_number(v):
		return OUIEcma.number_to_string(float(v))
	return JSON.stringify(v)


static func ref_name(s: Dictionary) -> Variant:
	if typeof(s.get("$ref")) == TYPE_STRING:
		var parts := String(s["$ref"]).split("/")
		return parts[parts.size() - 1]
	return null


static func is_composite(s: Dictionary) -> bool:
	return s.has("$ref") or s.has("anyOf") or s.has("oneOf") or s.has("allOf")


## {expected_type?, enum_values?}
static func scalar_info(s: Dictionary) -> Dictionary:
	if typeof(s.get("enum")) == TYPE_ARRAY:
		return {"enum": s["enum"]}
	if s.has("const"):
		return {"enum": [s["const"]]}
	match s.get("type"):
		"string":
			return {"type": "string"}
		"number", "integer":
			return {"type": "number"}
		"boolean":
			return {"type": "boolean"}
	return {}


static func type_from_schema(prop: Variant) -> Variant:
	if typeof(prop) != TYPE_DICTIONARY:
		return null
	var r: Variant = ref_name(prop)
	if r != null:
		return r
	var leaf := scalar_info(prop)
	if leaf.has("enum"):
		var parts := PackedStringArray()
		for v in leaf["enum"]:
			parts.append(_json(v))
		return "|".join(parts)
	if leaf.has("type"):
		return leaf["type"]
	return prop.get("type") if typeof(prop.get("type")) == TYPE_STRING else null


static func params_signature(component: String, params: Array) -> String:
	var parts := PackedStringArray()
	for p in params:
		var t: Variant = type_from_schema(p.get("schema"))
		var marked: String = (p["name"] + "*") if p["required"] else p["name"]
		parts.append(marked + ": " + String(t) if t != null else marked)
	return "%s(%s)" % [component, ", ".join(parts)]


static func message_for(component: String, path: String, issue: Dictionary) -> String:
	match issue["code"]:
		"type-mismatch":
			return "field \"%s\" expects %s but got %s" % [path, issue.get("expected", ""), issue.get("actual", "")]
		"missing-required":
			return "missing required field \"%s\"%s" % [path, (" — signature: " + issue["signature"]) if issue.has("signature") else ""]
		"null-required":
			return "required field \"%s\" cannot be null%s" % [path, (" — signature: " + issue["signature"]) if issue.has("signature") else ""]
		"unknown-component":
			var avail := PackedStringArray(issue.get("available", []))
			return "Unknown component \"%s\" — not found in catalog or builtins%s" % [component, (". Available components: " + ", ".join(avail)) if not avail.is_empty() else ""]
		"inline-reserved":
			return "%s() must be declared as a top-level statement, not used inline as a value" % component
		"excess-args":
			return "%s takes %d arg(s), got %d (%d excess dropped)" % [component, issue["declared"], issue["got"], issue["got"] - issue["declared"]]
		"unknown-function":
			return "Unknown function \"@%s\": not a built-in or action step. The call evaluates to null" % component
		"query-cycle":
			return "Queries %s read each other's results, so none of them can run first. They do not run" % ", ".join(PackedStringArray(issue["cycle"]))
		"no-root":
			if issue["reason"] == "not-component":
				return "root does not evaluate to a component"
			if issue["reason"] == "fallback":
				return "No root statement. Rendering the first statement that calls the root component %s" % component
			return ("No root statement, and no statement calls the root component %s" % component) if component != "" else "No root statement"
	return issue["code"]


static func push_issue(ctx: Ctx, component: String, path: String, issue: Dictionary) -> void:
	var e := {
		"code": issue["code"],
		"component": component,
		"path": path,
		"message": message_for(component, path, issue),
		"statementId": ctx.current_statement_id,
	}
	if issue.has("signature"):
		e["hint"] = "Signature: " + String(issue["signature"])
	if issue["code"] == "no-root" and issue.get("reason") == "fallback":
		e["severity"] = "warning"
	ctx.errors.append(e)


## Default on invalid: schema default, else INVALID when required, else UNDEFINED (omit).
static func resolve_invalid(required: bool, has_default: bool, default_value: Variant) -> Variant:
	if has_default:
		return default_value
	return OUIAst.INVALID if required else OUIAst.UNDEFINED


static func _schema_default(prop: Variant) -> Array:
	if typeof(prop) == TYPE_DICTIONARY and prop.has("default"):
		return [true, prop["default"]]
	return [false, null]


static func _slot_ref_names(s: Dictionary) -> Array:
	var opts: Variant = s.get("anyOf", s.get("oneOf", [s]))
	var out: Array = []
	for o in opts:
		out.append(ref_name(o) if typeof(o) == TYPE_DICTIONARY else null)
	return out


static func _only_component_slot(s: Dictionary, ctx: Ctx) -> bool:
	var names := _slot_ref_names(s)
	if names.is_empty():
		return false
	for n in names:
		if n == null or ctx.lib == null or not ctx.lib.has_component(n):
			return false
	return true


static func _validate_element_position(el: Dictionary, s: Dictionary, component: String, path: String, ctx: Ctx) -> bool:
	if is_composite(s):
		return false
	if typeof(s.get("type")) == TYPE_STRING or typeof(s.get("enum")) == TYPE_ARRAY or s.has("const"):
		push_issue(ctx, component, path, {
			"code": "type-mismatch",
			"expected": s["type"] if typeof(s.get("type")) == TYPE_STRING else "a literal value",
			"actual": "component \"%s\"" % el["typeName"],
		})
		return true
	return false


static func _validate_object(value: Variant, s: Dictionary, component: String, path: String, ctx: Ctx) -> Variant:
	if typeof(value) != TYPE_DICTIONARY:
		push_issue(ctx, component, path, {"code": "type-mismatch", "expected": "object", "actual": js_type(value)})
		return OUIAst.INVALID
	var obj: Dictionary = value
	var out: Variant = null
	var props: Dictionary = s["properties"] if typeof(s.get("properties")) == TYPE_DICTIONARY else {}
	var required: Array = s["required"] if typeof(s.get("required")) == TYPE_ARRAY else []
	var invalid := false
	if not ctx.partial:
		for key in required:
			var present := obj.has(key)
			if not present or obj[key] == null:
				var fb := _schema_default(props.get(key))
				if fb[0]:
					if out == null:
						out = obj.duplicate()
					out[key] = fb[1]
					continue
				push_issue(ctx, component, "%s/%s" % [path, key], {"code": "null-required" if present else "missing-required"})
				invalid = true
	for key in props:
		if not obj.has(key):
			continue
		var sub: Variant = props[key]
		var next: Variant = validate_value(obj[key], sub, component, "%s/%s" % [path, key], ctx)
		if OUIAst.is_invalid(next):
			var d := _schema_default(sub)
			next = resolve_invalid(key in required, d[0], d[1])
			if OUIAst.is_invalid(next):
				invalid = true
				continue
		if OUIAst.same(next, obj[key]):
			continue
		if out == null:
			out = obj.duplicate()
		if OUIAst.is_undefined(next):
			out.erase(key)
		else:
			out[key] = next
	if invalid:
		return OUIAst.INVALID
	return out if out != null else obj


static func _validate_array(value: Variant, s: Dictionary, component: String, path: String, ctx: Ctx) -> Variant:
	if typeof(value) != TYPE_ARRAY:
		push_issue(ctx, component, path, {"code": "type-mismatch", "expected": "array", "actual": js_type(value)})
		return OUIAst.INVALID
	var items: Variant = s.get("items")
	if typeof(items) != TYPE_DICTIONARY:
		return value
	var arr: Array = value
	var out: Variant = null
	for i in arr.size():
		var next: Variant = validate_value(arr[i], items, component, "%s/%d" % [path, i], ctx)
		if out == null and not OUIAst.same(next, arr[i]):
			out = arr.slice(0, i)
		if out != null and not OUIAst.is_invalid(next):
			out.append(next)
	return out if out != null else value


static func _check_mismatch(value: Variant, info: Dictionary) -> Variant:
	var actual := js_typeof(value)
	if info.has("enum"):
		if not actual in SCALAR_TYPEOFS:
			return null
		for ev in info["enum"]:
			if OUIEcma.strict_equals(ev, value):
				return null
		var parts := PackedStringArray()
		for ev in info["enum"]:
			parts.append(_json(ev))
		return {"expected": "one of [%s]" % ", ".join(parts), "actual": _json(value)}
	if info.has("type") and info["type"] != actual:
		return {"expected": info["type"], "actual": js_type(value)}
	return null


static func _validate_leaf(value: Variant, s: Dictionary, component: String, path: String, ctx: Ctx) -> bool:
	var leaf := scalar_info(s)
	if leaf.is_empty():
		return false
	if leaf.has("enum") and ctx.partial:
		return false
	var mm: Variant = _check_mismatch(value, leaf)
	if mm != null:
		push_issue(ctx, component, path, {"code": "type-mismatch", "expected": mm["expected"], "actual": mm["actual"]})
		return true
	return false


## Validate a value against a JSON Schema fragment. Returns the value, a cleaned
## copy, or OUIAst.INVALID. Never mutates its input.
static func validate_value(value: Variant, schema: Variant, component: String, path: String, ctx: Ctx) -> Variant:
	if typeof(schema) != TYPE_DICTIONARY:
		return value
	var s: Dictionary = schema
	if value == null or (typeof(value) == TYPE_OBJECT):
		return value
	if OUIAst.is_ast(value):
		return value
	if OUIAst.is_element(value):
		return OUIAst.INVALID if _validate_element_position(value, s, component, path, ctx) else value
	if is_composite(s):
		if not _only_component_slot(s, ctx):
			return value
		var names := PackedStringArray()
		for n in _slot_ref_names(s):
			names.append("undefined" if n == null else String(n))
		var actual := "array" if typeof(value) == TYPE_ARRAY else ("plain object" if typeof(value) == TYPE_DICTIONARY else js_typeof(value))
		push_issue(ctx, component, path, {"code": "type-mismatch", "expected": " | ".join(names), "actual": actual})
		return OUIAst.INVALID
	var t: Variant = s.get("type")
	if typeof(t) == TYPE_ARRAY:
		# JSON Schema type unions such as ["number", "null"]: null passes when listed;
		# a single remaining type is validated as usual, wider unions are not checked.
		if value == null and (t as Array).has("null"):
			return value
		var rest: Array = []
		for x in t:
			if x != "null":
				rest.append(x)
		t = rest[0] if rest.size() == 1 else null
	elif typeof(t) != TYPE_STRING:
		t = null
	if t == "object":
		return _validate_object(value, s, component, path, ctx)
	if t == "array":
		return _validate_array(value, s, component, path, ctx)
	return OUIAst.INVALID if _validate_leaf(value, s, component, path, ctx) else value
