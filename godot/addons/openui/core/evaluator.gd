## AST evaluator (language.md §3, §6.3). Host-agnostic.
class_name OUIEval
extends RefCounted


## Evaluation context.
class Ctx:
	extends RefCounted
	## func(name: String) -> Variant
	var get_state: Callable
	## func(name: String) -> Variant  (statement and query/mutation references)
	var resolve_ref_fn: Callable
	## loop variables from @Each
	var scope: Dictionary = {}
	## custom functions: name -> {params: schema, returns?: schema, fn: Callable}
	var functions: Dictionary = {}
	## custom actions: name -> {params: schema}
	var actions: Dictionary = {}
	## func(message: String) -> void, optional
	var report_error: Callable
	## library, for bindable prop lookup (the "schema context")
	var lib: OUILibrary = null

	func state(name: String) -> Variant:
		return get_state.call(name) if get_state.is_valid() else null

	func resolve_ref(name: String) -> Variant:
		if scope.has(name):
			return scope[name]
		return resolve_ref_fn.call(name) if resolve_ref_fn.is_valid() else null

	func child(var_name: String, item: Variant) -> Ctx:
		var c := Ctx.new()
		c.get_state = get_state
		c.resolve_ref_fn = resolve_ref_fn
		c.scope = scope.duplicate()
		c.scope[var_name] = item
		c.functions = functions
		c.actions = actions
		c.report_error = report_error
		c.lib = lib
		return c

	func with_reporter(r: Callable) -> Ctx:
		var c := Ctx.new()
		c.get_state = get_state
		c.resolve_ref_fn = resolve_ref_fn
		c.scope = scope
		c.functions = functions
		c.actions = actions
		c.report_error = r
		c.lib = lib
		return c

	func report(msg: String) -> void:
		if report_error.is_valid():
			report_error.call(msg)


## obj.field for any value (null when absent).
static func member_of(obj: Variant, field: String) -> Variant:
	match typeof(obj):
		TYPE_DICTIONARY:
			return obj.get(field)
		TYPE_ARRAY:
			if field == "length":
				return float(obj.size())
			if field.is_valid_int():
				var i := field.to_int()
				return obj[i] if i >= 0 and i < obj.size() and String.num_int64(i) == field else null
			return null
		TYPE_STRING, TYPE_STRING_NAME:
			var s := String(obj)
			if field == "length":
				return float(s.length())
			if field.is_valid_int():
				var i := field.to_int()
				return s[i] if i >= 0 and i < s.length() and String.num_int64(i) == field else null
	return null


static func evaluate(node: Dictionary, ctx: Ctx, schema := false) -> Variant:
	match node.get("k"):
		"Str", "Num", "Bool":
			return node["v"]
		"Null", "Ph":
			return null
		"StateRef":
			return ctx.state(node["n"])
		"Ref", "RuntimeRef":
			return ctx.resolve_ref(node["n"])
		"Arr":
			var out: Array = []
			for e in node["els"]:
				out.append(evaluate(e, ctx))
			return out
		"Obj":
			var o := {}
			for e in node["entries"]:
				o[e[0]] = evaluate(e[1], ctx)
			return o
		"Comp":
			return _eval_comp(node, ctx, schema)
		"BinOp":
			return _eval_binop(node, ctx)
		"UnaryOp":
			if node["op"] == "!":
				return not OUIEcma.truthy(evaluate(node["operand"], ctx))
			if node["op"] == "-":
				return -OUIEcma.to_number(evaluate(node["operand"], ctx))
			return null
		"Ternary":
			if OUIEcma.truthy(evaluate(node["cond"], ctx)):
				return evaluate(node["then"], ctx)
			return evaluate(node["else"], ctx)
		"Member":
			var obj: Variant = evaluate(node["obj"], ctx)
			if obj == null:
				return null
			var field: String = node["field"]
			if typeof(obj) == TYPE_ARRAY:
				if field == "length":
					return float(obj.size())
				var plucked: Array = []
				for item in obj:
					plucked.append(member_of(item, field))
				return plucked
			return member_of(obj, field)
		"Index":
			var obj: Variant = evaluate(node["obj"], ctx)
			var idx: Variant = evaluate(node["index"], ctx)
			if obj == null or idx == null:
				return null
			if typeof(obj) == TYPE_ARRAY:
				var f := OUIEcma.to_number(idx)
				if f != floorf(f) or f < 0 or f >= obj.size():
					return null
				return obj[int(f)]
			return member_of(obj, OUIEcma.to_js_string(idx))
		"Assign":
			return {"__reactive": "assign", "target": node["target"], "expr": node["value"]}
	return null


