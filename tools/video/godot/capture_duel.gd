## Demo-only capture hook (not part of the addon). Runs the Ridgeline Duel scene in a real window,
## grabs the viewport after every drawn frame with wall-clock timestamps, and plays like a user with
## real synthetic mouse events: types the prompt, presses Ask, drags the generated sliders, picks a
## weapon and presses the generated Fire button.
##
##   godot --path godot --resolution 1600x900 --script tools/video/godot/capture_duel.gd -- OUTDIR
## Env: NEBIUS_API_KEY (live), DUEL_SEED, DUEL_ENEMY_HP.
extends SceneTree

const PROMPT := "Build me a battle HUD with a weapon picker, angle and power sliders and a Fire button"
const MAX_SECONDS := 95.0

var out_dir := ""
var frames := []
var t0 := 0
var duel: Control
var game: DuelMatch
var surface: OpenUISurface
var cursor: Control
var tasks := []
var n := 0
var log := {"marks": {}}
var gen_start := 0
var first_delta := -1
var gen_end := -1
var first_rec: Array = []


func _initialize() -> void:
	out_dir = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(out_dir + "/frames")
	t0 = Time.get_ticks_msec()
	duel = load("res://demo/artillery/duel.tscn").instantiate()
	root.add_child(duel)
	surface = duel.get_node("Panel/Column/Surface")
	surface.record_stream = true
	surface.generation_started.connect(func(_p):
		if gen_start == 0:
			gen_start = Time.get_ticks_msec())
	surface.generation_finished.connect(func(_s):
		if gen_end == -1:
			gen_end = Time.get_ticks_msec())
	surface.generation_failed.connect(func(m): push_error("generation failed: " + m); gen_end = -2)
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
	_play.call_deferred()


func _grab() -> void:
	if frames.size() > 0 and Time.get_ticks_msec() - t0 - frames[-1]["t"] < (8 if surface.is_generating() else 30):
		return
	var img := root.get_texture().get_image()
	var name := "%05d.png" % n
	var path := out_dir + "/frames/" + name
	frames.append({"t": Time.get_ticks_msec() - t0, "file": name})
	n += 1
	tasks.append(WorkerThreadPool.add_task(func(): img.save_png(path)))


func _now() -> float:
	return (Time.get_ticks_msec() - t0) / 1000.0


func _mark(k: String) -> void:
	log["marks"][k] = snappedf(_now(), 0.01)


func _wait(sec: float) -> void:
	var end := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < end:
		await process_frame


func _until(cond: Callable, timeout: float) -> bool:
	var end := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > end:
			return false
		await process_frame
	return true


func _move_to(p: Vector2) -> void:
	cursor.position = p
	cursor.queue_redraw()
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	root.push_input(e)


func _glide(to: Vector2, sec := 0.5) -> void:
	var from := cursor.position
	var steps := int(sec * 30.0)
	for i in range(1, steps + 1):
		_move_to(from.lerp(to, ease(float(i) / steps, -2.0)))
		await _wait(1.0 / 30.0)


