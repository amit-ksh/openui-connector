## OpenUI Lang parser: batch (`parse`) and streaming (`OUIParser.Stream`).
##
## A ParseResult is a Dictionary:
##   root: element node or null
##   rootExpression: AST (only when the entry is a runtime expression like a ternary)
##   meta: {incomplete, unresolved, orphaned, statementCount, errors}
##   stateDeclarations: {"$name": default}
##   queryStatements: [{statementId, toolAST, argsAST, defaultsAST, refreshAST, deps, waitFor}]
##   mutationStatements: [{statementId, toolAST, argsAST}]
##   statements: {name: AST} (as parsed, for tooling)
class_name OUIParser
extends RefCounted

const T := OUILexer.T
const Ctx := OUIValidation.Ctx

var lib: OUILibrary


func _init(library: OUILibrary = null) -> void:
	lib = library


static func empty_result(incomplete := true) -> Dictionary:
	return {
		"root": null,
		"meta": {"incomplete": incomplete, "unresolved": [], "orphaned": [], "statementCount": 0, "errors": []},
		"stateDeclarations": {},
		"queryStatements": [],
		"mutationStatements": [],
		"statements": {},
	}


static func collect_state_refs(node: Variant) -> Array:
	if not OUIAst.is_ast(node):
		return []
	var refs := {}
	OUIAst.walk(node, func(cur: Dictionary) -> void:
		if cur.get("k") == "StateRef":
			refs[cur["n"]] = true)
	return refs.keys()


static func _collect_query_reads(nodes: Array) -> Array:
	var reads := {}
	for node in nodes:
		if not OUIAst.is_ast(node):
			continue
		OUIAst.walk(node, func(cur: Dictionary) -> void:
			if cur.get("k") == "RuntimeRef" and cur.get("refType") == "query":
				reads[cur["n"]] = true)
	return reads.keys()


static func _find_query_cycles(queries: Array) -> Array:
	var order := {}
	var reads := {}
	for i in queries.size():
		order[queries[i]["statementId"]] = i
		reads[queries[i]["statementId"]] = queries[i].get("waitFor", [])
	var done := {}
	var path: Array = []
	var cycles: Array = []
	var visit := func(id: String, self_ref: Callable) -> void:
		path.append(id)
		for dep in reads[id]:
			var at := path.find(dep)
			if at >= 0:
				var cyc: Array = path.slice(at)
				cyc.sort_custom(func(a, b): return order[a] < order[b])
				cycles.append(cyc)
			elif reads.has(dep) and not done.has(dep):
				self_ref.call(dep, self_ref)
		path.pop_back()
		done[id] = true
	for q in queries:
		if not done.has(q["statementId"]):
			visit.call(q["statementId"], visit)
	return cycles


static func _only_builtin_functions(node: Dictionary) -> bool:
	var ok := [true]
	OUIAst.walk(node, func(cur: Dictionary) -> void:
		if cur.get("k") == "Comp" and not OUIBuiltins.is_builtin_function(cur["name"]):
			ok[0] = false)
	return ok[0]


static func _state_default(value: Variant, declared: Dictionary) -> Variant:
	if OUIAst.is_ast(value):
		if not _only_builtin_functions(value):
			return null
		var ectx := OUIEval.Ctx.new()
		ectx.get_state = func(name: String) -> Variant: return declared.get(name)
		ectx.resolve_ref_fn = func(_name: String) -> Variant: return null
		return OUIEval.evaluate(value, ectx)
	if typeof(value) == TYPE_ARRAY:
		var out: Array = []
		for item in value:
			out.append(_state_default(item, declared))
		return out
	if typeof(value) == TYPE_DICTIONARY and not OUIAst.is_element(value):
		var o := {}
		for k in value:
			o[k] = _state_default(value[k], declared)
		return o
	return value