static func _eval_binop(node: Dictionary, ctx: Ctx) -> Variant:
	var op: String = node["op"]
	if op == "&&":
		var l: Variant = evaluate(node["left"], ctx)
		return evaluate(node["right"], ctx) if OUIEcma.truthy(l) else l
	if op == "||":
		var l: Variant = evaluate(node["left"], ctx)
		return l if OUIEcma.truthy(l) else evaluate(node["right"], ctx)
	var left: Variant = evaluate(node["left"], ctx)
	var right: Variant = evaluate(node["right"], ctx)
	match op:
		"+":
			if OUIEcma.is_string(left) or OUIEcma.is_string(right):
				var ls := "" if left == null else OUIEcma.to_js_string(left)
				var rs := "" if right == null else OUIEcma.to_js_string(right)
				return ls + rs
			return OUIEcma.to_number(left) + OUIEcma.to_number(right)
		"-":
			return OUIEcma.to_number(left) - OUIEcma.to_number(right)
		"*":
			return OUIEcma.to_number(left) * OUIEcma.to_number(right)
		"/":
			var d := OUIEcma.to_number(right)
			return 0.0 if d == 0.0 else OUIEcma.to_number(left) / d
		"%":
			var d := OUIEcma.to_number(right)
			return 0.0 if d == 0.0 else fmod(OUIEcma.to_number(left), d)
		"==":
			return OUIEcma.loose_equals(left, right)
		"!=":
			return not OUIEcma.loose_equals(left, right)
		">":
			return OUIEcma.to_number(left) > OUIEcma.to_number(right)
		"<":
			return OUIEcma.to_number(left) < OUIEcma.to_number(right)
		">=":
			return OUIEcma.to_number(left) >= OUIEcma.to_number(right)
		"<=":
			return OUIEcma.to_number(left) <= OUIEcma.to_number(right)
	return null


static func _eval_comp(node: Dictionary, ctx: Ctx, schema: bool) -> Variant:
	var name: String = node["name"]
	if OUIBuiltins.is_builtin_function(name):
		if name == "Each":
			return _eval_each(node["args"], ctx, schema)
		return OUIBuiltins.call_function(name, _eval_args(node, ctx, _builtin_params(name)))
	if OUIBuiltins.is_step(name):
		return _eval_action_call(node, ctx)
	if ctx.functions.has(name):
		return _call_library_function(name, ctx.functions[name], node, ctx)
	if ctx.actions.has(name):
		var def: Dictionary = ctx.actions[name]
		var params: Dictionary = def.get("params", {})
		var args := _call_args(node, ctx, params)
		if _misses_required(args, params):
			return {"steps": []}
		var checked: Variant = _check_value(args, params, name, "", ctx, true)
		if OUIAst.is_invalid(checked):
			return {"steps": []}
		var step := {"type": "custom_action", "name": name, "params": checked, "__own": OUIAst.OWN_STEP}
		return {"steps": [step]}
	if node.has("mappedProps"):
		var props := {}
		var mp: Dictionary = node["mappedProps"]
		for key in mp:
			var val: Dictionary = mp[key]
			var bindable := ctx.lib != null and ctx.lib.is_bindable(name, key)
			if val.get("k") == "StateRef" and schema and bindable:
				props[key] = {"__reactive": "assign", "target": val["n"], "expr": {"k": "StateRef", "n": "$value"}}
			elif val.get("k") == "StateRef":
				props[key] = ctx.state(val["n"]) if schema else val
			else:
				props[key] = evaluate(val, ctx, schema)
		var el := OUIAst.make_element(name, props, false, true)
		if node.has("componentId"):
			el["componentId"] = node["componentId"]
		if schema:
			for key in props.keys():
				var v: Variant = props[key]
				if OUIAst.is_element(v):
					props[key] = evaluate_element(v, ctx)
				elif typeof(v) == TYPE_ARRAY:
					var arr: Array = []
					for item in v:
						arr.append(evaluate_element(item, ctx) if OUIAst.is_element(item) else item)
					props[key] = arr
		return el
	return null


