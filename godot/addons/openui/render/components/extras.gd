## The optional components: Steps/StepsItem, Carousel, Modal, DatePicker, Icon, IconButton,
## ImageGallery, CodeBlock and MarkDownRenderer. Same rules as the core components: the
## widget is built once in create(), update() only assigns what differs, and model text
## never becomes BBCode (MarkDownRenderer escapes it first, see OUIMarkdown).
class_name OUIExtraComponents
extends RefCounted


# ── Shared helpers ───────────────────────────────────────────────────────────

## A RichTextLabel that only ever receives OUIMarkdown output.
static func new_markdown() -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.context_menu_enabled = false
	return r


static func set_markdown(r: RichTextLabel, md: String) -> void:
	if not r.has_meta("md") or r.get_meta("md") != md:
		r.set_meta("md", md)
		r.text = OUIMarkdown.to_bbcode(md)


static func icon_name_of(icon: Variant) -> String:
	if OUIAst.is_element(icon):
		return OUIRenderCtx.text(icon["props"].get("name"))
	return ""


# ── Steps ────────────────────────────────────────────────────────────────────

## Steps(items: StepsItem[]): numbered rows; the number comes from the position.
class Steps:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 10)
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		ctx.sync_children(control, node["props"].get("items"), "items", ctx.form_of(control))
		var n := 0
		for row in control.get_children():
			if row.has_meta(OUIRenderCtx.KEY):
				n += 1
				OUIRenderCtx.set_text(row.get_child(0), OUIEcma.number_to_string(float(n)))


## StepsItem(title, details): badge, bold title, Markdown details.
class StepsItem:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var badge := Label.new()
		badge.theme_type_variation = &"OUITagInfo"
		badge.custom_minimum_size.x = 26
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 2)
		var title := OUIContentComponents.new_label()
		title.theme_type_variation = &"OUILabelSmallHeavy"
		col.add_child(title)
		col.add_child(OUIExtraComponents.new_markdown())
		row.add_child(badge)
		row.add_child(col)
		return row

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var col := control.get_child(1)
		OUIRenderCtx.set_text(col.get_child(0), OUIRenderCtx.text(props.get("title")))
		var details := col.get_child(1) as RichTextLabel
		OUIExtraComponents.set_markdown(details, OUIRenderCtx.text(props.get("details")))
		details.visible = details.get_meta("md") != ""


# ── Carousel ─────────────────────────────────────────────────────────────────

## Carousel(children: Component[][], variant): one page at a time with previous/next buttons.
## The page index lives on the Control (meta "page"), so it survives reconciles.
class Carousel:
	extends OUIComponent
	var _page := CarouselPage.new()

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var root := VBoxContainer.new()
		root.set_meta("page", 0)
		var row := HBoxContainer.new()
		var prev := Button.new()
		prev.text = "<"
		prev.pressed.connect(func() -> void: _go(root, -1))
		var pages := PanelContainer.new()
		pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var next := Button.new()
		next.text = ">"
		next.pressed.connect(func() -> void: _go(root, 1))
		row.add_child(prev)
		row.add_child(pages)
		row.add_child(next)
		root.add_child(row)
		var indicator := Label.new()
		indicator.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		root.add_child(indicator)
		return root

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var pages := control.get_child(0).get_child(1) as Container
		OUIRenderCtx.vary(pages, {"card": "OUICard", "sunk": "OUICardSunk"}.get(props.get("variant"), "OUICardClear"))
		var specs: Array = []
		var items := OUIRenderCtx.list(props.get("children"))
		for i in items.size():
			specs.append({"key": "p%d" % i, "comp": _page, "node": {"typeName": "CarouselPage", "props": {"children": items[i]}}})
		ctx.sync_specs(pages, specs, "items", ctx.form_of(control))
		_refresh(control)

	func _go(root: Control, step: int) -> void:
		root.set_meta("page", int(root.get_meta("page")) + step)
		_refresh(root)

	func _refresh(root: Control) -> void:
		var row := root.get_child(0)
		var pages := row.get_child(1)
		var count := pages.get_child_count()
		var idx := clampi(int(root.get_meta("page")), 0, maxi(count - 1, 0))
		root.set_meta("page", idx)
		for i in count:
			(pages.get_child(i) as Control).visible = i == idx
		(row.get_child(0) as Button).disabled = idx <= 0
		(row.get_child(2) as Button).disabled = idx >= count - 1
		var indicator := root.get_child(1) as Label
		OUIRenderCtx.set_text(indicator, "%s / %s" % [OUIEcma.number_to_string(float(idx + 1)), OUIEcma.number_to_string(float(count))])
		indicator.visible = count > 1


