## Schema-aware lowering of statement ASTs (references resolved, positional
## args mapped to named props, props validated). Literal values become plain
## data, components become element nodes, runtime expressions stay as AST.
class_name OUIMaterialize
extends RefCounted

const Ctx := OUIValidation.Ctx


static func contains_dynamic(v: Variant) -> bool:
	if v == null or (typeof(v) != TYPE_DICTIONARY and typeof(v) != TYPE_ARRAY):
		return false
	if OUIAst.is_ast(v):
		return true
	if typeof(v) == TYPE_ARRAY:
		for x in v:
			if contains_dynamic(x):
				return true
		return false
	if OUIAst.is_element(v):
		if v.has("hasDynamicProps"):
			return v["hasDynamicProps"]
		for x in v["props"].values():
			if contains_dynamic(x):
				return true
		return false
	if typeof(v.get("steps")) == TYPE_ARRAY:
		return true
	for x in v.values():
		if contains_dynamic(x):
			return true
	return false


static func with_statement_id(el: Dictionary, id: String) -> Dictionary:
	if not el.has("statementId") or el["statementId"] == id:
		el["statementId"] = id
		return el
	var copy := el.duplicate()
	copy["statementId"] = id
	return copy


static func resolve_ref(name: String, ctx: Ctx, mode: String) -> Variant:
	if ctx.visited.has(name) or not ctx.syms.has(name):
		ctx.unres.append(name)
		return {"k": "Ph", "n": name} if mode == "expr" else null
	var target: Dictionary = ctx.syms[name]
	if ctx.unreached != null:
		ctx.unreached.erase(name)
	if target.get("k") == "Comp" and OUIBuiltins.is_reserved(target["name"]):
		return {"k": "RuntimeRef", "n": name, "refType": "mutation" if target["name"] == "Mutation" else "query"}
	var key := mode + ":" + name
	if ctx.memo.has(key):
		return ctx.memo[key]
	ctx.visited[name] = true
	var prev: Variant = ctx.current_statement_id
	ctx.current_statement_id = name
	var before := ctx.unres.size()
	var value: Variant
	if mode == "value":
		value = materialize_value(target, ctx)
		if OUIAst.is_element(value):
			value = with_statement_id(value, name)
	else:
		value = materialize_expr(target, ctx)
	if ctx.unres.size() == before:
		ctx.memo[key] = value
	ctx.current_statement_id = prev
	ctx.visited.erase(name)
	return value


static func is_runtime_call(name: String, ctx: Ctx) -> bool:
	return _call_defs(ctx).has(name) or OUIBuiltins.is_reserved(name)


static func _call_defs(ctx: Ctx) -> Dictionary:
	if ctx.lib != null:
		return ctx.lib.call_defs
	return OUIBuiltins.builtin_call_defs()


static func name_args(args: Array, params: Array) -> Dictionary:
	var named := {}
	var n := mini(params.size(), args.size())
	for i in n:
		named[params[i]["name"]] = args[i]
	return named


## Check a library call's literal args. Returns the named args or null when invalid.
static func map_call_args(name: String, args: Array, def: Dictionary, ctx: Ctx) -> Variant:
	var params: Array = def["params"]
	if args.size() > params.size():
		OUIValidation.push_issue(ctx, name, "", {"code": "excess-args", "declared": params.size(), "got": args.size()})
	var mapped := name_args(args, params)
	var invalid := false
	var errors_before := ctx.errors.size()
	for p in params:
		var has_arg := mapped.has(p["name"])
		var lit: Variant = OUIAst.literal_value(mapped[p["name"]]) if has_arg else [null]
		if typeof(lit) == TYPE_NIL:
			continue
		if lit[0] == null:
			if not p["required"] or p["has_default"]:
				continue
			OUIValidation.push_issue(ctx, name, "/" + p["name"], {
				"code": "null-required" if has_arg else "missing-required",
				"signature": OUIValidation.params_signature(name, params),
			})
			invalid = true
			continue
		var next: Variant = OUIValidation.validate_value(lit[0], p["schema"], name, "/" + p["name"], ctx)
		if OUIAst.is_invalid(next):
			next = OUIValidation.resolve_invalid(p["required"], p["has_default"], p["default"])
		if OUIAst.is_invalid(next):
			invalid = true
		elif OUIAst.is_undefined(next):
			mapped.erase(p["name"])
		elif not OUIAst.same(next, lit[0]):
			mapped[p["name"]] = OUIAst.to_literal_ast(next)
	if def["kind"] == "action" and ctx.errors.size() > errors_before:
		invalid = true
	return null if invalid else mapped


