## Display components: TextContent, Label, CardHeader, Callout, Image, Tag, TagBlock,
## Metric, ProgressBar. Model text always goes into Label (plain text, never BBCode).
## The Image loader (`load_image`) is shared with ImageGallery.
class_name OUIContentComponents
extends RefCounted

const TEXT_VARIATIONS := {
	"small": "OUILabelSmall", "large": "OUILabelLarge",
	"small-heavy": "OUILabelSmallHeavy", "large-heavy": "OUILabelLargeHeavy",
}
const CALLOUT_AUTO_DISMISS_SECONDS := 3.0


static func new_label(wrap := true) -> Label:
	var l := Label.new()
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## `res://` textures only (or whatever `ctx.image_resolver` returns); otherwise null.
static func load_image(src: String, ctx: OUIRenderCtx) -> Texture2D:
	if ctx.image_resolver.is_valid():
		return ctx.image_resolver.call(src)
	if src.begins_with("res://") and ResourceLoader.exists(src):
		return load(src) as Texture2D
	return null


class TextContent:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return OUIContentComponents.new_label()

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.set_text(control, OUIRenderCtx.text(props.get("text")))
		OUIRenderCtx.vary(control, OUIContentComponents.TEXT_VARIATIONS.get(props.get("size"), ""))


## Label(text): a field caption.
class FieldLabel:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return OUIContentComponents.new_label()

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		OUIRenderCtx.set_text(control, OUIRenderCtx.text(node["props"].get("text")))
		OUIRenderCtx.vary(control, "OUILabelSmallHeavy")


class CardHeader:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		var title := OUIContentComponents.new_label()
		title.theme_type_variation = &"OUILabelLargeHeavy"
		var sub := OUIContentComponents.new_label()
		sub.theme_type_variation = &"OUILabelMuted"
		box.add_child(title)
		box.add_child(sub)
		return box

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.set_text(control.get_child(0), OUIRenderCtx.text(props.get("title")))
		var sub := control.get_child(1) as Label
		OUIRenderCtx.set_text(sub, OUIRenderCtx.text(props.get("subtitle")))
		sub.visible = sub.text != ""


class Callout:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var p := PanelContainer.new()
		var box := VBoxContainer.new()
		var title := OUIContentComponents.new_label()
		title.theme_type_variation = &"OUILabelSmallHeavy"
		box.add_child(title)
		box.add_child(OUIContentComponents.new_label())
		p.add_child(box)
		return p

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var v := String(props.get("variant", "neutral"))
		OUIRenderCtx.vary(control, "OUICallout" + v.capitalize())
		var box := control.get_child(0)
		OUIRenderCtx.set_text(box.get_child(0), OUIRenderCtx.text(props.get("title")))
		OUIRenderCtx.set_text(box.get_child(1), OUIRenderCtx.text(props.get("description")))
		# `visible` is a $binding<boolean>: false hides it; showing it dismisses after 3 s.
		var bound: Variant = props.get("visible")
		if OUIAst.is_reactive_assign(bound):
			var shown: bool = ctx.runtime.get_binding_value(bound) != false
			control.visible = shown
			if shown and not ctx.streaming() and not control.has_meta("dismiss") and control.is_inside_tree():
				control.set_meta("dismiss", true)
				var rt := ctx.runtime
				control.get_tree().create_timer(OUIContentComponents.CALLOUT_AUTO_DISMISS_SECONDS).timeout.connect(
					func() -> void: rt.set_binding(bound, false))
		else:
			control.visible = true


## `res://` textures only (or whatever `ctx.image_resolver` returns); otherwise the alt text.
class ImageView:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		var tex := TextureRect.new()
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex.custom_minimum_size = Vector2(0, 160)
		box.add_child(tex)
		box.add_child(OUIContentComponents.new_label())
		return box

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var src := OUIRenderCtx.text(props.get("src"))
		var alt := control.get_child(1) as Label
		var tex_rect := control.get_child(0) as TextureRect
		if not control.has_meta("src") or control.get_meta("src") != src:
			control.set_meta("src", src)
			tex_rect.texture = OUIContentComponents.load_image(src, ctx)
		tex_rect.visible = tex_rect.texture != null
		OUIRenderCtx.set_text(alt, OUIRenderCtx.text(props.get("alt")))
		alt.visible = alt.text != "" and tex_rect.texture == null



## A pill (Label with an OUITag* variation) with an optional Icon drawn in front of it.
class Tag:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var icon := OUIIconView.new()
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon.visible = false
		row.add_child(icon)
		row.add_child(OUIContentComponents.new_label(false))
		return row

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var icon := control.get_child(0) as OUIIconView
		icon.icon_name = OUIExtraComponents.icon_name_of(props.get("icon"))
		icon.visible = icon.icon_name != ""
		var label := control.get_child(1) as Label
		OUIRenderCtx.set_text(label, OUIRenderCtx.text(props.get("text")))
		OUIRenderCtx.vary(label, "OUITag" + String(props.get("variant", "neutral")).capitalize())


class TagBlock:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return HFlowContainer.new()

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var tags := OUIRenderCtx.list(node["props"].get("tags"))
		var labels := OUIRenderCtx.ensure_count(control, tags.size(), func() -> Control: return OUIContentComponents.new_label(false))
		for i in tags.size():
			OUIRenderCtx.set_text(labels[i], OUIRenderCtx.text(tags[i]))
			OUIRenderCtx.vary(labels[i], "OUITagNeutral")


## A KPI: caption, big value, optional coloured delta.
class Metric:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		var cap := OUIContentComponents.new_label()
		cap.theme_type_variation = &"OUILabelMuted"
		var val := OUIContentComponents.new_label()
		val.theme_type_variation = &"OUILabelLargeHeavy"
		box.add_child(cap)
		box.add_child(val)
		box.add_child(OUIContentComponents.new_label())
		return box

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		OUIRenderCtx.set_text(control.get_child(0), OUIRenderCtx.text(props.get("label")))
		OUIRenderCtx.set_text(control.get_child(1), OUIRenderCtx.text(props.get("value")))
		var delta := control.get_child(2) as Label
		OUIRenderCtx.set_text(delta, OUIRenderCtx.text(props.get("delta")))
		delta.visible = delta.text != ""
		OUIRenderCtx.vary(delta, "OUITag" + String(props.get("variant", "neutral")).capitalize())


class ProgressBarView:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var box := VBoxContainer.new()
		box.add_child(OUIContentComponents.new_label())
		var bar := ProgressBar.new()
		bar.show_percentage = false
		box.add_child(bar)
		return box

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var caption := control.get_child(0) as Label
		OUIRenderCtx.set_text(caption, OUIRenderCtx.text(props.get("label")))
		caption.visible = caption.text != ""
		var bar := control.get_child(1) as ProgressBar
		bar.max_value = maxf(OUIRenderCtx.num(props.get("max"), 100.0), 0.0001)
		bar.value = OUIRenderCtx.num(props.get("value"), 0.0)
