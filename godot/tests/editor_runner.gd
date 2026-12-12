## Headless checks for the editor dock logic (no EditorInterface needed).
##
##   godot --headless --path godot --script res://tests/editor_runner.gd
##
## Covers the tool whitelist and value coercion, the tools against a fake scene, settings
## storage, the conversation/edit-merge flow, the offline recordings (zero errors through
## runtime + reconciler) and a full dock run in offline mode.
extends SceneTree

const LIB_PATH := "res://addons/openui/libraries/openui-godot.library.json"
const SAMPLES := "res://addons/openui/samples/"

var _passed := 0
var _failed := 0


class FakeStore:
	extends RefCounted
	var data := {}
	func has_setting(k: String) -> bool: return data.has(k)
	func get_setting(k: String) -> Variant: return data[k]
	func set_setting(k: String, v: Variant) -> void: data[k] = v


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL ", what)


func _init() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _make_tools(scene_root: Node, selected: Array, answers: Array) -> OUIEditorTools:
	var t := OUIEditorTools.new()
	t.root_provider = func() -> Node: return scene_root
	t.selection_provider = func() -> Array: return selected
	t.confirm = func(_text: String) -> OUIRuntime.Pending:
		var p := OUIRuntime.Pending.new()
		answers.append(p)
		return p
	return t


func _run() -> void:
	_test_coerce()
	_test_whitelists()
	await _test_tools()
	_test_settings()
	_test_conversation()
	await _test_samples()
	await _test_dock()
	print("editor %d/%d" % [_passed, _passed + _failed])
	quit(0 if _failed == 0 else 1)


func _test_coerce() -> void:
	var c := OUIEditorTools.coerce_value
	_check(c.call(3.0, TYPE_INT) == {"ok": true, "value": 3}, "int from float")
	_check(c.call("2.5", TYPE_FLOAT)["value"] == 2.5, "float from string")
	_check(c.call("x", TYPE_FLOAT)["ok"] == false, "float rejects text")
	_check(c.call(true, TYPE_FLOAT)["ok"] == false, "float rejects bool")
	_check(c.call("true", TYPE_BOOL)["value"] == true, "bool from string")
	_check(c.call([1, 2], TYPE_VECTOR2)["value"] == Vector2(1, 2), "vector2 from array")
	_check(c.call(2.0, TYPE_VECTOR2)["value"] == Vector2(2, 2), "vector2 uniform")
	_check(c.call({"x": 1, "y": 2, "z": 3}, TYPE_VECTOR3)["value"] == Vector3(1, 2, 3), "vector3 from dict")
	_check(c.call([1, 2], TYPE_VECTOR3)["ok"] == false, "vector3 wrong size")
	_check(c.call("#ff0000", TYPE_COLOR)["value"] == Color.RED, "color from hex")
	_check(c.call("red", TYPE_COLOR)["value"] == Color.RED, "color from name")
	_check(c.call("not a color", TYPE_COLOR)["ok"] == false, "color rejects junk")
	_check(c.call([1, 0, 0], TYPE_COLOR)["value"] == Color.RED, "color from array")
	_check(c.call(INF, TYPE_FLOAT)["ok"] == false, "float rejects inf")
	_check(c.call({"a": 1}, TYPE_STRING)["ok"] == false, "string rejects dict")
	_check(c.call("x", TYPE_OBJECT)["ok"] == false, "object type rejected")
	_check(c.call("x".repeat(5000), TYPE_STRING)["value"].length() == OUIEditorTools.MAX_STRING, "string capped")


func _test_whitelists() -> void:
	_check(OUIEditorTools.is_blocked_property("script") and OUIEditorTools.is_blocked_property("position:x"), "blocked props")
	_check(not OUIEditorTools.is_blocked_property("position"), "position allowed")
	_check(OUIEditorTools.is_allowed_class("Node2D") and not OUIEditorTools.is_allowed_class("EditorPlugin"), "class whitelist")
	_check(not OUIEditorTools.is_allowed_class("HTTPRequest") and not OUIEditorTools.is_allowed_class("Window"), "risky classes blocked")
	var scene := Node2D.new()
	var child := Node.new()
	child.name = "Kid"
	scene.add_child(child)
	_check(OUIEditorTools.resolve_node(scene, "Kid") == child, "resolve relative")
	_check(OUIEditorTools.resolve_node(scene, ".") == scene, "resolve root")
	_check(OUIEditorTools.resolve_node(scene, "/root") == null, "reject absolute")
	_check(OUIEditorTools.resolve_node(scene, "../x") == null and OUIEditorTools.resolve_node(scene, "Kid/../Kid") == null, "reject ..")
	_check(OUIEditorTools.resolve_node(scene, "Kid:name") == null, "reject subpath")
	scene.free()