static func _materialize_call(node: Dictionary, ctx: Ctx, scoped: Dictionary) -> Dictionary:
	var args: Array = []
	for a in node["args"]:
		args.append(_expr(a, ctx, scoped))
	var def: Variant = _call_defs(ctx).get(node["name"])
	var copy := node.duplicate()
	copy["args"] = args
	if def == null or def["lazy"]:
		return copy
	var mapped: Variant = name_args(args, def["params"]) if def["builtin"] else map_call_args(node["name"], args, def, ctx)
	if mapped != null:
		copy["mappedProps"] = mapped
		return copy
	if def["kind"] == "action":
		return {"k": "Comp", "name": "Action", "args": [{"k": "Arr", "els": []}]}
	return {"k": "Null"}


static func _materialize_lazy(node: Dictionary, ctx: Ctx, scoped: Dictionary) -> Variant:
	var def: Variant = _call_defs(ctx).get(node["name"])
	if def == null or def["kind"] != "function" or not def["lazy"] or node["args"].size() < 3:
		return null
	var var_arg: Dictionary = node["args"][1]
	var var_name: Variant = null
	if var_arg.get("k") == "Ref":
		var_name = var_arg["n"]
	elif var_arg.get("k") == "Str":
		var_name = var_arg["v"]
	if var_name == null or var_name == "":
		return null
	var next := scoped.duplicate()
	next[var_name] = true
	var args: Array = []
	for i in node["args"].size():
		var a: Dictionary = node["args"][i]
		args.append(a if i == 1 else _expr(a, ctx, next))
	var copy := node.duplicate()
	copy["args"] = args
	return copy


static func _expr(node: Dictionary, ctx: Ctx, scoped: Dictionary) -> Dictionary:
	match node.get("k"):
		"Ref":
			return node if scoped.has(node["n"]) else resolve_ref(node["n"], ctx, "expr")
		"Ph":
			return node
		"Comp":
			var name: String = node["name"]
			if node.get("fn", false) and not is_runtime_call(name, ctx):
				OUIValidation.push_issue(ctx, name, "", {"code": "unknown-function"})
				return {"k": "Null"}
			var lazy: Variant = _materialize_lazy(node, ctx, scoped)
			if lazy != null:
				return lazy
			if is_runtime_call(name, ctx):
				return _materialize_call(node, ctx, scoped)
			var rec: Array = []
			for a in node["args"]:
				rec.append(_expr(a, ctx, scoped))
			var copy := node.duplicate()
			copy["args"] = rec
			if ctx.lib != null and ctx.lib.has_component(name):
				var params: Array = ctx.lib.components[name]
				copy["mappedProps"] = name_args(rec, params)
				return copy
			OUIValidation.push_issue(ctx, name, "", {"code": "unknown-component", "available": _available(ctx)})
			return copy
		"Arr":
			var els: Array = []
			for e in node["els"]:
				els.append(_expr(e, ctx, scoped))
			return {"k": "Arr", "els": els}
		"Obj":
			var entries: Array = []
			for e in node["entries"]:
				entries.append([e[0], _expr(e[1], ctx, scoped)])
			return {"k": "Obj", "entries": entries}
		"BinOp":
			return {"k": "BinOp", "op": node["op"], "left": _expr(node["left"], ctx, scoped), "right": _expr(node["right"], ctx, scoped)}
		"UnaryOp":
			return {"k": "UnaryOp", "op": node["op"], "operand": _expr(node["operand"], ctx, scoped)}
		"Ternary":
			return {"k": "Ternary", "cond": _expr(node["cond"], ctx, scoped), "then": _expr(node["then"], ctx, scoped), "else": _expr(node["else"], ctx, scoped)}
		"Member":
			return {"k": "Member", "obj": _expr(node["obj"], ctx, scoped), "field": node["field"]}
		"Index":
			return {"k": "Index", "obj": _expr(node["obj"], ctx, scoped), "index": _expr(node["index"], ctx, scoped)}
		"Assign":
			return {"k": "Assign", "target": node["target"], "value": _expr(node["value"], ctx, scoped)}
	return node


