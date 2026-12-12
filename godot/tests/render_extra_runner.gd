## Headless checks for the optional components (Steps, Carousel, Modal, DatePicker, Icon,
## IconButton, charts, ImageGallery, CodeBlock, MarkDownRenderer), Markdown safety, chart
## animation and Stack justify.
##
##   godot --headless --path godot --script res://tests/render_extra_runner.gd
extends SceneTree

const LIB_PATH := "res://addons/openui/libraries/openui-godot.library.json"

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


func _find(node: Node, cls: String) -> Array:
	var out: Array = []
	for c in node.get_children():
		if c.is_class(cls):
			out.append(c)
		out.append_array(_find(c, cls))
	return out


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _button(host: Node, text: String) -> Button:
	for b in _find(host, "Button"):
		if (b as Button).text == text:
			return b
	return null


## Stream `text` in 13-character chunks, one per frame.
func _stream(rt: OUIRuntime, text: String, probe: Callable = Callable()) -> void:
	var pos := 0
	while pos < text.length():
		rt.push_chunk(text.substr(pos, 13), pos + 13 >= text.length())
		pos += 13
		await process_frame
		if probe.is_valid():
			probe.call()
	await _frames(2)


func _run() -> void:
	OUIChartView.default_animate = false
	var lib := OUILibrary.load_file(LIB_PATH)
	for n in ["Steps", "Carousel", "Modal", "DatePicker", "Icon", "IconButton", "AreaChart", "HorizontalBarChart", "RadarChart", "ImageGallery", "CodeBlock", "MarkDownRenderer"]:
		_check(lib.components.has(n), "library has " + n)
	_check(lib.is_bindable("Modal", "open") and lib.is_bindable("DatePicker", "value"), "Modal.open and DatePicker.value are bindings")

	var host := VBoxContainer.new()
	root.add_child(host)
	host.theme = OUITheme.make()
	var rec := OUIReconciler.new()
	root.add_child(rec)

	# The showcase sample streams without errors, and Controls keep their identity.
	var text := FileAccess.get_file_as_string("res://addons/openui/samples/showcase.oui")
	var rt := OUIRuntime.new(lib)
	rt.host_event.connect(func(e: Dictionary) -> void: _events.append(e))
	rec.bind(rt, host)
	var early := {}
	await _stream(rt, text, func() -> void:
		for cls in ["TabContainer", "RichTextLabel", "CodeEdit"]:
			var f := _find(host, cls)
			if not f.is_empty() and not early.has(cls):
				early[cls] = f[0])
	_check(rt.get_errors(rec.last_errors).is_empty(), "showcase has no errors: %s" % [rt.get_errors(rec.last_errors)])
	for cls in early:
		var f := _find(host, cls)
		_check(not f.is_empty() and f[0] == early[cls], "identity kept across chunks: " + cls)
	_check(early.size() == 3, "showcase pieces appeared while streaming (%d)" % early.size())
	var tabs: TabContainer = _find(host, "TabContainer")[0]
	_check(tabs.get_tab_count() == 4, "four tabs")

	# Steps: numbered rows
	var step_labels: Array = []
	for l in _find(host, "Label"):
		if (l as Label).theme_type_variation == &"OUITagInfo":
			step_labels.append((l as Label).text)
	_check(step_labels.slice(0, 3) == ["1", "2", "3"], "steps numbered %s" % [step_labels])

	# Carousel: paging
	var next := _button(host, ">")
	var prev := _button(host, "<")
	var pages: Container = next.get_parent().get_child(1)
	_check(pages.get_child_count() == 3 and pages.get_child(0).visible and not pages.get_child(1).visible, "carousel shows page 1")
	_check(prev.disabled and not next.disabled, "prev disabled on first page")
	next.pressed.emit()
	_check(not pages.get_child(0).visible and pages.get_child(1).visible, "next shows page 2")
	await _frames(2)
	_check(pages.get_child(1).visible, "page survives reconcile")
	next.pressed.emit()
	_check(next.disabled, "next disabled on last page")

	# DatePicker: binding and validation
	tabs.current_tab = 3
	var edits: Array = _find(host, "LineEdit")
	_check(edits.size() == 3, "single + range date fields (%d)" % edits.size())
	var le: LineEdit = edits[0]
	le.text = "2026-02-30"
	le.text_changed.emit(le.text)
	await _frames(1)
	_check(rt.store.get_value("$when") == null and le.modulate != Color.WHITE, "impossible date is not stored")
	le.text = "2026-02-28"
	le.text_changed.emit(le.text)
	await _frames(2)
	_check(rt.store.get_value("$when") == "2026-02-28T00:00:00.000Z", "DatePicker writes ISO date: %s" % [rt.store.get_value("$when")])
	_check(le.text == "2026-02-28" and le.modulate == Color.WHITE, "text kept after reconcile")
	var picked: Array = _find(host, "Label").filter(func(l: Label) -> bool: return l.text.begins_with("Picked: "))
	_check(not picked.is_empty() and picked[0].text == "Picked: 2026-02-28T00:00:00.000Z", "dependent text updated")
	var r2: LineEdit = edits[2]
	r2.text = "2026-03-01"
	r2.text_changed.emit(r2.text)
	await _frames(1)
	var rv: Variant = rt.store.get_value("$range")
	_check(typeof(rv) == TYPE_DICTIONARY and rv["to"] == "2026-03-01T00:00:00.000Z" and rv["from"] == null, "range writes {from, to}: %s" % [rv])
	_check(OUIExtraComponents.DatePicker.parse("2024-02-29") != {} and OUIExtraComponents.DatePicker.parse("2023-02-29") == {}, "leap years")

	# Modal: open binding both ways
	var modal_holder: Control = null
	for c in _find(host, "Control"):
		if c.get_meta(OUIRenderCtx.TYPE, "") == "Modal":
			modal_holder = c
	var overlay: Control = modal_holder.get_child(0)
	_check(not overlay.visible, "modal closed by default")
	_button(host, "Open dialog").pressed.emit()
	await _frames(2)
	_check(rt.store.get_value("$open") == true and overlay.visible, "button opens the modal through $open")
	_check(_find(overlay, "Label").any(func(l: Label) -> bool: return l.text == "Confirm booking"), "modal title")
	var close := _button(overlay, "×")
	close.pressed.emit()
	await _frames(2)
	_check(rt.store.get_value("$open") == false and not overlay.visible, "close button writes false into $open")
	rt.store.set_value("$open", true)
	await _frames(2)
	_check(overlay.visible, "setting $open true shows the modal")
	_button(overlay, "Cancel").pressed.emit()
	await _frames(2)
	_check(not overlay.visible and rt.store.get_value("$open") == false, "Cancel action closes it")

	# IconButton fires its action
	_events.clear()
	var ib: Button = null
	for b in _find(host, "Button"):
		if (b as Button).tooltip_text == "Settings":
			ib = b
	_check(ib != null and ib.get_child(0) is OUIIconView and (ib.get_child(0) as OUIIconView).icon_name == "settings", "IconButton carries its icon")
	ib.pressed.emit()
	await _frames(1)
	_check(_events.size() == 1 and _events[0]["humanFriendlyMessage"] == "Open settings", "IconButton dispatches its action")

	# Charts exist and carry data
	var charts: Array = _find(host, "Control").filter(func(c: Control) -> bool: return c is OUIChartView)
	var kinds := charts.map(func(c: OUIChartView) -> int: return c.kind)
	_check(kinds == [OUIChartView.Kind.AREA, OUIChartView.Kind.HBAR, OUIChartView.Kind.RADAR], "area, horizontal bar, radar charts %s" % [kinds])
	_check((charts[0] as OUIChartView).curve == "natural" and (charts[0] as OUIChartView).series.size() == 2, "area chart data and curve")
	for c in charts:
		c.size = Vector2(400, 220)
		var tip: String = ""
		match (c as OUIChartView).kind:
			OUIChartView.Kind.AREA:
				tip = c.tooltip_at(Vector2(c.PAD_LEFT + 5.0, 100.0))
			OUIChartView.Kind.HBAR:
				tip = c.tooltip_at(Vector2(c._plot_rect().position.x + 5.0, c._plot_rect().position.y + 10.0))
			_:
				var g: Dictionary = c._radar_geometry()
				tip = c.tooltip_at(c._radar_point(g, 0, 5, 70.0, c._top()))
		_check(tip != "" and ":" in tip, "tooltip for kind %d: '%s'" % [c.kind, tip])

	# Content pieces
	var rtl: RichTextLabel = _find(host, "RichTextLabel").filter(func(r: RichTextLabel) -> bool: return r.get_parsed_text().contains("bold"))[0]
	_check(rtl.get_parsed_text().contains("A bold claim") and rtl.get_parsed_text().contains("first item"), "markdown rendered: %s" % rtl.get_parsed_text().substr(0, 40))
	var code: CodeEdit = _find(host, "CodeEdit")[0]
	_check(not code.editable and code.text.begins_with("func _ready()"), "code block read-only")
	_check(_find(host, "TextureRect").size() >= 2, "image gallery cells")
	var icon_tags := _find(host, "Control").filter(func(c: Control) -> bool: return c is OUIIconView and c.icon_name == "circle-check")
	_check(not icon_tags.is_empty() and icon_tags[0].visible, "Tag icon slot draws an Icon")
	_check(OUIIconView.canonical("check-circle") == "circle-check" and OUIIconView.canonical("nope") == "", "icon aliases and fallback")

	rec.unbind()
	rt.dispose()

	_test_markdown()
	await _test_injection(lib, rec, host)
	await _test_animation()
	await _test_justify(lib, rec, host)
	await _test_label_fit(lib, rec, host)
	await _test_short_label(lib, rec, host)
	await _test_align_fit(lib, rec, host)

	print("render extra %d/%d" % [_passed, _passed + _failed])
	quit(0 if _failed == 0 else 1)