func _test_tools() -> void:
	var scene := Node2D.new()
	scene.name = "Level"
	var player := Sprite2D.new()
	player.name = "Player"
	scene.add_child(player)
	root.add_child(scene)
	var answers: Array = []
	var t := _make_tools(scene, [player], answers)
	var sel: Dictionary = t.get_selection()
	_check(sel["count"] == 1 and sel["nodes"][0]["path"] == "Player" and sel["nodes"][0]["class"] == "Sprite2D", "get_selection")
	_check(sel["nodes"][0]["props"].has("position") and not sel["nodes"][0]["props"].has("texture"), "props whitelisted by type")
	_check(JSON.stringify(sel) != "", "selection is JSON-able")
	_check(t.get_node_props({"path": "Player"}).has("props"), "get_node_props")
	_check(t.get_node_props({"path": "/root"}) is OUIRuntime.ToolError, "get_node_props rejects absolute")
	var listing: Dictionary = t.list_scene_nodes({"max_depth": 99})
	_check(listing["nodes"].size() == 2 and not listing["truncated"], "list_scene_nodes")

	var bad: Variant = t.set_node_property({"path": "Player", "property": "script", "value": "x"})
	_check(bad is OUIRuntime.ToolError and answers.is_empty(), "script write refused without prompting")
	var pending: Variant = t.set_node_property({"path": "Player", "property": "rotation_degrees", "value": 30.0})
	_check(pending is OUIRuntime.Pending and player.rotation_degrees == 0.0, "write waits for confirmation")
	answers[0].resolve(false)
	_check(pending.value is OUIRuntime.ToolError and player.rotation_degrees == 0.0, "declined write changes nothing")
	var p2: Variant = t.set_node_property({"path": "Player", "property": "rotation_degrees", "value": 30.0})
	answers[1].resolve(true)
	_check(is_equal_approx(player.rotation_degrees, 30.0) and p2.value["ok"], "confirmed write applies")
	var direct: Variant = t.set_node_property({"path": "Player", "property": "scale", "value": 2.0})
	_check(direct is Dictionary and player.scale == Vector2(2, 2), "second write in a generation needs no new prompt")
	t.begin_generation()
	_check(t.set_node_property({"path": "Player", "property": "visible", "value": false}) is OUIRuntime.Pending, "new generation asks again")
	_check(t.set_node_property({"path": "Player", "property": "rotation_degrees", "value": "abc"}) is OUIRuntime.ToolError, "bad value refused")
	_check(t.create_node({"parent": ".", "class": "EditorPlugin", "name": "X"}) is OUIRuntime.ToolError, "create_node refuses unsafe class")
	_check(t.create_node({"parent": ".", "class": "Node2D", "name": "Player"}) is OUIRuntime.ToolError, "create_node refuses duplicate")
	_check(t.create_node({"parent": ".", "class": "Node2D", "name": "a/b"}) is OUIRuntime.ToolError, "create_node refuses bad name")
	t._approved = true
	var made: Variant = t.create_node({"parent": ".", "class": "Marker2D", "name": "Spawn"})
	_check(made is Dictionary and scene.get_node_or_null("Spawn") is Marker2D, "create_node adds the node")
	var no_confirm := OUIEditorTools.new()
	no_confirm.root_provider = func() -> Node: return scene
	_check(no_confirm.set_node_property({"path": "Player", "property": "visible", "value": false}) is OUIRuntime.ToolError, "no confirm UI means no writes")
	scene.queue_free()
	await _frames(1)


