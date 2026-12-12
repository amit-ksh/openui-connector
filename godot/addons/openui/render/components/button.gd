## Button and Buttons. A Button's action plan runs through the runtime on `pressed`;
## buttons without an action send their label as a conversation turn.
class_name OUIButtonComponents
extends RefCounted


class ButtonView:
	extends OUIComponent

	func create(ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_ALL
		b.pressed.connect(func() -> void:
			var props := ctx.props_of(b)
			ctx.press(OUIRenderCtx.text(props.get("label")), b, props.get("action")))
		return b

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var b := control as Button
		OUIRenderCtx.set_text(b, OUIRenderCtx.text(props.get("label")))
		var v := "OUIButton" + ("Destructive" if props.get("type") == "destructive" else String(props.get("variant", "primary")).capitalize())
		OUIRenderCtx.vary(b, v)
		b.disabled = ctx.streaming()


class ButtonRow:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		return BoxContainer.new()

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		(control as BoxContainer).vertical = props.get("direction") == "column"
		ctx.sync_children(control, props.get("buttons"), "b", ctx.form_of(control))