static func _builtin_params(name: String) -> Array:
	var out: Array = []
	for p in OUIBuiltins.CALLS[name][1]:
		out.append({"name": p})
	return out


static func _eval_args(node: Dictionary, ctx: Ctx, params: Array) -> Dictionary:
	var named: Dictionary = node["mappedProps"] if node.has("mappedProps") else OUIMaterialize.name_args(node["args"], params)
	var args := {}
	for key in named:
		args[key] = evaluate(named[key], ctx)
	return args


static func _call_args(node: Dictionary, ctx: Ctx, params: Dictionary) -> Dictionary:
	var names: Array = (params.get("properties", {}) as Dictionary).keys()
	var plist: Array = []
	for n in names:
		plist.append({"name": n})
	var args := _eval_args(node, ctx, plist)
	var required: Array = params.get("required", [])
	for key in args.keys():
		if args[key] == null and not key in required:
			args.erase(key)
	return args


static func _check_value(value: Variant, schema: Variant, name: String, path: String, ctx: Ctx, strict := false) -> Variant:
	var vctx := OUIValidation.Ctx.new()
	var checked: Variant = OUIValidation.validate_value(value, schema, name, path, vctx)
	for e in vctx.errors:
		ctx.report("@%s: %s" % [name, e["message"]])
	if strict and vctx.errors.size() > 0:
		return OUIAst.INVALID
	return checked


static func _misses_required(args: Dictionary, params: Dictionary) -> bool:
	var props: Dictionary = params.get("properties", {})
	for key in params.get("required", []):
		if args.get(key) == null:
			var p: Variant = props.get(key)
			if not (typeof(p) == TYPE_DICTIONARY and p.has("default")):
				return true
	return false


static func _call_library_function(name: String, def: Dictionary, node: Dictionary, ctx: Ctx) -> Variant:
	var params: Dictionary = def.get("params", {})
	var raw := _call_args(node, ctx, params)
	if _misses_required(raw, params):
		return null
	var args: Variant = _check_value(raw, params, name, "", ctx)
	if OUIAst.is_invalid(args):
		return null
	var fn: Callable = def.get("fn", Callable())
	if not fn.is_valid():
		ctx.report("@%s has no implementation" % name)
		return null
	var result: Variant = fn.call(args)
	if not def.has("returns"):
		return result
	var checked: Variant = _check_value(result, def["returns"], name, "/returns", ctx)
	return null if OUIAst.is_invalid(checked) else checked


## Keep only custom steps that real calls made.
static func own_steps(plan: Dictionary) -> Dictionary:
	var all_own := true
	for s in plan["steps"]:
		if typeof(s) == TYPE_DICTIONARY and s.get("type") == "custom_action" and not is_same(s.get("__own"), OUIAst.OWN_STEP):
			all_own = false
			break
	if all_own:
		return plan
	var steps: Array = []
	for s in plan["steps"]:
		if typeof(s) == TYPE_DICTIONARY and s.get("type") == "custom_action" and not is_same(s.get("__own"), OUIAst.OWN_STEP):
			continue
		steps.append(s)
	var copy := plan.duplicate()
	copy["steps"] = steps
	return copy