func _test_markdown() -> void:
	var evil := "[url=https://evil]click[/url] [img]res://icon.svg[/img] [color=red]x[/color] [lb] [/b]"
	var cases := [evil, "# " + evil, "- " + evil, "**" + evil + "**", "`" + evil + "`", "```\n" + evil + "\n```", "> " + evil, "1. " + evil, "*[b]*", "[font_size=99]"]
	var allowed := RegEx.create_from_string("^\\[(/?(b|i|code|font_size)|font_size=\\d+|lb|rb)\\]$")
	var ok := true
	var bad := ""
	for md in cases:
		var bb := OUIMarkdown.to_bbcode(md)
		for m in RegEx.create_from_string("\\[[^\\]]*\\]").search_all(bb):
			if allowed.search(m.get_string()) == null:
				ok = false
				bad = m.get_string() + " in " + bb
	_check(ok, "markdown emits only whitelisted tags " + bad)
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.text = OUIMarkdown.to_bbcode(evil)
	_check(r.get_parsed_text() == evil, "injected BBCode shows as literal text: '%s'" % r.get_parsed_text())
	r.free()
	_check(OUIMarkdown.to_bbcode("## Hi") == "[font_size=22][b]Hi[/b][/font_size]", "heading")
	_check(OUIMarkdown.to_bbcode("a **b** *c* `d`") == "a [b]b[/b] [i]c[/i] [code]d[/code]", "inline styles: " + OUIMarkdown.to_bbcode("a **b** *c* `d`"))
	_check(OUIMarkdown.to_bbcode("- x\n1. y") == "• x\n1. y", "lists")
	_check(OUIMarkdown.to_bbcode("**open *x") == "**open *x", "unclosed markers stay literal: " + OUIMarkdown.to_bbcode("**open *x"))
	_check(OUIMarkdown.to_bbcode("```\ncode") == "[code]\ncode\n[/code]", "unterminated fence is closed")