## Classify a raw statement: {kind, id, expr}.
static func classify(raw: Dictionary, expr: Dictionary) -> Dictionary:
	if expr.get("k") == "Comp" and expr["name"] == "Query":
		return {"kind": "query", "id": raw["id"], "expr": expr}
	if expr.get("k") == "Comp" and expr["name"] == "Mutation":
		return {"kind": "mutation", "id": raw["id"], "expr": expr}
	if raw["id_t"] == T.STATEVAR:
		return {"kind": "state", "id": raw["id"], "expr": expr}
	return {"kind": "value", "id": raw["id"], "expr": expr}


func _is_component_call(node: Variant) -> bool:
	return typeof(node) == TYPE_DICTIONARY and node.get("k") == "Comp" and not node.get("fn", false) \
		and not OUIBuiltins.is_builtin(node["name"]) and not OUIBuiltins.is_reserved(node["name"])


func _pick_entry(stmt_map: Dictionary) -> Variant:
	if stmt_map.has("root"):
		return {"id": "root", "fallback": false}
	for id in stmt_map:
		var s: Dictionary = stmt_map[id]
		if s["kind"] == "value" and _is_component_call(s["expr"]) and lib != null and s["expr"]["name"] == lib.root_name:
			return {"id": id, "fallback": true}
	return null


func _resolves_to_component_call(node: Variant, syms: Dictionary) -> bool:
	var seen := {}
	while typeof(node) == TYPE_DICTIONARY and node.get("k") == "Ref" and not seen.has(node["n"]):
		seen[node["n"]] = true
		node = syms.get(node["n"])
	return _is_component_call(node)


func _contains_component(node: Dictionary) -> bool:
	var found := [false]
	OUIAst.walk(node, func(cur: Dictionary) -> void:
		if _is_component_call(cur):
			found[0] = true)
	return found[0]


func _extract_statements(stmts: Array, ctx: Ctx, partial_ref: Variant) -> Dictionary:
	var state_decls := {}
	var queries: Array = []
	var mutations: Array = []
	for stmt in stmts:
		match stmt["kind"]:
			"state":
				state_decls[stmt["id"]] = _state_default(OUIMaterialize.materialize_value(stmt["expr"], ctx), state_decls)
			"query", "mutation":
				var prev: Variant = ctx.current_statement_id
				ctx.current_statement_id = stmt["id"]
				var args: Array = []
				for a in stmt["expr"]["args"]:
					args.append(OUIMaterialize.materialize_expr(a, ctx))
				ctx.current_statement_id = prev
				if stmt["kind"] == "query":
					var q := {
						"statementId": stmt["id"],
						"toolAST": args[0] if args.size() > 0 else null,
						"argsAST": args[1] if args.size() > 1 else null,
						"defaultsAST": args[2] if args.size() > 2 else null,
						"refreshAST": args[3] if args.size() > 3 else null,
						"complete": true,
					}
					var deps := collect_state_refs(args[1] if args.size() > 1 else null)
					if not deps.is_empty():
						q["deps"] = deps
					var wait := _collect_query_reads([args[0] if args.size() > 0 else null, args[1] if args.size() > 1 else null])
					if not wait.is_empty():
						q["waitFor"] = wait
					queries.append(q)
				else:
					mutations.append({
						"statementId": stmt["id"],
						"toolAST": args[0] if args.size() > 0 else null,
						"argsAST": args[1] if args.size() > 1 else null,
					})
	for cycle in _find_query_cycles(queries):
		var prev: Variant = ctx.current_statement_id
		ctx.current_statement_id = cycle[0]
		OUIValidation.push_issue(ctx, "Query", "", {"code": "query-cycle", "cycle": cycle})
		ctx.current_statement_id = prev
	for stmt in stmts:
		var nodes: Array = []
		match stmt["kind"]:
			"state", "value":
				nodes = [stmt["expr"]]
			"query", "mutation":
				nodes = stmt["expr"]["args"]
		for node in nodes:
			for dep in collect_state_refs(node):
				if partial_ref != null and dep == partial_ref["name"] and _has_same(partial_ref["stmts"], stmt):
					continue
				if not state_decls.has(dep):
					state_decls[dep] = null
	return {"state": state_decls, "queries": queries, "mutations": mutations}


static func _has_same(arr: Array, item: Variant) -> bool:
	for x in arr:
		if is_same(x, item):
			return true
	return false