class CarouselPage:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return VBoxContainer.new()

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		ctx.sync_children(control, node["props"].get("children"), "c", ctx.form_of(control))


# ── Modal ────────────────────────────────────────────────────────────────────

## Modal(title, open, children, size). No Window: the dialog is an overlay Control inside the
## UI (a top-level child that covers the surface), so it works in the editor dock and in games.
## `open` is a $boolean binding. Close button, a click on the backdrop and Escape write false
## into it, exactly like the React renderer's onOpenChange(false).
class Modal:
	extends OUIComponent
	const WIDTHS := {"sm": 320.0, "md": 480.0, "lg": 640.0}

	## holder (zero-size placeholder in the layout) > overlay > [dim, center > panel > [head, body]]
	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var holder := Control.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var overlay := Control.new()
		overlay.top_level = true
		overlay.visible = false
		overlay.focus_mode = Control.FOCUS_ALL
		overlay.mouse_filter = Control.MOUSE_FILTER_STOP
		var dim := ColorRect.new()
		dim.color = Color(0, 0, 0, 0.55)
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
		var center := CenterContainer.new()
		center.set_anchors_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"OUICard"
		var box := VBoxContainer.new()
		var head := HBoxContainer.new()
		var title := OUIContentComponents.new_label()
		title.theme_type_variation = &"OUILabelLargeHeavy"
		var close := Button.new()
		close.text = "×"
		close.flat = true
		close.tooltip_text = "Close"
		var body := VBoxContainer.new()
		body.add_theme_constant_override("separation", 8)
		head.add_child(title)
		head.add_child(close)
		box.add_child(head)
		box.add_child(body)
		panel.add_child(box)
		center.add_child(panel)
		overlay.add_child(dim)
		overlay.add_child(center)
		holder.add_child(overlay)
		close.pressed.connect(func() -> void: _close(ctx, holder))
		dim.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				_close(ctx, holder))
		overlay.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
				overlay.accept_event()
				_close(ctx, holder))
		return holder

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var overlay := control.get_child(0) as Control
		var panel := overlay.get_child(1).get_child(0) as PanelContainer
		var box := panel.get_child(0)
		OUIRenderCtx.set_text(box.get_child(0).get_child(0), OUIRenderCtx.text(props.get("title")))
		panel.custom_minimum_size.x = WIDTHS.get(props.get("size"), WIDTHS["md"])
		ctx.sync_children(box.get_child(1), props.get("children"), "c", ctx.form_of(control))
		var open := is_open(control, ctx)
		var was_open := overlay.visible
		overlay.visible = open
		if open:
			_fit(control, overlay)
			if not was_open and overlay.is_inside_tree():
				overlay.grab_focus()

	## True when the `open` binding (or literal) is true, like `field.value === true || "true"`.
	static func is_open(control: Control, ctx: OUIRenderCtx) -> bool:
		var v: Variant = ctx.props_of(control).get("open")
		if OUIAst.is_reactive_assign(v):
			v = ctx.runtime.get_binding_value(v)
		elif control.get_meta("dismissed", false):
			return false
		return v == true or (typeof(v) == TYPE_STRING and v == "true")

	func _close(ctx: OUIRenderCtx, holder: Control) -> void:
		var bound: Variant = ctx.props_of(holder).get("open")
		if OUIAst.is_reactive_assign(bound):
			ctx.runtime.set_binding(bound, false)
		else:
			holder.set_meta("dismissed", true)
			(holder.get_child(0) as Control).visible = false

	## Cover the nearest surface (or the topmost Control above the placeholder).
	func _fit(holder: Control, overlay: Control) -> void:
		if not holder.is_inside_tree():
			return
		var anchor := holder
		var p := holder.get_parent()
		while p is Control:
			anchor = p
			var script: Script = p.get_script()
			if script != null and script.get_global_name() == &"OpenUISurface":
				break
			p = p.get_parent()
		overlay.global_position = anchor.global_position
		overlay.size = anchor.size
		if not holder.has_meta("fit_anchor") or holder.get_meta("fit_anchor") != anchor.get_instance_id():
			holder.set_meta("fit_anchor", anchor.get_instance_id())
			var refit := func() -> void:
				overlay.global_position = anchor.global_position
				overlay.size = anchor.size
			anchor.resized.connect(refit)
			holder.tree_exiting.connect(func() -> void:
				if is_instance_valid(anchor) and anchor.resized.is_connected(refit):
					anchor.resized.disconnect(refit))


