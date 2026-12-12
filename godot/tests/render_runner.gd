## Headless checks for the reconciler.
##
##   godot --headless --path godot --script res://tests/render_runner.gd
##
## Streams a program in small chunks into a real Control tree and asserts: node
## identity survives later chunks, the final structure, two-way state wiring,
## action dispatch, and at most one reconcile per frame.
extends SceneTree

const LIB_PATH := "res://addons/openui/libraries/openui-godot.library.json"
const PROGRAM := """$name = "Ranger"
$speed = [50]
root = Stack([title, panel, readout])
title = TextContent("Tuning", "large-heavy")
panel = Card([CardHeader("Movement", "live"), form])
form = Form("tune", Buttons([save]), [FormControl("Name", Input("name", "Name", "text", null, $name)), FormControl("Speed", Slider("speed", "continuous", 0, 100, 1, [50], "Speed", null, $speed)), FormControl("Mode", Select("mode", [SelectItem("a", "Alpha"), SelectItem("b", "Beta")], "Pick"))])
save = Button("Apply", Action([@ToAssistant("Applied")]), "primary")
readout = Callout("info", "Now", "Speed " + $speed[0] + " for " + $name)
"""

var _passed := 0
var _failed := 0
var _events: Array = []


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL ", what)


func _init() -> void:
	_run.call_deferred()


