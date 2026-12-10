## A compiled OpenUI LibrarySpec (prompt.md §2): positional params per
## component, call registry (built-ins + library functions + actions), the
## root component name and bindable ($binding<T>) props.
class_name OUILibrary
extends RefCounted

var spec: Dictionary = {}
var root_name: String = ""
## component name -> Array[ParamDef]; ParamDef = {name, required, schema, has_default, default}
var components: Dictionary = {}
## call name -> CallDef {kind, params, builtin, lazy}
var call_defs: Dictionary = {}
## component name -> {prop: true} for props whose signature prints $binding<...>
var bindable: Dictionary = {}
## custom action name -> param names (positional order)
var action_params: Dictionary = {}
## custom function name -> Callable(args: Dictionary) -> Variant (supplied by the host)
var functions: Dictionary = {}

static var _binding_re: RegEx


static func from_json_text(text: String) -> OUILibrary:
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		push_error("OpenUI: library JSON is not an object")
		return OUILibrary.new()
	return from_spec(data)


static func load_file(path: String) -> OUILibrary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("OpenUI: cannot open library %s" % path)
		return OUILibrary.new()
	return from_json_text(f.get_as_text())


static func from_spec(spec_in: Dictionary) -> OUILibrary:
	var lib := OUILibrary.new()
	lib.spec = spec_in
	lib.root_name = String(spec_in.get("root", ""))
	var schema: Dictionary = spec_in.get("schema", {})
	lib._compile(schema)
	if _binding_re == null:
		_binding_re = RegEx.create_from_string("(\\w+)\\??: \\$binding<")
	var comps: Dictionary = spec_in.get("components", {})
	for name in comps:
		var sig := String(comps[name].get("signature", ""))
		var names := {}
		for m in _binding_re.search_all(sig):
			names[m.get_string(1)] = true
		lib.bindable[name] = names
	return lib


func has_component(name: String) -> bool:
	return components.has(name)


func is_bindable(component: String, prop: String) -> bool:
	return bindable.has(component) and bindable[component].has(prop)


func _compile(schema: Dictionary) -> void:
	var comp_names := {}
	var has_props := schema.has("properties")
	if has_props:
		for k in schema["properties"]:
			comp_names[k] = true
	var defs: Dictionary = schema.get("$defs", {})
	var actions: Dictionary = schema.get("actions", {})
	var action_names := {}
	for n in OUIBuiltins.ACTION_DEF_NAMES:
		action_names[n] = true
	for n in actions:
		action_names[n] = true
	# Data $defs (action shapes, named prop types) are inlined; component refs stay.
	var data_defs := {}
	for name in defs:
		if String(name).begins_with("__schema"):
			continue
		var is_data: bool = (not comp_names.has(name)) if has_props else action_names.has(name)
		if is_data:
			data_defs["#/$defs/" + name] = defs[name]
	for name in defs:
		if has_props:
			if not comp_names.has(name):
				continue
		elif data_defs.has("#/$defs/" + name):
			continue
		components[name] = _compile_params(defs[name], data_defs)
	call_defs = OUIBuiltins.builtin_call_defs()
	var fns: Dictionary = schema.get("functions", {})
	for name in fns:
		call_defs[name] = {"kind": "function", "params": _compile_params(fns[name].get("params", {}), data_defs), "builtin": false, "lazy": false, "schema": fns[name]}
	for name in actions:
		call_defs[name] = {"kind": "action", "params": _compile_params(actions[name].get("params", {}), data_defs), "builtin": false, "lazy": false, "schema": actions[name]}
		action_params[name] = (actions[name].get("params", {}).get("properties", {}) as Dictionary).keys()


static func _compile_params(def: Dictionary, data_defs: Dictionary) -> Array:
	var props: Dictionary = def.get("properties", {})
	var required: Array = def.get("required", [])
	var out: Array = []
	for key in props:
		var schema: Variant = _inline_refs(props[key], data_defs, {}) if not data_defs.is_empty() else props[key]
		var p := {"name": key, "required": key in required, "schema": schema, "has_default": false, "default": null}
		if typeof(schema) == TYPE_DICTIONARY and schema.has("default"):
			p["has_default"] = true
			p["default"] = schema["default"]
		out.append(p)
	return out


static func _inline_refs(node: Variant, data_defs: Dictionary, inlining: Dictionary) -> Variant:
	if typeof(node) == TYPE_ARRAY:
		var arr: Array = []
		for item in node:
			arr.append(_inline_refs(item, data_defs, inlining))
		return arr
	if typeof(node) != TYPE_DICTIONARY:
		return node
	var d: Dictionary = node
	if d.has("$ref") and typeof(d["$ref"]) == TYPE_STRING:
		var ref: String = d["$ref"]
		if not data_defs.has(ref) or inlining.has(ref):
			return node
		var next := inlining.duplicate()
		next[ref] = true
		var body: Variant = _inline_refs(data_defs[ref], data_defs, next)
		var merged: Dictionary = (body as Dictionary).duplicate() if typeof(body) == TYPE_DICTIONARY else {}
		for k in d:
			if k != "$ref":
				merged[k] = d[k]
		return merged
	var copy := {}
	for k in d:
		copy[k] = _inline_refs(d[k], data_defs, inlining)
	return copy
