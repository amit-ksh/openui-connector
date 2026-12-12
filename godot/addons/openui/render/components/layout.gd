## Layout components: Stack, Card, Separator, Tabs/TabItem, Accordion/AccordionItem.
class_name OUILayoutComponents
extends RefCounted

const GAPS := {"none": 0, "xs": 2, "s": 4, "m": 8, "l": 16, "xl": 24, "2xl": 32}
const ALIGN := {
	"start": Control.SIZE_SHRINK_BEGIN, "center": Control.SIZE_SHRINK_CENTER,
	"end": Control.SIZE_SHRINK_END, "stretch": Control.SIZE_FILL, "baseline": Control.SIZE_SHRINK_BEGIN,
}
const JUSTIFY := {"start": BoxContainer.ALIGNMENT_BEGIN, "center": BoxContainer.ALIGNMENT_CENTER, "end": BoxContainer.ALIGNMENT_END}


## Row/column box, or a wrapping flow container, driven by Stack-style props.
static func make_box(props: Dictionary) -> Container:
	var vertical: bool = props.get("direction", "column") != "row"
	if props.get("wrap") == true:
		var f := HFlowContainer.new() if not vertical else VFlowContainer.new()
		return f
	if OUIJustifyBox.mode_of(props.get("justify")) >= 0:
		return OUIJustifyBox.new()
	var b := BoxContainer.new()
	b.vertical = vertical
	return b


static func box_shape(props: Dictionary) -> String:
	var spread: bool = OUIJustifyBox.mode_of(props.get("justify")) >= 0 and props.get("wrap") != true
	return "%s/%s/%s" % [props.get("direction", "column"), props.get("wrap") == true, spread]


static func style_box(box: Container, props: Dictionary) -> void:
	var gap: int = GAPS.get(props.get("gap", "m"), 8)
	box.add_theme_constant_override("separation", gap)
	if box is FlowContainer:
		box.add_theme_constant_override("h_separation", gap)
		box.add_theme_constant_override("v_separation", gap)
	elif box is OUIJustifyBox:
		var jb := box as OUIJustifyBox
		jb.vertical = props.get("direction", "column") != "row"
		jb.gap = gap
		jb.mode = OUIJustifyBox.mode_of(props.get("justify")) as OUIJustifyBox.Mode
	elif box is BoxContainer:
		(box as BoxContainer).alignment = JUSTIFY.get(props.get("justify", "start"), BoxContainer.ALIGNMENT_BEGIN)
	# Cross-axis alignment is a size flag on each child.
	var vertical: bool = props.get("direction", "column") != "row"
	var flag: int = ALIGN.get(props.get("align", "stretch"), Control.SIZE_FILL)
	var align: String = props.get("align", "stretch")
	var h_align: int = {"center": HORIZONTAL_ALIGNMENT_CENTER, "end": HORIZONTAL_ALIGNMENT_RIGHT}.get(align, HORIZONTAL_ALIGNMENT_LEFT)
	for c in box.get_children():
		if vertical:
			# CSS fit-content: text-only children (labels, CardHeader, Callout, markdown) take the full
			# width and carry the alignment in their own text, so they wrap only at the available
			# width. Atomic widgets (Button, Tag, Slider, ...) shrink and are aligned as boxes.
			if flag != Control.SIZE_FILL and is_text_only(c):
				c.size_flags_horizontal = Control.SIZE_FILL
				_align_text(c, h_align)
			else:
				c.size_flags_horizontal = flag
		else:
			c.size_flags_vertical = flag


## True for a Label / RichTextLabel, or a Vbox/Panel whose content is only such text.
static func is_text_only(c: Node) -> bool:
	if c is Label or c is RichTextLabel:
		return true
	if c.get_class() == "VBoxContainer" or c.get_class() == "PanelContainer":
		if c.get_child_count() == 0:
			return false
		for k in c.get_children():
			if not is_text_only(k):
				return false
		return true
	return false


static func _align_text(c: Node, h: int) -> void:
	if c is Label:
		(c as Label).horizontal_alignment = h as HorizontalAlignment
	for k in c.get_children():
		_align_text(k, h)


class Stack:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, node: Dictionary) -> Control:
		return OUILayoutComponents.make_box(node["props"])

	func shape(node: Dictionary) -> String:
		return OUILayoutComponents.box_shape(node["props"])

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		ctx.sync_children(control, node["props"].get("children"), "c", ctx.form_of(control))
		OUILayoutComponents.style_box(control as Container, node["props"])


## PanelContainer (theme variation per variant) holding a Stack-like box.
class Card:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, node: Dictionary) -> Control:
		var p := PanelContainer.new()
		p.add_child(OUILayoutComponents.make_box(node["props"]))
		return p

	func shape(node: Dictionary) -> String:
		return OUILayoutComponents.box_shape(node["props"])

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.vary(control, {"sunk": "OUICardSunk", "clear": "OUICardClear"}.get(props.get("variant"), "OUICard"))
		var box := control.get_child(0) as Container
		ctx.sync_children(box, props.get("children"), "c", ctx.form_of(control))
		OUILayoutComponents.style_box(box, props)


class SeparatorLine:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, node: Dictionary) -> Control:
		return VSeparator.new() if node["props"].get("orientation") == "vertical" else HSeparator.new()

	func shape(node: Dictionary) -> String:
		return String(node["props"].get("orientation", "horizontal"))


class Tabs:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return TabContainer.new()

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var tabs := control as TabContainer
		ctx.sync_children(tabs, node["props"].get("items"), "items", ctx.form_of(control))
		for i in tabs.get_tab_count():
			var title := OUIRenderCtx.text(ctx.props_of(tabs.get_child(i) as Control).get("trigger"))
			if tabs.get_tab_title(i) != title:
				tabs.set_tab_title(i, title)


## A tab page: its content is reconciled into a VBox that Tabs titles.
class TabItem:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return VBoxContainer.new()

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		ctx.sync_children(control, node["props"].get("content"), "content", ctx.form_of(control))


class Accordion:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return VBoxContainer.new()

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		ctx.sync_children(control, node["props"].get("items"), "items", ctx.form_of(control))


## Header Button toggles the content box; open state lives on the Control.
class AccordionItem:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		var header := Button.new()
		header.toggle_mode = true
		header.alignment = HORIZONTAL_ALIGNMENT_LEFT
		header.theme_type_variation = &"OUIAccordionHeader"
		var body := VBoxContainer.new()
		body.visible = false
		box.add_child(header)
		box.add_child(body)
		header.toggled.connect(func(on: bool) -> void:
			body.visible = on
			OUIRenderCtx.set_text(header, header.get_meta("title", "") + ("  v" if on else "  >")))
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var header := control.get_child(0) as Button
		var body := control.get_child(1) as Container
		header.set_meta("title", OUIRenderCtx.text(node["props"].get("trigger")))
		OUIRenderCtx.set_text(header, header.get_meta("title") + ("  v" if header.button_pressed else "  >"))
		ctx.sync_children(body, node["props"].get("content"), "content", ctx.form_of(control))