func _find(root: Node, cls: String) -> Array:
	var out: Array = []
	for c in root.get_children():
		if c.is_class(cls):
			out.append(c)
		out.append_array(_find(c, cls))
	return out


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var lib := OUILibrary.load_file(LIB_PATH)
	_check(lib.components.size() > 30 and lib.is_bindable("Input", "value") and lib.is_bindable("Slider", "value"), "library parses with bindings")
	var rt := OUIRuntime.new(lib)
	rt.host_event.connect(func(e: Dictionary) -> void: _events.append(e))
	var host := VBoxContainer.new()
	root.add_child(host)
	var rec := OUIReconciler.new()
	root.add_child(rec)
	rec.bind(rt, host)

	# Stream in chunks, one chunk per frame.
	var frames := 0
	var early: Dictionary = {}  # name -> instance id captured as soon as the node exists
	var pos := 0
	var chunk_len := 23
	while pos < PROGRAM.length():
		rt.push_chunk(PROGRAM.substr(pos, chunk_len), pos + chunk_len >= PROGRAM.length())
		pos += chunk_len
		await process_frame
		frames += 1
		for cls in ["PanelContainer", "HSlider", "LineEdit", "Button"]:
			var found := _find(host, cls)
			if not found.is_empty() and not early.has(cls):
				early[cls] = [found[0].get_instance_id(), found[0]]
	await _frames(2)
	frames += 2

	_check(rec.reconcile_count <= frames + 1, "reconcile count %d <= frames %d" % [rec.reconcile_count, frames])
	_check(rec.reconcile_count > 3, "several reconciles happened while streaming")
	for cls in early:
		var found := _find(host, cls)
		_check(not found.is_empty() and found[0].get_instance_id() == early[cls][0] and is_instance_valid(early[cls][1]), "identity kept: " + cls)
	_check(early.size() == 4, "all early controls appeared during streaming (%d)" % early.size())

	# Structure
	var labels := _find(host, "Label")
	var texts: Array = labels.map(func(l: Label) -> String: return l.text)
	_check("Tuning" in texts and "Movement" in texts and "Name" in texts, "labels rendered %s" % [texts])
	_check(_find(host, "Slider").size() == 1 and _find(host, "OptionButton").size() == 1, "slider and select present")
	_check((_find(host, "OptionButton")[0] as OptionButton).item_count == 3, "select has placeholder + 2 items")
	_check(host.get_child_count() == 1 and host.get_child(0) is Container, "single root under host")
	_check(rt.get_errors(rec.last_errors).is_empty(), "no errors: %s" % [rt.get_errors(rec.last_errors)])

	# Typing into the LineEdit updates runtime state and re-renders dependants.
	var le: LineEdit = _find(host, "LineEdit")[0]
	var le_id := le.get_instance_id()
	le.grab_focus()
	le.text = "Mage"
	le.caret_column = 4
	le.text_changed.emit("Mage")
	await _frames(2)
	_check(rt.store.get_value("$name") == "Mage", "typing writes the bound $name")
	_check(le.text == "Mage" and le.caret_column == 4, "caret and text preserved while typing")
	var callout_texts: Array = _find(host, "Label").map(func(l: Label) -> String: return l.text)
	_check("Speed 50 for Mage" in callout_texts, "dependent expression re-rendered: %s" % [callout_texts])
	_check(_find(host, "LineEdit")[0].get_instance_id() == le_id, "LineEdit survived the edit")

	# Slider writes an array into the binding.
	var sl: HSlider = _find(host, "HSlider")[0]
	sl.value = 72.0
	await _frames(2)
	var sv: Variant = rt.store.get_value("$speed")
	_check(typeof(sv) == TYPE_ARRAY and sv[0] == 72.0, "slider writes [72] to $speed, got %s" % [sv])

	# Select writes a form field
	var ob: OptionButton = _find(host, "OptionButton")[0]
	ob.select(2)
	ob.item_selected.emit(2)
	await _frames(1)
	_check(rt.get_field_value("tune", "mode") == "b", "select writes form field mode")

	# Button dispatches the action.
	var btn: Button = _find(host, "Button").filter(func(b: Node) -> bool: return b.get_parent() is BoxContainer and not b is OptionButton)[0]
	btn.pressed.emit()
	await _frames(1)
	_check(_events.size() == 1 and _events[0]["type"] == "continue_conversation" and _events[0]["humanFriendlyMessage"] == "Applied", "button dispatches ToAssistant: %s" % [_events])
	_check(_events.size() == 1 and _events[0]["formName"] == "tune" and _events[0]["formState"]["tune"]["mode"]["value"] == "b", "event carries form state")

	# Removing content frees nodes without rebuilding the rest.
	var panel_before: Control = _find(host, "PanelContainer")[0]
	rt.set_source("root = Stack([TextContent(\"only\")])", false)
	await _frames(2)
	_check(_find(host, "Button").is_empty() and _find(host, "PanelContainer").is_empty(), "removed nodes are gone")
	await _frames(1)
	_check(not is_instance_valid(panel_before), "removed Controls are freed")
	_check(_find(host, "Label").size() == 1 and (_find(host, "Label")[0] as Label).text == "only", "new content rendered")

	# Unknown component and malformed input never crash.
	rt.set_source("root = Stack([Mystery(1), TextContent(\"ok\")", false)
	await _frames(2)
	_check(_find(host, "Label").size() >= 1, "survives unknown/partial source")

	# BBCode in model text stays plain text.
	rt.set_source("root = Stack([TextContent(\"[b]x[/b] [url=evil]y[/url]\")])", false)
	await _frames(2)
	_check((_find(host, "Label")[0] as Label).text == "[b]x[/b] [url=evil]y[/url]" and _find(host, "RichTextLabel").is_empty(), "model text is not BBCode")

	# Every shipped sample streams cleanly with the default theme.
	host.theme = OUITheme.make()
	for sample in ["tuning_panel", "shop", "dashboard"]:
		var text := FileAccess.get_file_as_string("res://addons/openui/samples/%s.oui" % sample)
		var rt2 := OUIRuntime.new(lib)
		rec.bind(rt2, host)
		var p := 0
		while p < text.length():
			rt2.push_chunk(text.substr(p, 17), p + 17 >= text.length())
			p += 17
			await process_frame
		await _frames(2)
		var errs := rt2.get_errors(rec.last_errors)
		_check(errs.is_empty(), "sample %s has no errors: %s" % [sample, errs])
		_check(_find(host, "Control").size() > 8, "sample %s rendered controls" % sample)
		rt2.dispose()

	rec.unbind()
	rt.dispose()
	print("render %d/%d" % [_passed, _passed + _failed])
	quit(0 if _failed == 0 else 1)