static func _flatten_plans(values: Array) -> Dictionary:
	var steps: Array = []
	for v in values:
		if OUIAst.is_action_plan(v):
			steps.append_array(v["steps"])
		elif typeof(v) == TYPE_DICTIONARY and v.has("type"):
			steps.append(v)
	return own_steps({"steps": steps})


static func _eval_action_call(node: Dictionary, ctx: Ctx) -> Dictionary:
	var name: String = node["name"]
	var args: Array = node["args"]
	if name == "Action":
		var list: Variant = evaluate(args[0], ctx) if args.size() > 0 else []
		return _flatten_plans(list if typeof(list) == TYPE_ARRAY else [])
	var step: Variant = null
	match name:
		"ToAssistant":
			var a := _eval_args(node, ctx, _builtin_params(name))
			step = {"type": "continue_conversation", "message": "" if a.get("message") == null else OUIEcma.to_js_string(a["message"])}
			if a.get("context") != null:
				step["context"] = a["context"]
		"OpenUrl":
			var a := _eval_args(node, ctx, _builtin_params(name))
			step = {"type": "open_url", "url": "" if a.get("url") == null else OUIEcma.to_js_string(a["url"])}
		"Run":
			if args.size() > 0 and args[0].get("k") == "RuntimeRef":
				step = {"type": "run", "statementId": args[0]["n"], "refType": args[0]["refType"]}
		"Set":
			if args.size() >= 2 and args[0].get("k") == "StateRef":
				step = {"type": "set", "target": args[0]["n"], "valueAST": args[1]}
		"Reset":
			var targets: Array = []
			for a in args:
				if a.get("k") == "StateRef":
					targets.append(a["n"])
			if not targets.is_empty():
				step = {"type": "reset", "targets": targets}
	return {"steps": [step] if step != null else []}


static func substitute_ref(node: Dictionary, var_name: String, value: Variant) -> Dictionary:
	match node.get("k"):
		"Ref":
			return OUIAst.to_literal_ast(value) if node["n"] == var_name else node
		"Member":
			var sub := substitute_ref(node["obj"], var_name, value)
			if sub.get("k") == "Obj":
				for e in sub["entries"]:
					if e[0] == node["field"]:
						return e[1]
			return {"k": "Member", "obj": sub, "field": node["field"]}
		"Index":
			return {"k": "Index", "obj": substitute_ref(node["obj"], var_name, value), "index": substitute_ref(node["index"], var_name, value)}
		"BinOp":
			return {"k": "BinOp", "op": node["op"], "left": substitute_ref(node["left"], var_name, value), "right": substitute_ref(node["right"], var_name, value)}
		"UnaryOp":
			return {"k": "UnaryOp", "op": node["op"], "operand": substitute_ref(node["operand"], var_name, value)}
		"Ternary":
			return {"k": "Ternary", "cond": substitute_ref(node["cond"], var_name, value), "then": substitute_ref(node["then"], var_name, value), "else": substitute_ref(node["else"], var_name, value)}
		"Arr":
			var els: Array = []
			for e in node["els"]:
				els.append(substitute_ref(e, var_name, value))
			return {"k": "Arr", "els": els}
		"Obj":
			var entries: Array = []
			for e in node["entries"]:
				entries.append([e[0], substitute_ref(e[1], var_name, value)])
			return {"k": "Obj", "entries": entries}
		"Comp":
			var copy := node.duplicate()
			var args: Array = []
			for a in node["args"]:
				args.append(substitute_ref(a, var_name, value))
			copy["args"] = args
			if node.has("mappedProps"):
				var mp := {}
				for k in node["mappedProps"]:
					mp[k] = substitute_ref(node["mappedProps"][k], var_name, value)
				copy["mappedProps"] = mp
			return copy
		"Assign":
			return {"k": "Assign", "target": node["target"], "value": substitute_ref(node["value"], var_name, value)}
	return node


