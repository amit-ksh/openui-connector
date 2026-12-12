## Draws Ridgeline Duel: layered hills, destructible ground, tanks, shells with trails, blasts,
## sparks and screen shake. Everything is flat vector shapes from `_draw`; no art assets.
class_name DuelView
extends Control

const SKY_TOP := Color("1f2a5a")
const SKY_LOW := Color("f4a66a")
const GROUND := Color("5a3d2b")
const GROUND_DEEP := Color("3a2619")
const GRASS := Color("7bd06a")
const TANK_COLORS := [Color("4fd1c5"), Color("f06a5c")]

var game: DuelMatch
var banner := ""
var _particles: Array = []
var _blasts: Array = []
var _shake := 0.0
var _time := 0.0
var _flash_tank := [0.0, 0.0]


func _ready() -> void:
	custom_minimum_size = Vector2(DuelMatch.W, DuelMatch.H)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Turn the game's events into particles, blasts and shake.
func consume(events: Array) -> void:
	for e in events:
		match e["type"]:
			"explosion":
				var p := Vector2(e["x"], e["y"])
				_blasts.append({"pos": p, "r": e["radius"], "t": 0.0})
				_shake = maxf(_shake, 6.0 + float(e["radius"]) * 0.22)
				for i in 30:
					var a := randf() * TAU
					var sp := randf_range(60.0, 320.0)
					_particles.append({"pos": p, "vel": Vector2(cos(a), sin(a) - 0.6) * sp, "life": randf_range(0.5, 1.1), "max": 1.1,
						"color": [Color("ffd166"), Color("ff9f43"), Color("ef476f")].pick_random(), "size": randf_range(2.0, 5.0), "grav": 300.0})
				for i in 14:
					_particles.append({"pos": p + Vector2(randf_range(-10, 10), randf_range(-6, 6)), "vel": Vector2(randf_range(-40, 40), randf_range(-120, -30)),
						"life": randf_range(0.8, 1.6), "max": 1.6, "color": Color(0.25, 0.22, 0.22, 0.7), "size": randf_range(6.0, 12.0), "grav": -20.0})
			"fire":
				_shake = maxf(_shake, 3.0)
				for i in 8:
					_particles.append({"pos": Vector2(e["x"], e["y"]), "vel": Vector2.from_angle(randf() * TAU) * randf_range(30, 120), "life": 0.35, "max": 0.35,
						"color": Color("ffe8a3"), "size": 3.0, "grav": 0.0})
			"damage":
				_flash_tank[e["tank"]] = 0.5
			"shield":
				_flash_tank[e["tank"]] = 0.5


func _process(delta: float) -> void:
	_time += delta
	_shake = maxf(0.0, _shake - delta * 22.0)
	for i in 2:
		_flash_tank[i] = maxf(0.0, _flash_tank[i] - delta)
	for i in range(_particles.size() - 1, -1, -1):
		var p: Dictionary = _particles[i]
		p["life"] -= delta
		if p["life"] <= 0.0:
			_particles.remove_at(i)
			continue
		p["vel"].y += p["grav"] * delta
		p["pos"] += p["vel"] * delta
	for i in range(_blasts.size() - 1, -1, -1):
		_blasts[i]["t"] += delta
		if _blasts[i]["t"] > 0.45:
			_blasts.remove_at(i)
	queue_redraw()


func _draw() -> void:
	if game == null:
		return
	var off := Vector2.ZERO
	if _shake > 0.0:
		off = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake
	draw_set_transform(off)
	_draw_sky()
	_draw_terrain()
	for i in 2:
		_draw_tank(i)
	for s in game.shots:
		_draw_shot(s)
	for b in _blasts:
		var k: float = b["t"] / 0.45
		draw_circle(b["pos"], b["r"] * (0.6 + k * 0.9), Color(1.0, 0.85, 0.4, 0.55 * (1.0 - k)))
		draw_arc(b["pos"], b["r"] * (0.5 + k * 1.2), 0, TAU, 40, Color(1, 1, 1, 0.8 * (1.0 - k)), 3.0)
	for p in _particles:
		var c: Color = p["color"]
		c.a *= clampf(p["life"] / p["max"], 0.0, 1.0)
		draw_circle(p["pos"], p["size"], c)
	draw_set_transform(Vector2.ZERO)
	_draw_text()


func _draw_sky() -> void:
	var w := DuelMatch.W
	var h := DuelMatch.H
	var pts := PackedVector2Array([Vector2(-20, -20), Vector2(w + 20, -20), Vector2(w + 20, h), Vector2(-20, h)])
	draw_polygon(pts, PackedColorArray([SKY_TOP, SKY_TOP, SKY_LOW, SKY_LOW]))
	draw_circle(Vector2(w * 0.78, h * 0.3), 70.0, Color(1.0, 0.93, 0.7, 0.9))
	draw_circle(Vector2(w * 0.78, h * 0.3), 110.0, Color(1.0, 0.93, 0.7, 0.12))
	# three ranges of far hills
	var layers := [[0.52, 70.0, 0.006, Color("3b3f7a")], [0.58, 55.0, 0.009, Color("2f5d78")], [0.64, 40.0, 0.013, Color("2a7a72")]]
	for L in layers:
		var poly := PackedVector2Array()
		for x in range(-20, int(w) + 40, 20):
			poly.append(Vector2(x, h * L[0] + sin(x * L[2] + L[1]) * L[1] * 0.5 + sin(x * L[2] * 2.3) * L[1] * 0.2))
		poly.append(Vector2(w + 20, h))
		poly.append(Vector2(-20, h))
		draw_colored_polygon(poly, L[3])



