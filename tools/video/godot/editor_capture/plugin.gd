@tool
extends EditorPlugin
## Demo-only (copied into a throwaway project copy by make_godot_demo.sh, never shipped).
## Grabs the editor's own window texture after each drawn frame (wall-clock timestamps), opens a scene,
## selects a node, types a prompt into the OpenUI dock (offline mode) and presses its Send button
## with real synthetic mouse events. Output dir comes from OUI_CAP_DIR.

var out := ""
var t0 := 0
var frames := []
var tasks := []
var n := 0
var step := -1
var step_t := 0
var dock: Control
var cursor: Control
var typed := 0
const PROMPT := "a tuning panel for this node"


func _enter_tree() -> void:
	out = OS.get_environment("OUI_CAP_DIR")
	if out == "":
		return
	DirAccess.make_dir_recursive_absolute(out + "/frames")
	t0 = Time.get_ticks_msec()
	OS.low_processor_usage_mode = false
	RenderingServer.frame_post_draw.connect(_grab)
	get_tree().create_timer(6.0).timeout.connect(_begin)


func _begin() -> void:
	var win := get_tree().root
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(1600, 900)
	win.position = Vector2i(40, 40)
	EditorInterface.open_scene_from_path("res://demo/render_demo.tscn")
	cursor = Control.new()
	cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cursor.z_index = 4000
	cursor.draw.connect(func():
		cursor.draw_circle(Vector2.ZERO, 14, Color(1, 1, 1, 0.35))
		cursor.draw_arc(Vector2.ZERO, 14, 0, TAU, 32, Color(0.18, 0.82, 0.6), 3.0))
	EditorInterface.get_base_control().add_child(cursor)
	step = 0
	step_t = Time.get_ticks_msec()
	set_process(true)


func _grab() -> void:
	if frames.size() > 0 and Time.get_ticks_msec() - t0 - frames[-1]["t"] < 30:
		return
	var img := get_tree().root.get_texture().get_image()
	var name := "%05d.png" % n
	var path := out + "/frames/" + name
	frames.append({"t": Time.get_ticks_msec() - t0, "file": name})
	n += 1
	tasks.append(WorkerThreadPool.add_task(func(): img.save_png(path)))


func _find(node: Node, pred: Callable) -> Node:
	if pred.call(node):
		return node
	for c in node.get_children():
		var r := _find(c, pred)
		if r != null:
			return r
	return null


func _click(c: Control) -> void:
	var p := c.get_global_rect().get_center()
	cursor.position = p
	cursor.queue_redraw()
	var root := get_tree().root
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = p
		e.global_position = p
		e.pressed = pressed
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		root.push_input(e)


func _next(s: int) -> void:
	step = s
	step_t = Time.get_ticks_msec()


func _process(_d: float) -> void:
	if step < 0:
		return
	var el := Time.get_ticks_msec() - step_t
	var base := EditorInterface.get_base_control()
	match step:
		0:
			if el > 2500:
				var root_node := EditorInterface.get_edited_scene_root()
				if root_node != null:
					EditorInterface.get_selection().clear()
					EditorInterface.get_selection().add_node(root_node)
				dock = _find(base, func(x): return x is OUIDock)
				if dock == null:
					push_error("dock not found")
					_finish()
					return
				var holder := dock.get_parent()  # EditorDock wrapper
				if holder != null and holder.has_method("make_visible"):
					holder.call("make_visible")
				_next(1)
		1:
			if el > 1800:
				var le: LineEdit = _find(dock, func(x): return x is LineEdit)
				le.grab_focus()
				cursor.position = le.get_global_rect().get_center()
				cursor.queue_redraw()
				_next(2)
		2:
			var le: LineEdit = _find(dock, func(x): return x is LineEdit)
			var want := int(el / 45.0)
			if want != typed and typed < PROMPT.length():
				typed = mini(want, PROMPT.length())
				le.text = PROMPT.substr(0, typed)
				le.caret_column = typed
			if typed >= PROMPT.length() and el > PROMPT.length() * 45 + 700:
				_next(3)
		3:
			var send: Button = _find(dock, func(x): return x is Button and x.text == "Send")
			_click(send)
			_next(4)
		4:
			if el > 9000:
				_finish()


func _finish() -> void:
	step = -1
	for t in tasks:
		WorkerThreadPool.wait_for_task_completion(t)
	var f := FileAccess.open(out + "/frames.txt", FileAccess.WRITE)
	f.store_line("ffconcat version 1.0")
	for i in frames.size():
		var d: float = (frames[i + 1]["t"] - frames[i]["t"]) / 1000.0 if i + 1 < frames.size() else 0.05
		f.store_line("file 'frames/%s'" % frames[i]["file"])
		f.store_line("duration %.4f" % d)
	f.store_line("file 'frames/%s'" % frames[-1]["file"])
	f.close()
	FileAccess.open(out + "/timing.json", FileAccess.WRITE).store_string(JSON.stringify({"frames": frames.size(), "duration_ms": Time.get_ticks_msec() - t0}))
	get_tree().quit()