func _test_settings() -> void:
	var store := FakeStore.new()
	var s := OUIEditorSettings.new(store)
	_check(s.get_value(OUIEditorSettings.KEY_OFFLINE) == true, "offline by default")
	var secret := "sk-" + "sentinel-" + "12345"
	s.set_value(OUIEditorSettings.KEY_API_KEY, secret)
	_check(s.api_key() == secret and s.make_llm_client().api_key == secret, "key read back")
	_check(s.get_value(OUIEditorSettings.KEY_PROVIDER) == "nebius_flash" and s.make_llm_client().model.begins_with("deepseek-ai/DeepSeek-V4.1-Flash"), "Nebius Flash preset is the default provider")
	s.set_value(OUIEditorSettings.KEY_PROVIDER, "custom")
	s.set_value(OUIEditorSettings.KEY_ENDPOINT, "http://localhost:11434/v1")
	s.set_value(OUIEditorSettings.KEY_MODEL, "llama3.1")
	_check(s.make_llm_client().base_url == "http://localhost:11434/v1" and s.describe() == "llama3.1 @ http://localhost:11434/v1", "custom provider uses endpoint and model")
	s.set_value(OUIEditorSettings.KEY_PROVIDER, "nebius_flash")
	var all_namespaced := true
	for k in store.data:
		all_namespaced = all_namespaced and String(k).begins_with("openui/")
	_check(all_namespaced and store.data.has("openui/api_key"), "keys live in the editor settings store")
	_check(not _any_file_contains("res://", secret), "key never written to res://")
	_check(not "api_key" in FileAccess.get_file_as_string("res://project.godot"), "project.godot has no key")


func _any_file_contains(dir: String, needle: String) -> bool:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() in ["gd", "json", "cfg", "godot", "tres", "tscn", "oui"]:
			if needle in FileAccess.get_file_as_string(dir.path_join(f)):
				return true
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			if _any_file_contains(dir.path_join(d), needle):
				return true
	return false


func _test_conversation() -> void:
	var lib := OUILibrary.load_file(LIB_PATH)
	var conv := OUIConversation.new(lib, OUIEditorTools.specs())
	var m1 := conv.begin("tune the player", {"count": 1})
	_check(m1[0]["role"] == "system" and "get_selection" in m1[0]["content"] and "set_node_property" in m1[0]["content"], "system prompt lists editor tools")
	_check(not "## Edit Mode" in m1[0]["content"] and not conv.is_edit(), "first prompt is not edit mode")
	_check("Editor context" in m1[1]["content"], "context added to the user turn")
	var program := FileAccess.get_file_as_string(SAMPLES + "node_tuning.oui")
	conv.finish(program)
	_check(conv.history.size() == 1 and conv.turns[1]["content"].begins_with("]]>openui:content"), "assistant turn stored with markers")
	var m2 := conv.begin("add a reset button")
	_check("## Edit Mode" in m2[0]["content"] and conv.is_edit(), "follow-up uses edit mode")
	_check(m2[2]["content"].begins_with("$rot = [0]"), "model sees the previous program without markers")
	var patch := FileAccess.get_file_as_string(SAMPLES + "node_tuning_reset.oui")
	_check(conv.program_for(patch.substr(0, patch.length() - 10), false) == conv.program_for(patch.get_slice("\n", 0) + "\n", false), "partial last line is not merged")
	var merged := conv.finish(patch)
	_check("reset = Button" in merged and "$tint" in merged and "setRot = Mutation" in merged, "merge keeps old statements and adds new")
	_check(OUIConversation.offline_sample("make a shop") == "shop" and OUIConversation.offline_sample("hello") == "", "offline sample matching")
	_check(OUIConversation.offline_sample("add a reset button", merged) == "node_tuning_reset", "reset patch only when it applies")


func _program_errors(lib: OUILibrary, text: String, tools: Dictionary, initial: OUIRuntime = null) -> Array:
	var rt := initial if initial != null else OUIRuntime.new(lib)
	rt.tools = tools
	var host := VBoxContainer.new()
	root.add_child(host)
	var rec := OUIReconciler.new()
	root.add_child(rec)
	rec.bind(rt, host)
	rt.set_source(text, false)
	await _frames(4)
	var errors := rt.get_errors(rt.evaluate_tree()["errors"])
	var bad := errors.filter(func(e: Dictionary) -> bool: return e.get("severity") != "warning")
	var controls := host.get_child_count()
	rec.unbind()
	rt.dispose()
	rec.queue_free()
	host.queue_free()
	return [bad, controls]