func _draw_terrain() -> void:
	var t := game.terrain
	var poly := PackedVector2Array()
	for i in t.top.size():
		poly.append(Vector2(i * DuelTerrain.STEP, t.top[i]))
	var line := poly.duplicate()
	poly.append(Vector2(t.width, t.height))
	poly.append(Vector2(0, t.height))
	draw_polygon(poly, PackedColorArray([GROUND]))
	# a darker lower band for depth
	var deep := PackedVector2Array()
	for i in t.top.size():
		deep.append(Vector2(i * DuelTerrain.STEP, t.top[i] + 46.0))
	deep.append(Vector2(t.width, t.height))
	deep.append(Vector2(0, t.height))
	draw_polygon(deep, PackedColorArray([GROUND_DEEP]))
	draw_polyline(line, GRASS, 5.0)


func _draw_tank(i: int) -> void:
	var t: Dictionary = game.tanks[i]
	if int(t["hp"]) <= 0:
		return
	var col: Color = TANK_COLORS[i]
	if _flash_tank[i] > 0.0 and int(_flash_tank[i] * 20.0) % 2 == 0:
		col = Color.WHITE
	var x: float = t["x"]
	var y: float = t["y"]
	var slope := atan2(game.terrain.surface_y(x + 14.0) - game.terrain.surface_y(x - 14.0), 28.0)
	draw_set_transform_matrix(Transform2D(slope, Vector2(x, y)).scaled_local(Vector2(1.6, 1.6)))
	draw_rect(Rect2(-24, -10, 48, 12), Color("22222e"), true)  # tracks
	draw_rect(Rect2(-24, -10, 48, 12), Color("55556a"), false, 2.0)
	draw_colored_polygon(PackedVector2Array([Vector2(-20, -10), Vector2(-14, -22), Vector2(14, -22), Vector2(20, -10)]), col)
	draw_circle(Vector2(0, -22), 9.0, col.darkened(0.2))
	var a := deg_to_rad(float(t["angle"])) - slope
	draw_line(Vector2(0, -22), Vector2(0, -22) + Vector2(cos(a), -sin(a)) * 30.0, col.darkened(0.35), 6.0)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	if int(t["shield"]) > 0:
		draw_arc(Vector2(x, y - 22), 42.0, 0, TAU, 32, Color(0.6, 0.9, 1.0, 0.7), 3.0)
	# hit points
	var hp := float(t["hp"]) / DuelMatch.MAX_HP
	draw_rect(Rect2(x - 26, y - 78, 52, 7), Color(0, 0, 0, 0.55), true)
	draw_rect(Rect2(x - 26, y - 78, 52 * hp, 7), Color("7bd06a") if hp > 0.4 else Color("ef476f"), true)
	if i == game.turn and game.phase == "aiming":
		draw_colored_polygon(PackedVector2Array([Vector2(x - 7, y - 102), Vector2(x + 7, y - 102), Vector2(x, y - 90)]), Color.WHITE)


func _draw_shot(s: Dictionary) -> void:
	var trail: Array = s["trail"]
	var n := trail.size()
	var from := maxi(0, n - 70)
	for k in range(from + 1, n):
		var f := float(k - from) / float(n - from)
		draw_line(trail[k - 1], trail[k], Color(1.0, 0.9, 0.6, 0.65 * f), 1.0 + 3.0 * f)
	draw_circle(s["pos"], 5.5, Color("fff1c1"))
	draw_circle(s["pos"], 9.0, Color(1.0, 0.8, 0.4, 0.3))


func _draw_text() -> void:
	var font := ThemeDB.fallback_font
	var msg := banner
	if msg != "":
		var sz := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 28)
		draw_rect(Rect2(DuelMatch.W * 0.5 - sz.x * 0.5 - 16, 18, sz.x + 32, 46), Color(0, 0, 0, 0.45), true)
		draw_string(font, Vector2(DuelMatch.W * 0.5 - sz.x * 0.5, 50), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color.WHITE)
	if game.phase == "round_over":
		var won := game.winner == 0
		var big := "VICTORY" if won else "DEFEAT"
		var col := Color("7bd06a") if won else Color("ef476f")
		var sz := font.get_string_size(big, HORIZONTAL_ALIGNMENT_LEFT, -1, 96)
		draw_rect(Rect2(0, DuelMatch.H * 0.30, DuelMatch.W, 170), Color(0, 0, 0, 0.5), true)
		draw_string(font, Vector2(DuelMatch.W * 0.5 - sz.x * 0.5, DuelMatch.H * 0.30 + 105), big, HORIZONTAL_ALIGNMENT_LEFT, -1, 96, col)
		var sub := "Round %d  -  you %d : %d enemy" % [game.round_no, game.wins[0], game.wins[1]]
		var s2 := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 28)
		draw_string(font, Vector2(DuelMatch.W * 0.5 - s2.x * 0.5, DuelMatch.H * 0.30 + 152), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color.WHITE)
