## Runs the interactions.json part of the official OpenUI 1.0 fixtures (Level 2).
##
##   godot --headless --path godot --script res://tests/interaction_runner.gd -- \
##       [--fixtures <dir>] [--case <area/name substring>] [--verbose]
##
## Mirrors packages/react-lang/src/__tests__/conformance.interactions.test.tsx:
## headless fake renderers for Form, Input and Button register handlers by
## statement id; the steps replay against an OUIRuntime.
extends SceneTree

const Deep := preload("res://tests/conformance_runner.gd")

var lib: OUILibrary
var fixtures_dir := ""
var verbose := false

# Per-case state (the fake "DOM").
var _clicks := {}
var _inputs := {}
var _events: Array = []
var _tool_calls: Array = []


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
	lib.functions["Upper"] = _upper
	var passed := 0
	var failed: Array = []
	for area in _dirs(fixtures_dir):
		for name in _dirs(fixtures_dir.path_join(area)):
			var id: String = area + "/" + name
			if only != "" and not id.contains(only):
				continue
			var p := fixtures_dir.path_join(id).path_join("interactions.json")
			if not FileAccess.file_exists(p):
				continue
			var diffs: Array = await _run_case(id, p)
			if diffs.is_empty():
				passed += 1
				if verbose:
					print("PASS ", id)
			else:
				failed.append(id)
				print("FAIL ", id)
				for d in diffs:
					print("    ", d)
	print("interactions %d/%d" % [passed, passed + failed.size()])
	quit(0 if failed.is_empty() else 1)


func _upper(a: Dictionary) -> Variant:
	return ("" if a.get("text") == null else OUIEcma.to_js_string(a["text"])).to_upper()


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


# ── Fake renderers ──────────────────────────────────────────────────────────

## Walk the evaluated tree like a renderer would, registering handlers by statement id.
func _render(rt: OUIRuntime) -> void:
	_clicks.clear()
	_inputs.clear()
	var tree: Variant = rt.evaluate_tree()["tree"]
	if tree != null:
		_render_value(rt, tree, "")


func _render_value(rt: OUIRuntime, v: Variant, form: String) -> void:
	if typeof(v) == TYPE_ARRAY:
		for x in v:
			_render_value(rt, x, form)
		return
	if not OUIAst.is_element(v):
		return
	var props: Dictionary = v["props"]
	var sid: String = v.get("statementId", "")
	var child_form := form
	match v["typeName"]:
		"Form":
			child_form = String(props.get("name", ""))
		"Input":
			var name := String(props.get("name", ""))
			_inputs[sid] = func(text: String) -> void:
				var bound: Variant = props.get("value")
				if OUIAst.is_reactive_assign(bound):
					rt.set_binding(bound, text)
				else:
					# A form field records its componentType; a bound $variable takes the plain value.
					rt.set_field_value(form, "input", name, text)
		"Button":
			_clicks[sid] = func() -> void:
				await rt.trigger_action(String(props.get("label", "")), form, props.get("action"))
	for key in props:
		_render_value(rt, props[key], child_form)


# ── Running a case ──────────────────────────────────────────────────────────

func _run_case(id: String, path: String) -> Array:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var steps: Array = data["interactions"]
	var expected: Dictionary = data["expected"]
	var program := FileAccess.get_file_as_string(fixtures_dir.path_join(id).path_join("input.oui"))
	_events = []
	_tool_calls = []
	var tools := {}
	var i := 0
	# Tool steps before the first user step apply before the program mounts.
	while i < steps.size() and steps[i].has("tool"):
		_set_tool(tools, steps[i]["tool"], steps[i].get("result"))
		i += 1
	var rt := OUIRuntime.new(lib)
	rt.tools = tools
	rt.host_event.connect(_on_event)
	rt.tree_changed.connect(_render.bind(rt))
	rt.set_source(program, false)
	_render(rt)
	var diffs: Array = []
	while i < steps.size():
		var s: Dictionary = steps[i]
		if s.has("tool"):
			_set_tool(tools, s["tool"], s.get("result"))
			i += 1
			continue
		var sid: String
		var handler: Variant
		if s.has("type"):
			sid = s["type"][0]
			handler = _inputs.get(sid)
		else:
			sid = s["click"]
			handler = _clicks.get(sid)
		if handler == null:
			diffs.append("step %d: nothing rendered for %s" % [i, sid])
			break
		if s.has("type"):
			handler.call(s["type"][1])
		else:
			await handler.call()
		_render(rt)
		i += 1

	# Each expected event is compared on the keys it lists; null means absent or null.
	var want: Array = expected.get("events", [])
	var events_ok := want.size() == _events.size()
	if events_ok:
		for k in want.size():
			for key in want[k]:
				if not Deep.deep_equal(want[k][key], _events[k].get(key)):
					events_ok = false
	if not events_ok:
		diffs.append("events: expected %s, got %s" % [JSON.stringify(want), JSON.stringify(_events)])
	for key in expected.get("state", {}):
		var got: Variant = rt.store.get_value(key)
		if not Deep.deep_equal(expected["state"][key], got):
			diffs.append("state %s: expected %s, got %s" % [key, JSON.stringify(expected["state"][key]), JSON.stringify(got)])
	# Consecutive identical calls count once.
	var calls: Array = []
	for k in _tool_calls.size():
		if k == 0 or not Deep.deep_equal(_tool_calls[k], _tool_calls[k - 1]):
			calls.append(_tool_calls[k])
	if expected.has("toolCalls") and not Deep.deep_equal(expected["toolCalls"], calls):
		diffs.append("toolCalls: expected %s, got %s" % [JSON.stringify(expected["toolCalls"]), JSON.stringify(calls)])
	rt.dispose()
	return diffs


func _on_event(e: Dictionary) -> void:
	_events.append(e.duplicate(true))


func _set_tool(tools: Dictionary, name: String, result: Variant) -> void:
	tools[name] = func(args: Dictionary) -> Variant:
		_tool_calls.append({"tool": name, "args": args.duplicate(true)})
		return result
