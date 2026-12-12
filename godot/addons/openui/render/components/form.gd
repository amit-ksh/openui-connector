## Form and its fields. Values live in the runtime (never in the widgets): a field
## writes on user input and reads back on every reconcile, so Reset actions and
## `$binding` variables update the widget, while the widget the user is typing in is
## only touched when its text really differs (focus and caret survive).
## Fields stay disabled until the source stream ends, like the React renderer.
class_name OUIFormComponents
extends RefCounted


class Form:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 8)
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var items: Array = OUIRenderCtx.list(props.get("fields")).duplicate()
		items.append(props.get("buttons"))
		# Children are scoped to this form's name.
		ctx.sync_children(control, items, "f", OUIRenderCtx.text(props.get("name")))


## FormControl(label, input, hint): caption, the field, a muted hint underneath.
class FormControl:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		var cap := OUIContentComponents.new_label()
		cap.theme_type_variation = &"OUILabelSmallHeavy"
		box.add_child(cap)
		var hint := OUIContentComponents.new_label()
		hint.theme_type_variation = &"OUILabelMuted"
		box.add_child(hint)
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.set_text(control.get_child(0), OUIRenderCtx.text(props.get("label")))
		ctx.sync_children(control, props.get("input"), "i", ctx.form_of(control))
		var hint := control.get_child(1) as Label  # unkeyed: stays after the caption
		OUIRenderCtx.set_text(hint, OUIRenderCtx.text(props.get("hint")))
		hint.visible = hint.text != ""
		control.move_child(hint, control.get_child_count() - 1)


class InputField:
	extends OUIComponent

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var le := LineEdit.new()
		le.text_changed.connect(func(t: String) -> void: ctx.write_field(le, "input", t))
		return le

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var le := control as LineEdit
		le.placeholder_text = OUIRenderCtx.text(props.get("placeholder"))
		le.secret = props.get("type") == "password"
		le.editable = not ctx.streaming()
		var v := OUIRenderCtx.text(ctx.read_field(le))
		if le.text != v:
			var col := le.caret_column
			le.text = v
			le.caret_column = mini(col, v.length())


class TextAreaField:
	extends OUIComponent

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var te := TextEdit.new()
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		te.text_changed.connect(func() -> void: ctx.write_field(te, "textarea", te.text))
		return te

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var te := control as TextEdit
		te.placeholder_text = OUIRenderCtx.text(props.get("placeholder"))
		te.editable = not ctx.streaming()
		te.custom_minimum_size.y = maxf(OUIRenderCtx.num(props.get("rows"), 3.0), 1.0) * 26.0
		var v := OUIRenderCtx.text(ctx.read_field(te))
		if te.text != v:
			var line := te.get_caret_line()
			var col := te.get_caret_column()
			te.text = v
			te.set_caret_line(mini(line, te.get_line_count() - 1))
			te.set_caret_column(col)


class SelectField:
	extends OUIComponent

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var ob := OptionButton.new()
		ob.item_selected.connect(func(i: int) -> void:
			var values: Array = ob.get_meta("values", [])
			if i >= 0 and i < values.size() and values[i] != null:
				ctx.write_field(ob, "select", values[i]))
		return ob

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var ob := control as OptionButton
		var values: Array = []
		var labels: Array = []
		var placeholder := OUIRenderCtx.text(props.get("placeholder"))
		if placeholder != "":
			values.append(null)  # a disabled first row that shows the placeholder
			labels.append(placeholder)
		for it in OUIRenderCtx.list(props.get("items")):
			if OUIAst.is_element(it):
				values.append(OUIRenderCtx.text(it["props"].get("value")))
				labels.append(OUIRenderCtx.text(it["props"].get("label")))
		if not ob.has_meta("labels") or ob.get_meta("labels") != labels:
			ob.set_meta("labels", labels)
			ob.clear()
			for i in labels.size():
				ob.add_item(labels[i])
				ob.set_item_disabled(i, values[i] == null)
		ob.set_meta("values", values)
		ob.disabled = ctx.streaming()
		var cur: Variant = ctx.read_field(ob)
		var idx := values.find(OUIRenderCtx.text(cur)) if cur != null else -1
		if idx < 0 and placeholder != "":
			idx = 0
		if ob.selected != idx:
			ob.select(idx)


