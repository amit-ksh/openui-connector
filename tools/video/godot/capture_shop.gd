## Demo-only capture hook (not part of the addon). Runs the shop scene in a real window,
## grabs the viewport texture after every drawn frame with a wall-clock timestamp, and
## drives the scene with real mouse events.
##
##   godot --path godot --resolution 1600x900 --script tools/video/godot/capture_shop.gd -- OUTDIR MODE
##
## MODE "live": uses the model (key from env). MODE "offline": replays shop.stream.json.
## Writes OUTDIR/frames/NNNNN.png, OUTDIR/frames.txt (ffconcat), OUTDIR/stream.txt, OUTDIR/timing.json.
extends SceneTree

var out_dir := ""
var mode := "live"
var frames := []          # [{ "t": ms, "file": name }]
var t0 := 0
var shop: Control
var surface: OpenUISurface
var step := 0
var step_t := 0
var gen_start := 0
var first_delta := -1
var gen_end := -1
var last_len := 0
var cursor: Control
var cursor_pos := Vector2(900, 500)
var tasks := []
var n := 0
var buys := 0
var timing := {}
var done := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	out_dir = args[0]
	mode = args[1] if args.size() > 1 else "live"
	DirAccess.make_dir_recursive_absolute(out_dir + "/frames")
	t0 = Time.get_ticks_msec()
	shop = load("res://demo/shop/shop.tscn").instantiate()
	root.add_child(shop)
	surface = shop.get_node("ShopPanel/Column/Surface")
	surface.record_stream = true
	surface.generation_started.connect(func(_p): gen_start = Time.get_ticks_msec())
	surface.generation_finished.connect(func(_s): gen_end = Time.get_ticks_msec())
	surface.generation_failed.connect(func(m): push_error("generation failed: " + m); gen_end = -2)
	# A pointer overlay so the real synthetic clicks are visible (the OS cursor is not in the viewport).
	var layer := CanvasLayer.new()
	layer.layer = 100
	cursor = Control.new()
	cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cursor.draw.connect(func():
		cursor.draw_circle(Vector2.ZERO, 14, Color(1, 1, 1, 0.35))
		cursor.draw_arc(Vector2.ZERO, 14, 0, TAU, 32, Color(0.18, 0.82, 0.6), 3.0))
	layer.add_child(cursor)
	root.add_child(layer)
	RenderingServer.frame_post_draw.connect(_grab)
	step_t = t0


func _grab() -> void:
	if frames.size() > 0 and Time.get_ticks_msec() - t0 - frames[-1]["t"] < (8 if surface.is_generating() else 30):
		return
	var img := root.get_texture().get_image()
	var name := "%05d.png" % n
	var path := out_dir + "/frames/" + name
	frames.append({"t": Time.get_ticks_msec() - t0, "file": name})
	n += 1
	tasks.append(WorkerThreadPool.add_task(func(): img.save_png(path)))


func _move_to(p: Vector2) -> void:
	cursor_pos = p
	cursor.position = p
	cursor.queue_redraw()
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	root.push_input(e)


func _click(c: Control) -> void:
	var p := c.get_global_rect().get_center()
	_move_to(p)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = p
		e.global_position = p
		e.pressed = pressed
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		root.push_input(e)


func _find_buttons(node: Node, text: String, out: Array) -> void:
	if node is Button and node.visible and node.text.strip_edges().to_lower() == text:
		out.append(node)
	for c in node.get_children():
		_find_buttons(c, text, out)


## Scroll the surface (as a player would) so the button is on screen.
func _reveal(c: Control) -> void:
	var n: Node = c.get_parent()
	while n != null and not (n is ScrollContainer):
		n = n.get_parent()
	if n != null:
		(n as ScrollContainer).ensure_control_visible(c)


func _next(s: int) -> void:
	step = s
	step_t = Time.get_ticks_msec()


func _process(_d: float) -> bool:
	var now := Time.get_ticks_msec()
	var el := now - step_t
	if surface.is_generating() and first_delta < 0 and surface.source.length() > 0 and gen_start > 0:
		first_delta = now
	match step:
		0:  # idle title frame
			if el > 1500:
				_move_to(Vector2(700, 520))
				_next(1)
		1:  # glide to Talk, click
			if el > 900:
				_click(shop.get_node("TalkButton"))
				_next(2)
		2:  # wait for the stream to finish
			if gen_end != -1 or el > 70000:
				_next(3)
		3:
			if el > 2500:
				if mode == "offline" or gen_end == -2:
					_next(9)
				else:
					var b := []
					_find_buttons(surface, "buy", b)
					timing["buy_buttons"] = b.size()
					if b.is_empty():
						_next(9)
					else:
						_reveal(b[0])
						_next(31)
		31:
			if el > 900:
				var b := []
				_find_buttons(surface, "buy", b)
				_click(b[0])
				buys = 1
				_next(4)
		4:
			if el > 2500:
				var b := []
				_find_buttons(surface, "buy", b)
				if b.size() > 1:
					_reveal(b[1])
					_next(41)
				else:
					_next(5)
		41:
			if el > 900:
				var b := []
				_find_buttons(surface, "buy", b)
				_click(b[1])
				buys = 2
				_next(5)
		5:
			if el > 3000:
				_next(9)
		9:
			timing = timing.merged({"mode": mode, "gen_start_ms": gen_start - t0, "ttft_ms": first_delta - gen_start if first_delta > 0 else -1,
				"total_ms": gen_end - gen_start if gen_end > 0 else -1, "buys": buys, "gold_after": shop.gold,
				"source_chars": surface.source.length(), "errors": surface.get_errors().size(), "duration_ms": now - t0})
			_finish()
			return true
	return false


func _finish() -> void:
	for t in tasks:
		WorkerThreadPool.wait_for_task_completion(t)
	var f := FileAccess.open(out_dir + "/frames.txt", FileAccess.WRITE)
	f.store_line("ffconcat version 1.0")
	for i in frames.size():
		var d: float = (frames[i + 1]["t"] - frames[i]["t"]) / 1000.0 if i + 1 < frames.size() else 0.05
		f.store_line("file 'frames/%s'" % frames[i]["file"])
		f.store_line("duration %.4f" % d)
	f.store_line("file 'frames/%s'" % frames[-1]["file"])
	f.close()
	FileAccess.open(out_dir + "/stream.txt", FileAccess.WRITE).store_string(surface.source)
	FileAccess.open(out_dir + "/recording.json", FileAccess.WRITE).store_string(JSON.stringify(surface.last_recording))
	timing["frames"] = frames.size()
	FileAccess.open(out_dir + "/timing.json", FileAccess.WRITE).store_string(JSON.stringify(timing, "  "))
	quit(0)
