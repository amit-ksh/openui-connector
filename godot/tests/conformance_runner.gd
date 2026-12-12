## Runs the official OpenUI 1.0 program fixtures (Level 1).
##
##   godot --headless --path godot --script res://tests/conformance_runner.gd -- \
##       [--fixtures <dir>] [--case <area/name substring>] [--verbose]
##
## Follows spec/fixtures/1.0/README.md and the reference runner
## (packages/lang-core/src/__tests__/conformance.test.ts).
extends SceneTree

var lib: OUILibrary
var fixtures_dir := ""
var verbose := false


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	fixtures_dir = ProjectSettings.globalize_path("res://").path_join("../spec-fixtures/1.0").simplify_path()
	var only := ""
	var i := 0
	while i < args.size():
		match args[i]:
			"--fixtures":
				fixtures_dir = args[i + 1]; i += 1
			"--case":
				only = args[i + 1]; i += 1
			"--verbose":
				verbose = true
		i += 1
	lib = OUILibrary.load_file(fixtures_dir.path_join("library.json"))
	lib.functions["Upper"] = func(a: Dictionary) -> Variant:
		return ("" if a.get("text") == null else OUIEcma.to_js_string(a["text"])).to_upper()
	var passed := 0
	var failed: Array = []
	for area in _dirs(fixtures_dir):
		for name in _dirs(fixtures_dir.path_join(area)):
			var id: String = area + "/" + name
			if only != "" and not id.contains(only):
				continue
			var diffs := _run_case(id)
			if diffs.is_empty():
				passed += 1
				if verbose:
					print("PASS ", id)
			else:
				failed.append(id)
				print("FAIL ", id)
				for d in diffs:
					print("    ", d)
	var total := passed + failed.size()
	print("program %d/%d" % [passed, total])
	quit(0 if failed.is_empty() else 1)


