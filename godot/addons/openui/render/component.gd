## Base class of every component renderer. One instance per OpenUI component name,
## shared by all its nodes, so keep it stateless: per-node data lives on the Control.
##
## Add or override a component in about 20 lines:
##
##   # res://my_game/ui/health_bar.gd
##   extends OUIComponent
##
##   func create(ctx: OUIRenderCtx, node: Dictionary) -> Control:
##       var bar := ProgressBar.new()          # build the widget once
##       bar.show_percentage = false
##       return bar
##
##   func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
##       var props: Dictionary = node["props"]  # may be incomplete while streaming
##       (control as ProgressBar).value = ctx.num(props.get("value"), 0.0)
##
##   # then, once (e.g. in _ready):
##   reconciler.register("HealthBar", preload("res://my_game/ui/health_bar.gd").new())
##
## The component must exist in the library (add `HealthBar(value: number)` to the
## LibrarySpec) so the model can use it. Registering an existing name (say "Button")
## replaces the built-in renderer. For user input read and write state through
## `ctx.read_field` / `ctx.write_field`, and run actions with `ctx.press`.
class_name OUIComponent
extends RefCounted


## Build the widget for `node` (an evaluated element). Called once per Control.
func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
	return Control.new()


## Push the element's current props onto the widget. Called on every reconcile, so
## only assign what differs and never reset state the user owns (focus, caret, scroll).
func update(_control: Control, _node: Dictionary, _ctx: OUIRenderCtx) -> void:
	pass


## Props that change the widget class (say a layout direction needing another
## container). When this string changes the Control is replaced instead of updated.
func shape(_node: Dictionary) -> String:
	return ""
