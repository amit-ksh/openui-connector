## Headless checks for OpenUISurface and the shop demo.
##
##   godot --headless --path godot --script res://tests/surface_runner.gd
##
## Covers: render_source, tool-backed queries, the offline stream (node identity while it
## streams, no errors), the shop's buy_item mutation through a real Button press, custom
## actions and host events, focus after the stream, and edit-merge follow-ups that keep state.
extends SceneTree

var _passed := 0
var _failed := 0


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


## Wait until `cond` is true (at most `max_frames` frames).
func _until(cond: Callable, max_frames := 600) -> bool:
	var i := 0
	while not cond.call() and i < max_frames:
		await process_frame
		i += 1
	return cond.call()


func _find_all(node: Node, cls: String, out: Array = []) -> Array:
	for c in node.get_children():
		if c.is_class(cls):
			out.append(c)
		_find_all(c, cls, out)
	return out


func _buttons(node: Node, text: String) -> Array:
	return _find_all(node, "Button").filter(func(b: Button) -> bool: return b.text == text)


func _label_with(node: Node, needle: String) -> bool:
	for l in _find_all(node, "Label"):
		if (l as Label).text.contains(needle):
			return true
	return false


func _run() -> void:
	await _test_basic()
	await _test_shop()
	await _test_edit_merge()
	print("surface %d/%d" % [_passed, _passed + _failed])
	quit(0 if _failed == 0 else 1)


func _test_basic() -> void:
	var surface := OpenUISurface.new()
	surface.size = Vector2(500, 400)
	var calls: Array = []
	surface.register_tool("get_motd", func(args: Dictionary) -> Variant:
		calls.append(args)
		return {"text": "Hello traveller"}, {"description": "Message of the day"})
	var events: Array = []
	surface.host_event.connect(func(e: Dictionary) -> void: events.append(e))
	var tool_log: Array = []
	surface.tool_called.connect(func(n: String, _a: Dictionary, _r: int) -> void: tool_log.append(n))
	root.add_child(surface)
	_check(surface.theme != null, "default theme applied when no ancestor theme")
	surface.render_source("""root = Stack([TextContent(motd.text), Input("name", "Name", "text", null, $name), Button("Go", Action([@ToAssistant("go")]), "primary")])
motd = Query("get_motd", {}, {text: "loading"})
$name = "Ann"
""")
	await _frames(3)
	_check(not calls.is_empty() and tool_log.has("get_motd"), "registered tool called by Query")
	_check(_label_with(surface, "Hello traveller"), "query result rendered")
	var focus := root.get_viewport().gui_get_focus_owner()
	_check(focus != null and surface.is_ancestor_of(focus), "focus lands on an interactive control")
	(_buttons(surface, "Go")[0] as Button).pressed.emit()
	await _frames(2)
	_check(events.size() == 1 and events[0]["type"] == "continue_conversation" and events[0]["humanFriendlyMessage"] == "go", "host_event emitted")
	_check(surface.get_errors().is_empty(), "no errors")
	_check(surface.system_prompt().contains("get_motd") and surface.system_prompt().contains("Message of the day"), "tools listed in system prompt")
	surface.clear()
	await _frames(2)
	_check(_find_all(surface, "Button").is_empty(), "clear removes the controls")
	surface.free()

	# Not generating without key and offline stream: fails with a signal, not a crash.
	var s2 := OpenUISurface.new()
	root.add_child(s2)
	var failures: Array = []
	s2.generation_failed.connect(func(m: String) -> void: failures.append(m))
	if OS.get_environment("OPENUI_API_KEY") == "":
		s2.generate("hi")
		_check(failures.size() == 1, "generate without key or offline stream fails cleanly")
	s2.free()