func _dirs(path: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(path)
	if d == null:
		push_error("cannot open " + path)
		return out
	for n in d.get_directories():
		out.append(n)
	out.sort()
	return out


func _read(id: String, file: String) -> Variant:
	var p := fixtures_dir.path_join(id).path_join(file)
	if not FileAccess.file_exists(p):
		return null
	return FileAccess.get_file_as_string(p)


func _run_case(id: String) -> Array:
	var validation: Variant = _read(id, "validation.json")
	if validation != null:
		return _run_validation(validation)
	var expected: Dictionary = JSON.parse_string(_read(id, "expected.json"))
	var parser := OUIParser.new(lib)
	var chunks_text: Variant = _read(id, "chunks.json")
	if chunks_text != null:
		var chunks: Array = JSON.parse_string(chunks_text)
		var st := parser.stream()
		for ci in chunks.size():
			st.push(chunks[ci], ci == chunks.size() - 1)
		var out: Array = []
		for d in _check(id, expected, st.result(true), null):
			out.append("streamed " + d)
		for d in _check(id, expected, parser.parse("".join(PackedStringArray(chunks))), null):
			out.append("batch " + d)
		return out
	var input: String = _read(id, "input.oui")
	var patch: Variant = _read(id, "patch.oui")
	if patch == null:
		return _check(id, expected, parser.parse(input), null)
	var merged := OUIMerge.merge(input, patch)
	var statements: Array = []
	var re := RegEx.create_from_string("^(\\$?\\w+)\\s*=(?!=)")
	for line in merged.split("\n"):
		var m := re.search(line)
		if m != null:
			statements.append(m.get_string(1))
	return _check(id, expected, parser.parse(merged), statements)


func _run_validation(text: String) -> Array:
	var data: Dictionary = JSON.parse_string(text)
	var out: Array = []
	var cases: Array = data["cases"]
	for i in cases.size():
		var c: Dictionary = cases[i]
		var err := OUIRules.validate(c["value"], OUIRules.parse_structured(c["rules"]))
		if (err == "") != c["valid"]:
			out.append("case %d %s %s: got %s" % [i, JSON.stringify(c["rules"]), JSON.stringify(c["value"]), err])
	return out


# ── Canonical result ────────────────────────────────────────────────────────

func evaluate_result(result: Dictionary) -> Dictionary:
	var store := OUIStore.new()
	store.initialize(result.get("stateDeclarations", {}))
	var ctx := OUIEval.Ctx.new()
	ctx.lib = lib
	ctx.get_state = func(name: String) -> Variant: return store.get_value(name)
	ctx.resolve_ref_fn = func(name: String) -> Variant:
		for q in result["queryStatements"]:
			if q["statementId"] == name:
				return OUIEval.evaluate(q["defaultsAST"], ctx) if q["defaultsAST"] != null else null
		for m in result["mutationStatements"]:
			if m["statementId"] == name:
				return {"status": "idle", "data": null, "error": null}
		return null
	for fname in lib.spec.get("schema", {}).get("functions", {}):
		var fdef: Dictionary = lib.spec["schema"]["functions"][fname].duplicate()
		fdef["fn"] = lib.functions.get(fname, Callable())
		ctx.functions[fname] = fdef
	ctx.actions = lib.spec.get("schema", {}).get("actions", {})
	var runtime_errors: Array = []
	var tree: Variant = null
	if result["root"] != null:
		tree = OUIEval.evaluate_element(result["root"], ctx, runtime_errors)
	elif result.has("rootExpression"):
		var v: Variant = OUIEval.evaluate(result["rootExpression"], ctx, true)
		if OUIAst.is_element(v):
			tree = OUIEval.evaluate_element(v, ctx, runtime_errors)
		else:
			runtime_errors.append({"source": "runtime", "code": "no-root", "statementId": "root", "message": "root does not evaluate to a component"})
	var error_objects: Array = []
	for e in result["meta"]["errors"]:
		var o: Dictionary = e.duplicate()
		o["source"] = "parser"
		if o.get("path", "") == "":
			o.erase("path")
		error_objects.append(o)
	error_objects.append_array(runtime_errors)
	var errors: Array = []
	for e in error_objects:
		errors.append({"code": e["code"], "statementId": e.get("statementId")})
	var summary: Variant = summarize(tree, ctx)
	# The resolve lambda captures ctx; break the cycle so ctx and the lambda can be freed.
	ctx.get_state = Callable()
	ctx.resolve_ref_fn = Callable()
	return {
		"tree": tree,
		"root": summary,
		"errors": errors,
		"errorObjects": error_objects,
		"unresolved": result["meta"]["unresolved"],
		"orphans": result["meta"]["orphaned"],
		"incomplete": result["meta"]["incomplete"],
		"state": result.get("stateDeclarations", {}),
	}


func summarize(v: Variant, ctx: OUIEval.Ctx) -> Variant:
	if typeof(v) == TYPE_ARRAY:
		var out: Array = []
		for x in v:
			out.append(summarize(x, ctx))
		return out
	if typeof(v) != TYPE_DICTIONARY:
		return v
	if v.get("type") == "element":
		var props := {}
		for k in v["props"]:
			var s: Variant = summarize(v["props"][k], ctx)
			if s != null:
				props[k] = s
		return {"type": v["typeName"], "props": props}
	if typeof(v.get("steps")) == TYPE_ARRAY:
		var acts: Array = []
		for s in v["steps"]:
			acts.append(_summarize_action(s, ctx))
		return {"actions": acts}
	if v.get("__reactive") == "assign":
		return {"$binding": v["target"]}
	var o := {}
	for k in v:
		o[k] = summarize(v[k], ctx)
	return o


func _summarize_action(s: Dictionary, ctx: OUIEval.Ctx) -> Dictionary:
	match s.get("type"):
		"continue_conversation":
			return {"action": "ToAssistant", "args": [s["message"]] if s.get("context") == null else [s["message"], s["context"]]}
		"open_url":
			return {"action": "OpenUrl", "args": [s["url"]]}
		"set":
			return {"action": "Set", "args": [s["target"], OUIEval.evaluate(s["valueAST"], ctx)]}
		"reset":
			return {"action": "Reset", "args": s["targets"]}
		"run":
			return {"action": "Run", "args": [s["statementId"]]}
	var params: Dictionary = s.get("params", {})
	var keys: Array = lib.action_params.get(s.get("name"), params.keys())
	var args: Array = []
	for k in keys:
		args.append(summarize(params.get(k), ctx))
	return {"action": s.get("name"), "args": args}


# ── Comparison ──────────────────────────────────────────────────────────────

static func deep_equal(a: Variant, b: Variant) -> bool:
	if OUIEcma.is_number(a) and OUIEcma.is_number(b):
		return float(a) == float(b)
	if OUIEcma.is_string(a) and OUIEcma.is_string(b):
		return String(a) == String(b)
	if typeof(a) != typeof(b):
		return false
	match typeof(a):
		TYPE_NIL:
			return true
		TYPE_BOOL:
			return a == b
		TYPE_ARRAY:
			if a.size() != b.size():
				return false
			for i in a.size():
				if not deep_equal(a[i], b[i]):
					return false
			return true
		TYPE_DICTIONARY:
			if a.size() != b.size():
				return false
			for k in a:
				if not b.has(k) or not deep_equal(a[k], b[k]):
					return false
			return true
	return false


static func _claims(expected: Array, actual: Array) -> bool:
	var pool := actual.duplicate()
	var exp := expected.duplicate()
	exp.sort_custom(func(x, y): return x.size() > y.size())
	for e in exp:
		var found := -1
		for i in pool.size():
			var ok := true
			for k in e:
				if not deep_equal(e[k], pool[i].get(k)):
					ok = false
					break
			if ok:
				found = i
				break
		if found == -1:
			return false
		pool.remove_at(found)
	return true


static func _as_set(xs: Variant) -> Variant:
	if typeof(xs) != TYPE_ARRAY:
		return xs
	var d := {}
	for x in xs:
		d[x] = true
	var out := d.keys()
	out.sort()
	return out


func _json(v: Variant) -> String:
	return JSON.stringify(_jsonable(v))


func _jsonable(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			return int(v) if v == floorf(v) and absf(v) < 1e15 else v
		TYPE_ARRAY:
			var out: Array = []
			for x in v:
				out.append(_jsonable(x))
			return out
		TYPE_DICTIONARY:
			var o := {}
			for k in v:
				o[k] = _jsonable(v[k])
			return o
		TYPE_OBJECT:
			return "<object>"
	return v


func _check(id: String, expected: Dictionary, result: Dictionary, statements: Variant) -> Array:
	var actual := evaluate_result(result)
	actual["statements"] = statements
	var diffs: Array = []
	var keys := ["root", "errors", "unresolved", "orphans", "incomplete", "state", "statements", "errorObjects"]
	var optional := ["state", "statements", "errorObjects"]
	for k in keys:
		if not expected.has(k) and k in optional:
			continue
		var want: Variant = expected.get(k)
		var got: Variant = actual.get(k)
		var ok := false
		match k:
			"errors":
				ok = typeof(got) == TYPE_ARRAY and want.size() == got.size() and _claims(want, got)
			"errorObjects":
				ok = _claims(want, got)
			"unresolved", "orphans":
				ok = deep_equal(_as_set(want), _as_set(got))
			_:
				ok = deep_equal(want, got)
		if not ok:
			diffs.append("%s: expected %s, got %s" % [k, _json(want), _json(got)])
	if id.contains("-roundtrip-") and actual["tree"] != null:
		var text := OUISerialize.tree_to_source(actual["tree"], lib)
		var again: Variant = evaluate_result(OUIParser.new(lib).parse(text))["root"]
		if not deep_equal(again, expected["root"]):
			diffs.append("roundtrip: %s parses to %s" % [JSON.stringify(text), _json(again)])
	return diffs
