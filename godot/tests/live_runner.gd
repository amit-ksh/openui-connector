## OPT-IN live end-to-end test against a real model. Not part of test_all.sh / CI.
##
##   bash tools/live_test.sh          (loads NEBIUS_API_KEY from .env.local, runs all hosts)
##   NEBIUS_API_KEY=... tools/godot.sh --headless --path godot --script res://tests/live_runner.gd
##
## Runs the real OUILLMClient, runtime and reconciler:
##   (a) the shop demo through OpenUISurface with its registered tools: ask for the shop, press a
##       Buy button, verify the gold changed through the tool;
##   (b) the editor tuning panel through runtime + reconciler with the editor node tools on a
##       fabricated scene (writes auto-confirmed): ask for a panel, move a slider, press Apply.
## Each run records its stream to addons/openui/samples/live/ (*.stream.json + *.oui), but only when the
## program has zero errors: the offline tests parse every recording.
## Hard failures: API error, nothing rendered, the Buy / Apply interaction not working. Program
## errors and node identity are measured and reported but do not fail the run (they depend on the model).
## Prints one `LIVE_RESULT {json}` line per scenario and a summary table. The key is never printed.
extends SceneTree

const LIVE_DIR := "res://addons/openui/samples/live/"
const LIB := "res://addons/openui/libraries/openui-godot.library.json"
const TIMEOUT_MS := 120000

var _failures := 0
var _results: Array = []


func _init() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _find_all(node: Node, cls: String, out: Array = []) -> Array:
	for c in node.get_children():
		if c.is_class(cls):
			out.append(c)
		_find_all(c, cls, out)
	return out


func _widgets(node: Node) -> int:
	return _find_all(node, "Label").size() + _find_all(node, "Button").size() + _find_all(node, "PanelContainer").size()


func _buttons_like(node: Node, pattern: String) -> Array:
	var re := RegEx.create_from_string("(?i)" + pattern)
	return _find_all(node, "Button").filter(func(b: Button) -> bool: return re.search(b.text) != null and not b.disabled and b.is_visible_in_tree())


func _check(ok: bool, what: String, m: Dictionary) -> void:
	if not ok:
		_failures += 1
		print("  FAIL ", what)
		m["failed_checks"].append(what)