func _stamp_component_ids(id: String, expr: Dictionary) -> void:
	if expr.has("__stamped"):
		return
	expr["__stamped"] = true
	var n := [0]
	OUIAst.walk(expr, func(node: Dictionary) -> void:
		if _is_component_call(node):
			if is_same(node, expr):
				node["componentId"] = id
			else:
				node["componentId"] = "%s.%d" % [id, n[0]]
				n[0] += 1)


func build_result(stmt_map: Dictionary, incomplete: bool, count: int, partial_ref: Variant = null) -> Dictionary:
	var entry: Variant = _pick_entry(stmt_map)
	var syms := {}
	for id in stmt_map:
		var expr: Dictionary = stmt_map[id]["expr"]
		syms[id] = expr
		_stamp_component_ids(id, expr)
	var unreached := {}
	for id in stmt_map:
		if entry != null and id == entry["id"]:
			continue
		var kind: String = stmt_map[id]["kind"]
		if kind == "state" or kind == "query" or kind == "mutation":
			continue
		unreached[id] = true
	var ctx := Ctx.new()
	ctx.syms = syms
	ctx.lib = lib
	ctx.partial = incomplete
	ctx.current_statement_id = entry["id"] if entry != null else null
	ctx.unreached = unreached
	var root: Variant = null
	var root_expression: Variant = null
	if entry != null:
		var m: Variant = OUIMaterialize.materialize_value(syms[entry["id"]], ctx)
		if OUIAst.is_element(m):
			root = OUIMaterialize.with_statement_id(m, entry["id"])
		elif OUIAst.is_ast(m) and _contains_component(m):
			root_expression = m
	var ex := _extract_statements(stmt_map.values(), ctx, partial_ref)
	ctx.current_statement_id = entry["id"] if entry != null else null
	var component := lib.root_name if lib != null else ""
	if entry == null:
		OUIValidation.push_issue(ctx, component, "", {"code": "no-root", "reason": "missing"})
	elif root == null and root_expression == null and not _resolves_to_component_call(syms[entry["id"]], syms):
		OUIValidation.push_issue(ctx, component, "", {"code": "no-root", "reason": "not-component"})
	elif entry["fallback"]:
		OUIValidation.push_issue(ctx, component, "", {"code": "no-root", "reason": "fallback" if root != null else "missing"})
	var result := {
		"root": root,
		"meta": {
			"incomplete": incomplete,
			"unresolved": ctx.unres,
			"orphaned": unreached.keys() if entry != null else [],
			"statementCount": count,
			"errors": ctx.errors,
		},
		"stateDeclarations": ex["state"],
		"queryStatements": ex["queries"],
		"mutationStatements": ex["mutations"],
		"statements": syms,
	}
	if root_expression != null:
		result["rootExpression"] = root_expression
	return result


## Parse a complete program.
func parse(input: String) -> Dictionary:
	var trimmed := OUISource.preprocess(input)
	if trimmed == "":
		return empty_result()
	var closed := OUISource.auto_close(trimmed)
	var raws := OUISource.split(OUILexer.tokenize(closed["text"]))
	if raws.is_empty():
		return empty_result(closed["incomplete"])
	var stmt_map := {}
	for r in raws:
		var expr := OUIExprParser.parse(r["tokens"])
		stmt_map[r["id"]] = classify(r, expr)
	return build_result(stmt_map, closed["incomplete"], stmt_map.size())


func stream() -> Stream:
	return Stream.new(self)