func _test_samples() -> void:
	var lib := OUILibrary.load_file(LIB_PATH)
	var scene := Node2D.new()
	scene.name = "Level"
	root.add_child(scene)
	var tool_owner := _make_tools(scene, [scene], [])
	var tools := tool_owner.tool_map()
	var merged_base := ""
	for n in ["dashboard", "shop", "node_tuning", "node_tuning_reset"]:
		var events := ReplayLoad.load_events(SAMPLES + n + ".stream.json")
		var text := ""
		var sized := true
		var jitter := true
		for i in events.size():
			var piece: String = events[i]["text"]
			text += piece
			sized = sized and piece.length() <= 8 and (i == events.size() - 1 or piece.length() >= 2)
			if i > 0:
				var dt: float = events[i]["t"] - events[i - 1]["t"]
				jitter = jitter and dt >= 15 and dt <= 40
		_check(events.size() > 5 and text == FileAccess.get_file_as_string(SAMPLES + n + ".oui"), n + " recording matches its .oui")
		_check(sized and jitter, n + " pieces are token sized with 15-40 ms jitter")
		if n == "node_tuning_reset":
			text = OUIMerge.merge(merged_base, text)
		elif n == "node_tuning":
			merged_base = text
		var out: Array = await _program_errors(lib, text, tools)
		_check(out[0].is_empty() and out[1] > 0, "%s renders with zero errors (%s)" % [n, JSON.stringify(out[0])])
	# Recordings of real model runs (tests/live_runner.gd) must parse and render with zero errors too.
	var live_tools := tools.duplicate()
	live_tools["get_inventory"] = func(_a: Dictionary) -> Dictionary: return {"items": [{"id": "x", "name": "X", "price": 5, "stock": 1, "description": "d"}]}
	live_tools["get_gold"] = func(_a: Dictionary) -> Dictionary: return {"gold": 100}
	live_tools["buy_item"] = func(_a: Dictionary) -> Dictionary: return {"ok": true, "gold": 95, "message": "Sold"}
	for f in DirAccess.get_files_at(SAMPLES + "live/"):
		if not f.ends_with(".stream.json"):
			continue
		var n := f.trim_suffix(".stream.json")
		var live_text := ""
		for e in ReplayLoad.load_events(SAMPLES + "live/" + f):
			live_text += e["text"]
		var live_out: Array = await _program_errors(lib, live_text, live_tools)
		var live_bad := _without_game_actions(live_out[0])
		_check(live_text != "" and live_bad.is_empty() and live_out[1] > 0, "live/%s renders with zero errors (%s)" % [n, JSON.stringify(live_bad)])
		var oui_out: Array = await _program_errors(lib, FileAccess.get_file_as_string(SAMPLES + "live/" + n + ".oui"), live_tools)
		_check(_without_game_actions(oui_out[0]).is_empty() and oui_out[1] > 0, "live/%s.oui renders with zero errors" % n)
	scene.queue_free()


## The shop demo registers its own `@Haggle` action; this library only knows the built-in ones.
func _without_game_actions(errors: Array) -> Array:
	return errors.filter(func(e: Dictionary) -> bool: return not (e.get("code") == "unknown-function" and e.get("component") == "Haggle"))


class ReplayLoad:
	static func load_events(path: String) -> Array:
		return OUIReplayClient.load_file(path)


func _test_dock() -> void:
	var scene := Node2D.new()
	scene.name = "Level"
	var player := Sprite2D.new()
	player.name = "Player"
	scene.add_child(player)
	root.add_child(scene)
	var tools := _make_tools(scene, [player], [])
	var store := FakeStore.new()
	var dock := OUIDock.new(OUIEditorSettings.new(store), tools)
	root.add_child(dock)
	await _frames(2)
	dock.generate("make a tuning panel for the selected node")
	_check(dock.is_busy(), "dock starts streaming")
	var t0 := Time.get_ticks_msec()
	var saw_partial := false
	while dock.is_busy() and Time.get_ticks_msec() - t0 < 30000:
		await process_frame
		if dock.is_busy() and dock._ui_host.get_child_count() > 0:
			saw_partial = true
	_check(saw_partial, "controls appear while still streaming")
	_check(not dock.is_busy() and dock._conv.history.size() == 1, "generation finished and recorded")
	await _frames(3)
	_check(dock._ui_host.get_child_count() > 0 and "$rot" in dock._source.text, "UI and source tabs filled")
	dock.generate("add a reset button")
	while dock.is_busy() and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	await _frames(3)
	_check("reset = Button" in dock._source.text and "setRot = Mutation" in dock._source.text, "follow-up merged into the existing program")
	_check(store.data.get("openui/api_key") == null, "no key stored by default")
	root.remove_child(dock)
	dock.free()
	scene.queue_free()
