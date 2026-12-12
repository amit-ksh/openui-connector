## Internal renderers: plain text for strings in child lists and table cells, and the
## placeholder for components the library knows but this reconciler has no renderer for.
class_name OUILeafComponents
extends RefCounted


## node = {text, variation?, align?}
class TextLeaf:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		return l

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var l := control as Label
		OUIRenderCtx.set_text(l, node.get("text", ""))
		OUIRenderCtx.vary(l, node.get("variation", ""))
		l.horizontal_alignment = node.get("align", HORIZONTAL_ALIGNMENT_LEFT)


## A dim one-line note instead of a crash or silence.
class Unknown:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var l := Label.new()
		l.modulate.a = 0.5
		return l

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		OUIRenderCtx.set_text(control, "[%s?]" % node.get("typeName", "?"))