# ── DatePicker ───────────────────────────────────────────────────────────────

## DatePicker(name, mode, rules, value): text fields in ISO form YYYY-MM-DD, validated as real
## calendar dates (an invalid draft is shown tinted and not stored). The stored value is a
## JSON-style Date string "YYYY-MM-DDT00:00:00.000Z" (what `JSON.stringify(new Date(...))` gives
## in the React renderer); mode "range" stores {from, to} of those strings. Cleared = null.
class DatePicker:
	extends OUIComponent
	const INVALID_TINT := Color(1.0, 0.6, 0.6)

	func shape(node: Dictionary) -> String:
		return "range" if node["props"].get("mode") == "range" else "single"

	func create(ctx: OUIRenderCtx, node: Dictionary) -> Control:
		var row := HBoxContainer.new()
		var range_mode: bool = node["props"].get("mode") == "range"
		for k in (2 if range_mode else 1):
			if k == 1:
				var to := Label.new()
				to.text = "to"
				row.add_child(to)
			var le := LineEdit.new()
			le.placeholder_text = "YYYY-MM-DD"
			le.max_length = 10
			le.custom_minimum_size.x = 112
			le.text_changed.connect(func(t: String) -> void: _typed(ctx, row, le, t))
			row.add_child(le)
		return row

	func _edits(row: Control) -> Array:
		return row.get_children().filter(func(c: Node) -> bool: return c is LineEdit)

	func _typed(ctx: OUIRenderCtx, row: Control, le: LineEdit, t: String) -> void:
		var text := t.strip_edges()
		var ok := text == "" or not OUIExtraComponents.DatePicker.parse(text).is_empty()
		le.set_meta("invalid", not ok)
		le.modulate = Color.WHITE if ok else INVALID_TINT
		if not ok:
			return
		var edits := _edits(row)
		var vals: Array = []
		for e in edits:
			var parsed := OUIExtraComponents.DatePicker.parse((e as LineEdit).text.strip_edges())
			vals.append(OUIExtraComponents.DatePicker.to_iso(parsed) if not parsed.is_empty() else null)
		ctx.write_field(row, "datepicker", vals[0] if edits.size() == 1 else {"from": vals[0], "to": vals[1]})

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var edits := _edits(control)
		var stored: Variant = ctx.read_field(control)
		for k in edits.size():
			var le := edits[k] as LineEdit
			le.editable = not ctx.streaming()
			if le.get_meta("invalid", false):
				continue  # the user is mid-edit: keep their draft
			var v: Variant = stored
			if edits.size() == 2:
				v = stored.get("from" if k == 0 else "to") if typeof(stored) == TYPE_DICTIONARY else null
			var want := _display(v)
			if le.text != want:
				var col := le.caret_column
				le.text = want
				le.caret_column = mini(col, want.length())

	func _display(v: Variant) -> String:
		if typeof(v) != TYPE_STRING:
			return ""
		var d := OUIExtraComponents.DatePicker.parse(String(v).substr(0, 10))
		return "%04d-%02d-%02d" % [d["y"], d["m"], d["d"]] if not d.is_empty() else ""

	## "YYYY-MM-DD" to {y, m, d}; {} when malformed or not a real calendar day.
	static func parse(s: String) -> Dictionary:
		var parts := s.split("-")
		if parts.size() != 3 or parts[0].length() != 4 or parts[1].length() != 2 or parts[2].length() != 2:
			return {}
		for p in parts:
			if not p.is_valid_int():
				return {}
		var y := int(parts[0])
		var m := int(parts[1])
		var d := int(parts[2])
		if y < 1 or m < 1 or m > 12 or d < 1 or d > days_in_month(y, m):
			return {}
		return {"y": y, "m": m, "d": d}

	static func days_in_month(y: int, m: int) -> int:
		if m == 2:
			return 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28
		return 30 if m in [4, 6, 9, 11] else 31

	static func to_iso(d: Dictionary) -> String:
		return "%04d-%02d-%02dT00:00:00.000Z" % [d["y"], d["m"], d["d"]]


# ── Icon and IconButton ──────────────────────────────────────────────────────

## Icon(name, category): see OUIIconView for the names that have a drawing.
class IconView:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var v := OUIIconView.new()
		v.custom_minimum_size = Vector2(20, 20)
		v.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return v

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		(control as OUIIconView).icon_name = OUIRenderCtx.text(node["props"].get("name"))