static func _available(ctx: Ctx) -> Array:
	return ctx.lib.components.keys() if ctx.lib != null else []


static func materialize_expr(node: Dictionary, ctx: Ctx) -> Dictionary:
	return _expr(node, ctx, {})


static func materialize_value(node: Dictionary, ctx: Ctx) -> Variant:
	match node.get("k"):
		"Ref":
			return resolve_ref(node["n"], ctx, "value")
		"Str", "Num", "Bool":
			return node["v"]
		"Null", "Ph":
			return null
		"Arr":
			var items: Array = []
			for e in node["els"]:
				if e.get("k") == "Ph":
					continue
				var v: Variant = materialize_value(e, ctx)
				if v == null and (e.get("k") == "Comp" or e.get("k") == "Ref"):
					continue
				items.append(v)
			return items
		"Obj":
			var o := {}
			for e in node["entries"]:
				o[e[0]] = materialize_value(e[1], ctx)
			return o
		"Comp":
			return _materialize_component(node, ctx)
	if OUIAst.is_runtime_expr(node):
		return materialize_expr(node, ctx)
	return node


static func _materialize_component(node: Dictionary, ctx: Ctx) -> Variant:
	var name: String = node["name"]
	var args: Array = node["args"]
	if node.get("fn", false) and not is_runtime_call(name, ctx):
		OUIValidation.push_issue(ctx, name, "", {"code": "unknown-function"})
		return null
	if OUIBuiltins.is_reserved(name):
		OUIValidation.push_issue(ctx, name, "", {"code": "inline-reserved"})
		return null
	if is_runtime_call(name, ctx):
		var lazy: Variant = _materialize_lazy(node, ctx, {})
		if lazy != null:
			return lazy
		return _materialize_call(node, ctx, {})
	if ctx.lib == null or not ctx.lib.has_component(name):
		OUIValidation.push_issue(ctx, name, "", {"code": "unknown-component", "available": _available(ctx)})
		return null
	var params: Array = ctx.lib.components[name]
	var props := {}
	var drop := false
	var n := mini(params.size(), args.size())
	for i in n:
		var p: Dictionary = params[i]
		var value: Variant = materialize_value(args[i], ctx)
		props[p["name"]] = value
		if p["schema"] == null:
			continue
		var next: Variant = OUIValidation.validate_value(value, p["schema"], name, "/" + p["name"], ctx)
		if OUIAst.is_invalid(next):
			next = OUIValidation.resolve_invalid(p["required"], p["has_default"], p["default"])
			if OUIAst.is_invalid(next):
				drop = true
			elif OUIAst.is_undefined(next):
				props.erase(p["name"])
		if not OUIAst.is_invalid(next) and not OUIAst.is_undefined(next):
			props[p["name"]] = next
	if args.size() > params.size():
		OUIValidation.push_issue(ctx, name, "", {"code": "excess-args", "declared": params.size(), "got": args.size()})
	var still_invalid: Array = []
	for p in params:
		if p["required"] and (not props.has(p["name"]) or props[p["name"]] == null):
			if p["has_default"]:
				props[p["name"]] = p["default"]
			else:
				still_invalid.append(p)
	if not still_invalid.is_empty():
		for p in still_invalid:
			OUIValidation.push_issue(ctx, name, "/" + p["name"], {
				"code": "null-required" if props.has(p["name"]) else "missing-required",
				"signature": OUIValidation.params_signature(name, params),
			})
		return null
	if drop:
		return null
	var dynamic := false
	for v in props.values():
		if contains_dynamic(v):
			dynamic = true
			break
	var el := OUIAst.make_element(name, props, ctx.partial, dynamic)
	if node.has("componentId"):
		el["componentId"] = node["componentId"]
	return el