static func _eval_each(args: Array, ctx: Ctx, schema: bool) -> Variant:
	if args.size() < 3:
		return []
	var arr: Variant = evaluate(args[0], ctx)
	if typeof(arr) != TYPE_ARRAY:
		return []
	var var_name: Variant = null
	if args[1].get("k") == "Ref":
		var_name = args[1]["n"]
	elif args[1].get("k") == "Str":
		var_name = args[1]["v"]
	if var_name == null or var_name == "":
		return []
	var out: Array = []
	for item in arr:
		var sub := substitute_ref(args[2], var_name, item)
		var child := ctx.child(var_name, item)
		var result: Variant = evaluate(sub, child, schema)
		if schema and OUIAst.is_element(result):
			result = evaluate_element(result, child)
		out.append(result)
	return out


# ── Tree evaluation (evaluate-tree / evaluate-prop) ─────────────────────────

## Evaluate an element's props with bindings resolved. `errors` collects runtime errors.
static func evaluate_element(el: Dictionary, ctx: Ctx, errors: Variant = null) -> Dictionary:
	if el.get("hasDynamicProps", true) == false:
		return el
	var type_name: String = el["typeName"]
	var evaluated := {}
	var state := {"key": ""}
	var pctx := ctx
	if errors != null:
		var errs: Array = errors
		pctx = ctx.with_reporter(func(msg: String) -> void:
			errs.append({
				"source": "runtime", "code": "runtime-error", "component": type_name,
				"statementId": el.get("statementId"),
				"message": "Evaluating prop \"%s\" on %s failed: %s" % [state["key"], type_name, msg],
				"hint": "Check the expression used for prop \"%s\"" % state["key"],
			}))
	for key in el["props"]:
		state["key"] = key
		var bindable := ctx.lib != null and ctx.lib.is_bindable(type_name, key)
		evaluated[key] = eval_prop(el["props"][key], pctx, bindable, errors)
	var copy := el.duplicate()
	copy["props"] = evaluated
	return copy


static func eval_prop(value: Variant, ctx: Ctx, bindable: bool, errors: Variant = null) -> Variant:
	var r: Variant = _eval_prop(value, ctx, bindable, errors)
	return own_steps(r) if OUIAst.is_action_plan(r) else r


static func _eval_prop(value: Variant, ctx: Ctx, bindable: bool, errors: Variant) -> Variant:
	if value == null:
		return value
	var vt := typeof(value)
	if vt != TYPE_DICTIONARY and vt != TYPE_ARRAY:
		return value
	if OUIAst.is_reactive_assign(value):
		return value if bindable else ctx.state(value["target"])
	if OUIAst.is_ast(value):
		if value.get("k") == "StateRef" and bindable:
			return {"__reactive": "assign", "target": value["n"], "expr": {"k": "StateRef", "n": "$value"}}
		var result: Variant = evaluate(value, ctx, true)
		if OUIAst.is_element(result):
			return evaluate_element(result, ctx, errors)
		if typeof(result) == TYPE_ARRAY:
			var arr: Array = []
			for item in result:
				arr.append(evaluate_element(item, ctx, errors) if OUIAst.is_element(item) else item)
			return arr
		if OUIAst.is_reactive_assign(result) and not bindable:
			return ctx.state(result["target"])
		return result
	if vt == TYPE_ARRAY:
		var arr: Array = []
		for v in value:
			arr.append(eval_prop(v, ctx, bindable, errors))
		return arr
	if OUIAst.is_element(value):
		return evaluate_element(value, ctx, errors)
	if OUIAst.is_action_plan(value):
		return value
	var needs := false
	for v in value.values():
		if typeof(v) == TYPE_DICTIONARY or typeof(v) == TYPE_ARRAY:
			needs = true
			break
	if needs:
		var o := {}
		for k in value:
			o[k] = eval_prop(value[k], ctx, bindable, errors)
		return o
	return value