func _test_shop() -> void:
	var shop: Control = load("res://demo/shop/shop.tscn").instantiate()
	root.add_child(shop)
	await _frames(2)
	var surface: OpenUISurface = shop.get_node("ShopPanel/Column/Surface")
	surface.offline_speed = 8.0
	var finished := []
	var started := []
	var events: Array = []
	surface.generation_finished.connect(func(s: String) -> void: finished.append(s))
	surface.generation_started.connect(func(p: String) -> void: started.append(p))
	surface.host_event.connect(func(e: Dictionary) -> void: events.append(e))
	var talk: Button = shop.get_node("TalkButton")
	_check(root.get_viewport().gui_get_focus_owner() == talk, "game starts with Talk focused (keyboard/gamepad)")
	talk.pressed.emit()
	_check(started == ["Show the shop for a level 7 ranger"], "talk calls generate with the prompt")

	# Node identity while streaming: remember the first card as soon as it exists.
	var first_card: Array = []
	var ok := await _until(func() -> bool:
		if first_card.is_empty():
			var cards := _find_all(surface, "PanelContainer")
			if not cards.is_empty():
				first_card.append(cards[0])
				first_card.append(cards[0].get_instance_id())
		return not finished.is_empty())
	_check(ok, "offline stream plays to completion")
	await _frames(4)
	_check(not first_card.is_empty() and is_instance_valid(first_card[0]) and first_card[0].get_instance_id() == first_card[1], "node identity preserved during streaming")
	_check(surface.get_errors().is_empty(), "shop program has no errors: " + str(surface.get_errors()))
	var buys := _buttons(surface, "Buy")
	_check(buys.size() == 4 and _buttons(surface, "Sold out").size() == 1, "one Buy button per in-stock item")
	var focus := root.get_viewport().gui_get_focus_owner()
	_check(focus != null and surface.is_ancestor_of(focus) and focus is Button, "focus on first interactive control after the stream")
	_check(_label_with(surface, "Yew Longbow") and _label_with(surface, "250g"), "inventory and gold rendered from tools")

	# Buying: longbow (180g) from 250 gold.
	(buys[0] as Button).pressed.emit()
	await _frames(4)
	_check(shop.gold == 70, "buy_item updated game gold (%d)" % shop.gold)
	_check(shop.get_node("Hud/GoldLabel").text == "Gold: 70", "HUD shows the new gold")
	_check(_label_with(surface, "70g"), "shop UI gold refreshed by query")
	_check(_label_with(surface, "Sold: Yew Longbow for 180g."), "mutation result shown")
	_check(_buttons(surface, "Sold out").size() == 2, "stock refreshed (longbow sold out)")
	# Arrows (25g) still affordable; then the cloak (90g) is not.
	(_buttons(surface, "Buy")[0] as Button).pressed.emit()
	await _frames(4)
	_check(shop.gold == 45, "second purchase works (arrows)")
	var cloak := _buttons(surface, "Buy")[1] as Button  # arrows, cloak, potion
	cloak.pressed.emit()
	await _frames(4)
	_check(shop.gold == 45, "failed purchase leaves gold unchanged")
	_check(_label_with(surface, "Not enough gold"), "ToolError message shown")

	# Custom action + host event.
	(_buttons(surface, "Haggle")[0] as Button).pressed.emit()
	await _frames(2)
	_check(events.any(func(e: Dictionary) -> bool: return e["type"] == "Haggle"), "custom @Haggle action raised host_event")
	_check(shop.get_node("Bubble").text.contains("Not a copper less"), "custom action handler ran")

	# Leaving returns focus to Talk; talking again keeps the UI (no second generation).
	shop.get_node("ShopPanel/Column/Bar/CloseButton").pressed.emit()
	_check(root.get_viewport().gui_get_focus_owner() == talk, "closing returns focus to Talk")
	talk.pressed.emit()
	_check(started.size() == 1, "reopening does not regenerate")
	shop.free()
	await _frames(2)


## Follow-up generate edits the existing UI and keeps its state and nodes.
func _test_edit_merge() -> void:
	var surface := OpenUISurface.new()
	surface.size = Vector2(500, 400)
	var seen: Array = []
	var replies: Array = [
		"root = Stack([title, Input(\"name\", \"Name\", \"text\", null, $name)])\ntitle = TextContent(\"One\")\n$name = \"\"\n",
		"title = TextContent(\"Two\")\n",
	]
	surface.transport_factory = func(messages: Array) -> OUITransport:
		seen.append(messages)
		var r := OUIReplayClient.new()
		var events: Array = []
		var text: String = replies[seen.size() - 1]
		for i in range(0, text.length(), 5):
			events.append({"t": i, "text": text.substr(i, 5)})
		r.load_events(events)
		r.speed = 0.0
		return r
	root.add_child(surface)
	var done := []
	surface.generation_finished.connect(func(s: String) -> void: done.append(s))
	surface.generate("make a form")
	await _until(func() -> bool: return done.size() == 1)
	await _frames(3)
	_check(_label_with(surface, "One"), "factory transport rendered")
	var line := _find_all(surface, "LineEdit")[0] as LineEdit
	line.text = "Zed"
	line.text_changed.emit("Zed")
	await _frames(2)
	var line_id := line.get_instance_id()
	surface.generate("rename the title")
	await _until(func() -> bool: return done.size() == 2)
	await _frames(3)
	_check(_label_with(surface, "Two") and not _label_with(surface, "One"), "edit patch changed the title")
	var line2 := _find_all(surface, "LineEdit")[0] as LineEdit
	_check(line2.get_instance_id() == line_id and line2.text == "Zed", "state and node kept across edit-merge")
	_check(String(seen[0][0]["content"]) != String(seen[1][0]["content"]), "follow-up uses the edit-mode system prompt")
	_check(seen[1].size() == 4 and seen[1][2]["role"] == "assistant" and String(seen[1][2]["content"]).contains("title = TextContent(\"One\")"), "history carries the previous program")
	surface.free()