func _test_injection(lib: OUILibrary, rec: OUIReconciler, host: Control) -> void:
	var rt := OUIRuntime.new(lib)
	rec.bind(rt, host)
	rt.set_source("root = Stack([MarkDownRenderer(\"[url=x]a[/url] [img]res://z.png[/img]\"), Steps([StepsItem(\"[b]t[/b]\", \"[url=y]d[/url]\")])])", true)
	await _frames(2)
	for r in _find(host, "RichTextLabel"):
		_check(not (r as RichTextLabel).text.contains("[url") and not (r as RichTextLabel).text.contains("[img"), "component text has no url/img tags: " + (r as RichTextLabel).text)
	_check(_find(host, "RichTextLabel").size() == 2, "markdown and step details are RichTextLabels")
	rec.unbind()
	rt.dispose()


func _test_animation() -> void:
	var c := OUIChartView.new()
	c.animate = true
	c.size = Vector2(300, 200)
	root.add_child(c)
	c.set_process(false)
	var a := PackedFloat64Array([10.0, 20.0])
	c.set_data(PackedStringArray(["a", "b"]), [{"name": "s", "values": a}])
	_check(c.is_animating() and c.shown_values(0) == PackedFloat64Array([0.0, 0.0]), "first appearance grows from zero")
	c.advance(0.15)
	var mid := c.shown_values(0)[1]
	_check(mid > 0.0 and mid < 20.0, "mid-tween value %f" % mid)
	c.advance(1.0)
	_check(not c.is_animating() and c.shown_values(0) == a, "tween ends on the target")
	c.set_data(PackedStringArray(["a", "b"]), [{"name": "s", "values": PackedFloat64Array([30.0, 20.0])}])
	_check(c.shown_values(0)[0] == 10.0 and c.is_animating(), "update starts from the previous values")
	c.advance(0.1)
	_check(c.shown_values(0)[0] > 10.0 and c.shown_values(0)[0] < 30.0, "update tweens between old and new")
	c.advance(1.0)
	c.animate = false
	c.set_data(PackedStringArray(["a", "b"]), [{"name": "s", "values": PackedFloat64Array([1.0, 2.0])}])
	_check(not c.is_animating() and c.shown_values(0) == PackedFloat64Array([1.0, 2.0]), "animate=false applies instantly")
	c.queue_free()