func _press(p: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = p
	e.global_position = p
	e.pressed = pressed
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(e)


func _click_at(p: Vector2) -> void:
	await _glide(p, 0.45)
	_press(p, true)
	await _wait(0.08)
	_press(p, false)


func _click(c: Control) -> void:
	await _click_at(c.get_global_rect().get_center())


func _find_all(node: Node, pred: Callable, out: Array) -> void:
	if pred.call(node):
		out.append(node)
	for c in node.get_children():
		_find_all(c, pred, out)


func _visible(c: Node) -> bool:
	return c is CanvasItem and (c as CanvasItem).is_visible_in_tree()


func _slider_for(is_angle: bool) -> Slider:
	var a := []
	_find_all(surface, func(x): return x is HSlider and _visible(x), a)
	for s in a:
		if (s.max_value >= 150.0) == is_angle:
			return s
	return null


func _set_slider(s: Slider, target: float) -> void:
	var r := s.get_global_rect()
	var f := clampf((target - s.min_value) / (s.max_value - s.min_value), 0.0, 1.0)
	var p := Vector2(r.position.x + 8.0 + f * (r.size.x - 16.0), r.position.y + r.size.y * 0.5)
	await _click_at(p)
	# The grabber inset puts a click a few units off: finish with real arrow-key presses, as a player would.
	s.grab_focus()
	for i in 14:
		if absf(s.value - target) < s.step * 0.5:
			break
		for pressed in [true, false]:
			var e := InputEventKey.new()
			e.keycode = KEY_RIGHT if s.value < target else KEY_LEFT
			e.physical_keycode = e.keycode
			e.pressed = pressed
			root.push_input(e)
		await _wait(0.05)


func _pick_weapon(wname: String) -> bool:
	var a := []
	_find_all(surface, func(x): return (x is BaseButton or x is OptionButton) and _visible(x), a)
	for b in a:
		if b is OptionButton:
			for i in b.item_count:
				if b.get_item_text(i).to_lower().contains(wname):
					await _click(b)
					b.select(i)
					b.item_selected.emit(i)
					return true
		elif b is BaseButton and b.has_method("get_text") and String(b.text).to_lower().contains(wname) and not String(b.text).to_lower().contains("fire"):
			await _click(b)
			return true
	return false


func _fire_button() -> Button:
	var a := []
	_find_all(surface, func(x): return x is Button and _visible(x) and String(x.text).to_lower().contains("fire"), a)
	return a[0] if a.size() > 0 else null


## The aim a player with a good eye would pick against the enemy for a plain shell.
func _best_aim() -> Vector2:
	var me: Dictionary = game.tanks[0]
	var foe := Vector2(game.tanks[1]["x"], game.tanks[1]["y"] - DuelMatch.TANK_CENTER_DY)
	var best := Vector2(55, 70)
	var best_d := INF
	for a in range(25, 86, 1):
		for p in range(25, 101, 1):
			var d := game.simulate_impact(me, float(a), float(p)).distance_to(foe)
			if d < best_d:
				best_d = d
				best = Vector2(a, p)
	return best


func _play() -> void:
	await _wait(1.2)
	game = duel.game
	_mark("start")
	var prompt: LineEdit = duel.get_node("Panel/Column/PromptBar/Prompt")
	var ask: Button = duel.get_node("Panel/Column/PromptBar/Ask")
	await _click(prompt)
	prompt.text = ""
	for i in PROMPT.length():
		prompt.text = PROMPT.substr(0, i + 1)
		prompt.caret_column = i + 1
		await _wait(0.035)
	await _wait(0.4)
	_mark("ask")
	await _click(ask)
	await _until(func(): return gen_end != -1, 70.0)
	_mark("hud_done")
	first_rec = surface.last_recording.duplicate(true)  # the HUD generation, before the between-rounds edit
	log["hud_ok"] = gen_end > 0
	await _wait(2.2)
	var shots := 0
	var weapons := ["splitter", "pebble", "pebble", "pebble", "pebble"]
	while game.phase != "round_over" and shots < 5 and _now() < MAX_SECONDS - 12.0:
		await _until(func(): return game.phase == "aiming" and game.turn == 0, 30.0)
		var aim := _best_aim()
		_mark("aim%d" % shots)
		var sa := _slider_for(true)
		var sp := _slider_for(false)
		if sa == null or sp == null:
			log["error"] = "sliders not found"
			break
		await _set_slider(sa, aim.x)
		await _set_slider(sp, aim.y)
		if not await _pick_weapon(weapons[shots]):
			log["weapon_pick_failed_%d" % shots] = true
		await _wait(0.5)
		var fb := _fire_button()
		if fb == null:
			log["error"] = "no fire button"
			break
		log["aim_%d" % shots] = {"angle": game.tanks[0]["angle"], "power": game.tanks[0]["power"], "slider_angle": sa.value, "slider_power": sp.value}
		await _click(fb)
		_mark("fire%d" % shots)
		shots += 1
		await _until(func(): return game.phase != "flying", 20.0)
		await _wait(1.5)
	await _until(func(): return game.phase == "round_over" or game.phase == "aiming", 20.0)
	await _wait(3.5)
	_mark("end")
	_finish()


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
	FileAccess.open(out_dir + "/recording.json", FileAccess.WRITE).store_string(JSON.stringify(first_rec))
	log["gen_start_ms"] = gen_start - t0
	log["ttft_ms"] = (first_rec[0]["t"] if first_rec.size() > 0 else -1)
	log["total_ms"] = gen_end - gen_start if gen_end > 0 else -1
	log["source_chars"] = surface.source.length()
	log["errors"] = surface.get_errors().size()
	log["final"] = {"phase": game.phase, "winner": game.winner, "hp": [game.tanks[0]["hp"], game.tanks[1]["hp"]], "coins": game.coins, "round": game.round_no}
	log["frames"] = frames.size()
	log["duration_s"] = _now()
	FileAccess.open(out_dir + "/timing.json", FileAccess.WRITE).store_string(JSON.stringify(log, "  "))
	quit(0)