## Streaming parser (language.md §4). push() returns a valid result after every chunk.
class Stream:
	extends RefCounted
	var _p: OUIParser
	var _buf := ""
	var _cleaned := ""
	var _completed_end := 0
	var _completed := {}  # id -> statement (ordered)
	var _completed_count := 0
	static var _tail_re: RegEx

	func _init(p: OUIParser) -> void:
		_p = p
		if _tail_re == null:
			_tail_re = RegEx.create_from_string("\\$\\w+$")

	func push(chunk: String, complete := false) -> Dictionary:
		_buf += chunk
		return result(complete)

	func set_text(full: String, complete := false) -> Dictionary:
		if full.length() < _buf.length() or not full.begins_with(_buf):
			reset()
		var delta := full.substr(_buf.length())
		if delta != "":
			_buf += delta
		return result(complete)

	func reset() -> void:
		_buf = ""
		_cleaned = ""
		_completed_end = 0
		_completed.clear()
		_completed_count = 0

	func text() -> String:
		return _buf

	func _add_stmt(text_in: String) -> void:
		var t := OUISource.js_trim(text_in)
		if t == "":
			return
		for r in OUISource.split(OUILexer.tokenize(t)):
			var expr := OUIExprParser.parse(r["tokens"])
			_completed[r["id"]] = OUIParser.classify(r, expr)
			_completed_count += 1

	func _refresh_cleaned() -> void:
		var next := OUISource.preprocess(_buf)
		if not next.begins_with(_cleaned.substr(0, _completed_end)):
			_completed_end = 0
			_completed.clear()
			_completed_count = 0
		_cleaned = next

	func _scan_new_completed() -> int:
		var depth := 0
		var ternary := 0
		var in_str := ""
		var esc := false
		var stmt_start := _completed_end
		var n := _cleaned.length()
		var i := _completed_end
		while i < n:
			var c := _cleaned[i]
			if esc:
				esc = false
				i += 1
				continue
			if c == "\\" and in_str != "":
				esc = true
				i += 1
				continue
			if in_str != "":
				if c == in_str:
					in_str = ""
				i += 1
				continue
			if c == "\"" or c == "'":
				in_str = c
				i += 1
				continue
			if c == "(" or c == "[" or c == "{":
				depth += 1
			elif c == ")" or c == "]" or c == "}":
				depth = maxi(0, depth - 1)
			elif c == "?" and depth == 0:
				ternary += 1
			elif c == ":" and depth == 0 and ternary > 0:
				ternary -= 1
			elif c == "\n" and depth <= 0 and ternary <= 0:
				var peek := i + 1
				while peek < n and (_cleaned[peek] == " " or _cleaned[peek] == "\t" or _cleaned[peek] == "\r" or _cleaned[peek] == "\n"):
					peek += 1
				if peek < n and (_cleaned[peek] == "?" or (_cleaned[peek] == ":" and ternary > 0)):
					i += 1
					continue
				var t := OUISource.js_trim(_cleaned.substr(stmt_start, i - stmt_start))
				if t != "":
					_add_stmt(t)
				stmt_start = i + 1
				_completed_end = i + 1
			i += 1
		return stmt_start

	func result(complete := false) -> Dictionary:
		_refresh_cleaned()
		var pending_start := _scan_new_completed()
		var pending := OUISource.js_trim(_cleaned.substr(pending_start))
		if pending == "":
			if _completed_count == 0:
				return OUIParser.empty_result()
			return _p.build_result(_completed.duplicate(), false, _completed_count)
		var closed := OUISource.auto_close(pending)
		var raws := OUISource.split(OUILexer.tokenize(closed["text"]))
		if raws.is_empty():
			if _completed_count == 0:
				return OUIParser.empty_result(closed["incomplete"])
			return _p.build_result(_completed.duplicate(), closed["incomplete"], _completed_count)
		var all := _completed.duplicate()
		var pending_stmts: Array = []
		for r in raws:
			if _completed.has(r["id"]) and closed["incomplete"]:
				continue
			var expr := OUIExprParser.parse(r["tokens"])
			var stmt := OUIParser.classify(r, expr)
			all[r["id"]] = stmt
			pending_stmts.append(stmt)
		var partial_ref: Variant = null
		if not complete:
			var m := _tail_re.search(_buf)
			if m != null:
				var tail := m.get_string()
				if pending.ends_with(tail):
					var before := pending.substr(0, pending.length() - tail.length())
					var again := RegEx.create_from_string("\\" + tail + "(?!\\w)")
					if again.search(before) == null:
						partial_ref = {"name": tail, "stmts": pending_stmts}
		return _p.build_result(all, closed["incomplete"], _completed_count + raws.size(), partial_ref)
