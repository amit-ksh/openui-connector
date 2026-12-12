## Keeps a container's children in step with an OUIRuntime's evaluated tree.
##
##   var runtime := OUIRuntime.new(OUILibrary.load_file("res://addons/openui/libraries/openui-godot.library.json"))
##   var reconciler := OUIReconciler.new()
##   add_child(reconciler)                       # needs the tree: it reconciles from _process
##   reconciler.bind(runtime, $ScrollContainer/VBox)
##   runtime.push_chunk(text)                    # as chunks arrive; runtime.push_chunk("", true) at the end
##
## `runtime.tree_changed` only marks the surface dirty; the work happens at most once per
## frame, and only touches Controls whose props changed (keys: component id + path, so a
## growing stream appends nodes and never rebuilds). Call `reconcile()` yourself when the
## reconciler is not in the SceneTree.
class_name OUIReconciler
extends Node

## After each reconcile pass. `errors` are the runtime errors of that pass.
signal reconciled(errors: Array)

var runtime: OUIRuntime
var host: Node
var ctx := OUIRenderCtx.new()
## Number of reconcile passes so far (tests and profiling).
var reconcile_count := 0
var last_errors: Array = []

var _dirty := false


func _init() -> void:
	ctx.components = OUIComponentRegistry.defaults()
	set_process(false)  # on while bound


## Register or override the renderer of one OpenUI component name.
func register(component_name: String, component: OUIComponent) -> void:
	ctx.register(component_name, component)


## Optional hook for `Image`: Callable(src: String) -> Texture2D. Default: `res://` only.
func set_image_resolver(resolver: Callable) -> void:
	ctx.image_resolver = resolver


func bind(rt: OUIRuntime, container: Node) -> void:
	unbind()
	runtime = rt
	host = container
	ctx.runtime = rt
	rt.tree_changed.connect(request_reconcile)
	request_reconcile()
	set_process(true)  # also advances query refresh timers


## Stop following the runtime and free the Controls this reconciler created.
func unbind() -> void:
	if runtime != null and runtime.tree_changed.is_connected(request_reconcile):
		runtime.tree_changed.disconnect(request_reconcile)
	if host != null:
		ctx.sync_children(host, [], "root")
	runtime = null
	host = null
	_dirty = false
	set_process(false)


func request_reconcile() -> void:
	_dirty = true


func _process(delta: float) -> void:
	if runtime != null:
		runtime.tick(delta)
	if _dirty:
		_dirty = false
		reconcile()


## Evaluate the tree now and bring the Controls in line with it.
func reconcile() -> void:
	if runtime == null or host == null:
		return
	var out := runtime.evaluate_tree()
	last_errors = out["errors"]
	var tree: Variant = out["tree"]
	ctx.sync_children(host, [tree] if tree != null else [], "root", "")
	reconcile_count += 1
	reconciled.emit(last_errors)