## IconButton(name, icon, action, variant, size, shape): `name` is the label sent as the
## conversation turn when there is no action; it is also the tooltip.
class IconButton:
	extends OUIComponent
	const SIZES := {"extra-small": 24.0, "small": 32.0, "medium": 40.0, "large": 48.0}

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_ALL
		var icon := OUIIconView.new()
		icon.set_anchors_preset(Control.PRESET_FULL_RECT, true)
		icon.offset_left = 8
		icon.offset_top = 8
		icon.offset_right = -8
		icon.offset_bottom = -8
		b.add_child(icon)
		b.pressed.connect(func() -> void:
			var props := ctx.props_of(b)
			ctx.press(OUIRenderCtx.text(props.get("name")), b, props.get("action")))
		return b

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var b := control as Button
		var side: float = SIZES.get(props.get("size"), SIZES["medium"])
		b.custom_minimum_size = Vector2(side, side)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		b.tooltip_text = OUIRenderCtx.text(props.get("name"))
		OUIRenderCtx.vary(b, "OUIButton" + String(props.get("variant", "secondary")).capitalize())
		var icon := b.get_child(0) as OUIIconView
		icon.icon_name = OUIExtraComponents.icon_name_of(props.get("icon"))
		var filled: bool = props.get("variant") == "primary"
		icon.color = Color.WHITE if filled else Color(0, 0, 0, 0)
		b.disabled = ctx.streaming()


# ── ImageGallery, CodeBlock, MarkDownRenderer ────────────────────────────────

## ImageGallery(images: {src, alt?, details?}[]): thumbnails (res:// only) with captions.
class ImageGallery:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var f := HFlowContainer.new()
		f.add_theme_constant_override("h_separation", 8)
		f.add_theme_constant_override("v_separation", 8)
		return f

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var images: Array = []
		for it in OUIRenderCtx.list(node["props"].get("images")):
			if typeof(it) == TYPE_DICTIONARY and not OUIAst.is_element(it):
				images.append(it)
		var cells := OUIRenderCtx.ensure_count(control, images.size(), _make_cell)
		for i in images.size():
			var cell := cells[i] as VBoxContainer
			var src := OUIRenderCtx.text(images[i].get("src"))
			var tex := cell.get_child(0) as TextureRect
			if not tex.has_meta("src") or tex.get_meta("src") != src:
				tex.set_meta("src", src)
				tex.texture = OUIContentComponents.load_image(src, ctx)
			tex.visible = tex.texture != null
			var alt := OUIRenderCtx.text(images[i].get("alt"))
			var cap := cell.get_child(1) as Label
			OUIRenderCtx.set_text(cap, alt)
			cap.visible = alt != "" and not (tex.visible and alt == "")
			cell.tooltip_text = OUIRenderCtx.text(images[i].get("details"))

	func _make_cell() -> Control:
		var cell := VBoxContainer.new()
		cell.custom_minimum_size.x = 120
		var tex := TextureRect.new()
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex.custom_minimum_size = Vector2(120, 90)
		cell.add_child(tex)
		var cap := OUIContentComponents.new_label()
		cap.theme_type_variation = &"OUILabelSmall"
		cell.add_child(cap)
		return cell


## CodeBlock(language, codeString): a read-only CodeEdit (plain text, no highlighting).
class CodeBlock:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		var lang := OUIContentComponents.new_label()
		lang.theme_type_variation = &"OUILabelMuted"
		var code := CodeEdit.new()
		code.editable = false
		code.gutters_draw_line_numbers = true
		code.scroll_fit_content_height = true
		code.code_completion_enabled = false
		code.caret_blink = false
		code.custom_minimum_size.x = 240
		box.add_child(lang)
		box.add_child(code)
		return box

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var lang := control.get_child(0) as Label
		OUIRenderCtx.set_text(lang, OUIRenderCtx.text(props.get("language")))
		lang.visible = lang.text != ""
		var code := control.get_child(1) as CodeEdit
		var s := OUIRenderCtx.text(props.get("codeString"))
		if code.text != s:
			code.text = s


## MarkDownRenderer(textMarkdown, variant): see OUIMarkdown for what is supported and why it is safe.
class MarkDownRenderer:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var p := PanelContainer.new()
		p.add_child(OUIExtraComponents.new_markdown())
		return p

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.vary(control, {"card": "OUICard", "sunk": "OUICardSunk"}.get(props.get("variant"), "OUICardClear"))
		OUIExtraComponents.set_markdown(control.get_child(0), OUIRenderCtx.text(props.get("textMarkdown")))