func _test_justify(lib: OUILibrary, rec: OUIReconciler, host: Control) -> void:
	var rt := OUIRuntime.new(lib)
	host.custom_minimum_size = Vector2(300, 0)
	host.size = Vector2(300, 100)
	rec.bind(rt, host)
	rt.set_source("root = Stack([TextContent(\"a\"), TextContent(\"b\"), TextContent(\"c\")], \"row\", \"none\", \"start\", \"between\")", true)
	await _frames(3)
	var box := host.get_child(0)
	_check(box is OUIJustifyBox, "justify between uses OUIJustifyBox")
	box.size = Vector2(300, 30)
	await _frames(2)
	var kids := box.get_children()
	_check(kids[0].position.x == 0.0 and absf(kids[2].position.x + kids[2].size.x - 300.0) < 1.0, "between pins first and last to the edges")
	rt.set_source("root = Stack([TextContent(\"a\")], \"row\", \"none\", \"start\", \"center\")", true)
	await _frames(3)
	_check(host.get_child(0) is BoxContainer, "center falls back to BoxContainer")
	rec.unbind()
	rt.dispose()


func _test_label_fit(lib: OUILibrary, rec: OUIReconciler, host: Control) -> void:
	# A wrapping label never gets narrower than its longest word, even in a 20 px container.
	var holder := HBoxContainer.new()
	holder.custom_minimum_size = Vector2(20, 0)
	root.add_child(holder)
	var l := OUIContentComponents.new_label()
	holder.add_child(l)
	OUIRenderCtx.set_text(l, "Longbow of leaves")
	await _frames(2)
	var want := l.get_theme_font("font").get_string_size("Longbow", HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
	_check(l.custom_minimum_size.x >= want and l.get_combined_minimum_size().x >= want, "wrapping label keeps the width of its longest word")
	OUIRenderCtx.set_text(l, "Supercalifragilisticexpialidocious_and_even_longer_than_any_sane_token_to_wrap_ok_forever")
	_check(l.custom_minimum_size.x <= OUIRenderCtx.MAX_WORD_MIN_WIDTH, "one huge token is capped")
	holder.queue_free()

	# A wrap=true row of 3 cards in a 600 px container flows onto a second line.
	var rt := OUIRuntime.new(lib)
	host.custom_minimum_size = Vector2(600, 0)
	host.size = Vector2(600, 100)
	rec.bind(rt, host)
	var card := 'Card([CardHeader("Yew Longbow", "180g"), TextContent("Pulls true at 80 paces. Ranger favourite."), TextContent("Magnificent_Yew_Longbow_Quiver")])'
	rt.set_source("root = Stack([%s, %s, %s], \"row\", \"m\", \"stretch\", \"start\", true)" % [card, card, card], true)
	await _frames(4)
	var flow: Control = host.get_child(0)
	_check(flow is HFlowContainer, "wrap=true row is a flow container")
	flow.size = Vector2(600, 100)
	await _frames(3)
	var ys := {}
	for c in flow.get_children():
		ys[snappedf(c.position.y, 1.0)] = true
	_check(ys.size() >= 2, "a wrap row of 3 cards flows onto a second line (rows: %d)" % ys.size())
	rec.unbind()
	rt.dispose()


func _test_short_label(lib: OUILibrary, rec: OUIReconciler, host: Control) -> void:
	# Short text stays on one line: "Gold in purse" in a justify-between row of a 320 px card.
	var rt := OUIRuntime.new(lib)
	host.custom_minimum_size = Vector2(320, 0)
	host.size = Vector2(320, 100)
	rec.bind(rt, host)
	rt.set_source("root = Stack([TextContent(\"Gold in purse\"), Button(\"Refresh\")], \"row\", \"m\", \"center\", \"between\")", true)
	await _frames(4)
	var labels := _find(host, "Label")
	var l: Label = null
	for x in labels:
		if (x as Label).text == "Gold in purse":
			l = x
	_check(l != null, "short label rendered")
	if l != null:
		var one_line := l.get_theme_font("font").get_string_size("Gold in purse", HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
		_check(l.custom_minimum_size.x >= one_line - 1.0, "short label keeps its one-line width in a justify-between row")
	rec.unbind()
	rt.dispose()


func _test_align_fit(lib: OUILibrary, rec: OUIReconciler, host: Control) -> void:
	# Column + align start: text fits its content up to the available width (CSS fit-content);
	# atomic widgets still shrink; align center carries centering in the text.
	var rt := OUIRuntime.new(lib)
	host.custom_minimum_size = Vector2(320, 0)
	host.size = Vector2(320, 100)
	rec.bind(rt, host)
	rt.set_source("root = Card([CardHeader(\"The Ranger's Outfitter\", \"Level 7\"), Button(\"Buy\")], \"card\", \"column\", \"s\", \"start\")", true)
	await _frames(4)
	var card: Control = host.get_child(0)
	card.size = Vector2(320, 100)
	await _frames(3)
	var title: Label = null
	for x in _find(host, "Label"):
		if (x as Label).text == "The Ranger's Outfitter":
			title = x
	_check(title != null and title.size.x > 160.0 and title.get_line_count() == 1, "start-aligned CardHeader title stays on one line")
	var b := _button(host, "Buy")
	_check(b != null and b.size.x < 200.0, "a Button in a start-aligned column still shrinks")
	rt.set_source("root = Stack([TextContent(\"Centered\")], \"column\", \"s\", \"center\")", true)
	await _frames(4)
	var t: Label = _find(host, "Label")[0]
	_check(t.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER, "align center keeps centered text")
	rec.unbind()
	rt.dispose()