## HSlider + value readout. The stored value is an array with one number.
class SliderField:
	extends OUIComponent

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var row := HBoxContainer.new()
		var s := HSlider.new()
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		s.custom_minimum_size.x = 140
		var readout := Label.new()
		readout.custom_minimum_size.x = 44
		row.add_child(s)
		row.add_child(readout)
		s.value_changed.connect(func(v: float) -> void:
			ctx.write_field(row, "slider", [v])
			OUIRenderCtx.set_text(readout, OUIEcma.number_to_string(v)))
		return row

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var s := control.get_child(0) as HSlider
		var lo := OUIRenderCtx.num(props.get("min"), 0.0)
		var hi := maxf(OUIRenderCtx.num(props.get("max"), lo + 1.0), lo + 0.0001)
		var step := OUIRenderCtx.num(props.get("step"), 0.0)
		s.min_value = lo
		s.max_value = hi
		s.step = step if step > 0.0 else (1.0 if props.get("variant") == "discrete" else 0.01)
		s.editable = not ctx.streaming()
		s.tooltip_text = OUIRenderCtx.text(props.get("label"))
		var dv := OUIRenderCtx.list(props.get("defaultValue"))
		if not ctx.streaming() and not dv.is_empty():
			ctx.apply_default(control, "slider", dv)
		var cur: Variant = ctx.read_field(control)
		var arr := OUIRenderCtx.list(cur) if cur != null else dv
		var v := OUIRenderCtx.num(arr[0], lo) if not arr.is_empty() else lo
		s.set_value_no_signal(v)
		OUIRenderCtx.set_text(control.get_child(1), OUIEcma.number_to_string(s.value))


## CheckBoxGroup and SwitchGroup: Record<itemName, bool> state, one toggle per item.
class ToggleGroup:
	extends OUIComponent
	var use_switch := false
	var component_type := "checkbox"

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 4)
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var items: Array = []
		for it in OUIRenderCtx.list(node["props"].get("items")):
			if OUIAst.is_element(it):
				items.append(it["props"])
		var rows := OUIRenderCtx.ensure_count(control, items.size(), func() -> Control: return _make_toggle(ctx, control))
		var stored: Variant = ctx.read_field(control)
		for i in items.size():
			var t := rows[i] as BaseButton
			var p: Dictionary = items[i]
			t.set_meta("item", OUIRenderCtx.text(p.get("name")))
			t.text = OUIRenderCtx.text(p.get("label"))
			t.tooltip_text = OUIRenderCtx.text(p.get("description"))
			t.disabled = ctx.streaming()
			t.set_pressed_no_signal(_value(stored, p))

	func _value(stored: Variant, p: Dictionary) -> bool:
		var name := OUIRenderCtx.text(p.get("name"))
		if typeof(stored) == TYPE_DICTIONARY and stored.has(name):
			return stored[name] == true
		return p.get("defaultChecked") == true

	func _make_toggle(ctx: OUIRenderCtx, group: Control) -> Control:
		var t: BaseButton = CheckButton.new() if use_switch else CheckBox.new()
		t.toggled.connect(func(on: bool) -> void:
			# Rebuild the whole record from what is shown, then change this item.
			var record := {}
			for sibling in group.get_children():
				record[sibling.get_meta("item")] = (sibling as BaseButton).button_pressed
			ctx.write_field(group, component_type, record))
		return t


## RadioGroup: CheckBoxes sharing a ButtonGroup; the stored value is the chosen item's value.
class RadioGroupField:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 4)
		box.set_meta("group", ButtonGroup.new())
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var items: Array = []
		for it in OUIRenderCtx.list(props.get("items")):
			if OUIAst.is_element(it):
				items.append(it["props"])
		var group: ButtonGroup = control.get_meta("group")
		var rows := OUIRenderCtx.ensure_count(control, items.size(), func() -> Control:
			var r := CheckBox.new()
			r.button_group = group
			r.toggled.connect(func(on: bool) -> void:
				if on:
					ctx.write_field(control, "radio", r.get_meta("item")))
			return r)
		if not ctx.streaming() and props.get("defaultValue") != null:
			ctx.apply_default(control, "radio", OUIRenderCtx.text(props.get("defaultValue")))
		var cur: Variant = ctx.read_field(control)
		for i in items.size():
			var r := rows[i] as CheckBox
			var value := OUIRenderCtx.text(items[i].get("value"))
			r.set_meta("item", value)
			r.text = OUIRenderCtx.text(items[i].get("label"))
			r.tooltip_text = OUIRenderCtx.text(items[i].get("description"))
			r.disabled = ctx.streaming()
			r.set_pressed_no_signal(cur != null and OUIRenderCtx.text(cur) == value)