func _save_sample(name: String, recording: Array, source: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LIVE_DIR))
	# Replays should not wait for the network round trip: the first chunk starts at 0 ms.
	var t0 := 0.0 if recording.is_empty() else float(recording[0]["t"])
	var rec: Array = []
	for e in recording:
		rec.append({"t": int(float(e["t"]) - t0), "text": e["text"]})
	var f := FileAccess.open(LIVE_DIR + name + ".stream.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(rec, "\t"))
	f.close()
	var o := FileAccess.open(LIVE_DIR + name + ".oui", FileAccess.WRITE)
	o.store_string(OUISource.strip_fences(source).strip_edges() + "\n")
	o.close()


func _new_metrics(scenario: String) -> Dictionary:
	return {"scenario": scenario, "ttft_ms": -1, "first_control_ms": -1, "total_ms": -1, "chunks": 0, "reconciles": 0,
			"identity_kept": false, "errors": [], "failed_checks": [], "interaction": "", "api_error": ""}


func _run() -> void:
	var key := OUIProviders.resolve_api_key("", OUIProviders.DEFAULT_ID)
	if key == "":
		print("SKIP live_runner: no API key (set NEBIUS_API_KEY or OPENUI_API_KEY)")
		quit(0)
		return
	await _scenario_shop()
	await _scenario_tuning()
	print("")
	print("%-8s %-9s %-9s %-9s %-7s %-10s %-9s %-6s %s" % ["godot", "ttft_ms", "ctrl_ms", "total_ms", "chunks", "reconciles", "identity", "errors", "interaction"])
	for m in _results:
		print("%-8s %-9d %-9d %-9d %-7d %-10d %-9s %-6d %s" % [m["scenario"], m["ttft_ms"], m["first_control_ms"], m["total_ms"],
				m["chunks"], m["reconciles"], str(m["identity_kept"]), (m["errors"] as Array).size(), m["interaction"]])
	quit(1 if _failures > 0 else 0)


# (a) shop through OpenUISurface -------------------------------------------------------------------

func _scenario_shop() -> void:
	var m := _new_metrics("shop")
	var shop: Control = load("res://demo/shop/shop.tscn").instantiate()
	root.add_child(shop)
	await _frames(2)
	var surface: OpenUISurface = shop.get_node("ShopPanel/Column/Surface")
	surface.provider = "nebius_flash"
	surface.record_stream = true
	var state := {"done": false, "failed": ""}
	surface.generation_finished.connect(func(_s: String) -> void: state["done"] = true)
	surface.generation_failed.connect(func(msg: String) -> void: state["failed"] = msg)
	var first_card: Array = []
	var t0 := Time.get_ticks_msec()
	(shop.get_node("TalkButton") as Button).pressed.emit()  # -> generate("Show the shop for a level 7 ranger")
	while not state["done"] and state["failed"] == "" and Time.get_ticks_msec() - t0 < TIMEOUT_MS:
		await process_frame
		var now := Time.get_ticks_msec() - t0
		if m["ttft_ms"] < 0 and surface.source != "":
			m["ttft_ms"] = now
		if m["first_control_ms"] < 0 and _widgets(surface) > 0:
			m["first_control_ms"] = now
		if first_card.is_empty():
			var cards := _find_all(surface, "PanelContainer")
			if not cards.is_empty():
				first_card = [cards[0], cards[0].get_instance_id()]
	m["total_ms"] = Time.get_ticks_msec() - t0
	m["api_error"] = state["failed"]
	_check(state["failed"] == "", "no API error: " + String(state["failed"]), m)
	await _frames(6)
	m["chunks"] = surface.last_recording.size()
	m["reconciles"] = surface.reconciler.reconcile_count
	m["identity_kept"] = not first_card.is_empty() and is_instance_valid(first_card[0]) and first_card[0].get_instance_id() == first_card[1]
	m["errors"] = surface.get_errors()
	# Model slips (type mismatches, a redefined root) are reported in the table, not failures.
	_check(_widgets(surface) > 5, "controls were rendered", m)
	var program_errors: Array = m["errors"]
	# Buy: any enabled button that says Buy. The game state must change through buy_item.
	var gold_before: int = shop.gold
	var buys := _buttons_like(surface, "buy|purchase")
	_check(not buys.is_empty(), "the shop has an enabled Buy button", m)
	if not buys.is_empty():
		var label: String = buys[0].text
		(buys[0] as Button).pressed.emit()
		var t1 := Time.get_ticks_msec()
		while shop.gold == gold_before and Time.get_ticks_msec() - t1 < 5000:
			await process_frame
		await _frames(4)
		var via_tool: int = int((surface._tools["get_gold"] as Callable).call({}).get("gold", -1))
		_check(shop.gold < gold_before and via_tool == shop.gold, "pressing '%s' changed gold %d -> %d (get_gold says %d)" % [label, gold_before, shop.gold, via_tool], m)
		m["interaction"] = "buy '%s': gold %d -> %d" % [label, gold_before, shop.gold]
	# Only a program that parses cleanly AND works becomes an offline sample.
	if state["failed"] == "" and program_errors.is_empty() and shop.gold < gold_before:
		_save_sample("shop", surface.last_recording, surface.source)
	else:
		print("  (shop sample not saved: errors or the Buy button did not work)")
		print(surface.source.left(3000))
	_results.append(m)
	_print_result(m)
	shop.queue_free()
	await _frames(2)


# (b) editor tuning panel through runtime + reconciler ---------------------------------------------

func _scenario_tuning() -> void:
	var m := _new_metrics("tuning")
	var scene := Node2D.new()
	scene.name = "Level"
	var player := Sprite2D.new()
	player.name = "Player"
	scene.add_child(player)
	root.add_child(scene)
	var tools := OUIEditorTools.new()
	tools.root_provider = func() -> Node: return scene
	tools.selection_provider = func() -> Array: return [player]
	tools.confirm = func(_t: String) -> OUIRuntime.Pending:  # stands in for the confirmation dialog
		var p := OUIRuntime.Pending.new()
		p.resolve(true)
		return p
	var lib := OUILibrary.load_file(LIB)
	var conv := OUIConversation.new(lib, OUIEditorTools.specs())
	var messages := conv.begin("make a tuning panel for the selected node", tools.get_selection())
	var rt := OUIRuntime.new(lib)
	rt.tools = tools.tool_map()
	var host := VBoxContainer.new()
	root.add_child(host)
	var rec := OUIReconciler.new()
	root.add_child(rec)
	rec.bind(rt, host)
	var llm := OUIProviders.make_client(OUIProviders.DEFAULT_ID)
	llm.record = true
	var state := {"done": false, "failed": "", "output": "", "t0": Time.get_ticks_msec()}
	llm.delta.connect(func(text: String) -> void:
		if m["ttft_ms"] < 0:
			m["ttft_ms"] = Time.get_ticks_msec() - state["t0"]
		state["output"] += text
		rt.push_chunk(text, false))
	llm.finished.connect(func(_t: String) -> void:
		rt.push_chunk("", true)
		state["done"] = true)
	llm.failed.connect(func(msg: String) -> void: state["failed"] = msg)
	var first_card: Array = []
	llm.start(messages)
	while not state["done"] and state["failed"] == "" and Time.get_ticks_msec() - state["t0"] < TIMEOUT_MS:
		llm.poll()
		await process_frame
		var now: int = Time.get_ticks_msec() - state["t0"]
		if m["first_control_ms"] < 0 and _widgets(host) > 0:
			m["first_control_ms"] = now
		if first_card.is_empty():
			var cards := _find_all(host, "PanelContainer")
			if not cards.is_empty():
				first_card = [cards[0], cards[0].get_instance_id()]
	m["total_ms"] = Time.get_ticks_msec() - state["t0"]
	m["api_error"] = state["failed"]
	_check(state["failed"] == "", "no API error: " + String(state["failed"]), m)
	await _frames(6)
	m["chunks"] = llm.recording.size()
	m["reconciles"] = rec.reconcile_count
	m["identity_kept"] = not first_card.is_empty() and is_instance_valid(first_card[0]) and first_card[0].get_instance_id() == first_card[1]
	m["errors"] = rt.get_errors(rec.last_errors)
	_check(_widgets(host) > 3, "controls were rendered", m)
	var sliders := _find_all(host, "Slider")
	var program_errors: Array = m["errors"]
	# Edit every slider and number field, then press the Apply-like buttons until the node changes
	# through set_node_property.
	var before := _snapshot(player)
	for s in sliders:
		(s as Slider).value = s.min_value + (s.max_value - s.min_value) * 0.75
		s.value_changed.emit(s.value)
	for le in _find_all(host, "LineEdit"):
		var e := le as LineEdit
		if e.editable and (e.text == "" or e.text.is_valid_float()):
			e.text = "25"
			e.text_changed.emit(e.text)
	await _frames(3)
	var apply := _buttons_like(host, "apply|set|save|update|confirm")
	var used := ""
	for b in apply:
		(b as Button).pressed.emit()
		await _frames(6)
		if _snapshot(player) != before:
			used = (b as Button).text
			break
	var after := _snapshot(player)
	if state["failed"] == "" and program_errors.is_empty() and before != after:
		_save_sample("node_tuning", llm.recording, state["output"])
	else:
		print("  (node_tuning sample not saved: errors or the Apply button did not write)")
		print(String(state["output"]).left(3500))
	var late_errors := rt.get_errors(rec.last_errors)
	m["interaction"] = "edit fields + %s: node %s" % [("'%s'" % used) if used != "" else ("%d apply buttons" % apply.size()), "changed" if before != after else "unchanged"]
	if not late_errors.is_empty():
		m["interaction"] += "; errors after: " + str(late_errors).left(300)
		m["errors"] = late_errors
	_results.append(m)
	_print_result(m)
	rec.unbind()
	rt.dispose()
	host.queue_free()
	rec.queue_free()
	scene.queue_free()
	await _frames(2)


func _snapshot(n: Node2D) -> String:
	return "%s|%s|%s|%s|%s" % [n.position, n.rotation, n.scale, n.visible, n.modulate]


func _print_result(m: Dictionary) -> void:
	print("LIVE_RESULT ", JSON.stringify(m))
