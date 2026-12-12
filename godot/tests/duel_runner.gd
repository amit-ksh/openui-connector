## Headless checks for the Ridgeline Duel demo core: terrain carving, projectile physics, wind,
## turn logic, the opponent, and the model-facing tool validation.
##
##   godot --headless --path godot --script res://tests/duel_runner.gd
extends SceneTree

var _passed := 0
var _failed := 0


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL ", what)


func _init() -> void:
	_main.call_deferred()


func _main() -> void:
	_run()
	await _scene_test()
	print("duel %d/%d" % [_passed, _passed + _failed])
	quit(1 if _failed > 0 else 0)


## The scene end to end: a model-style fire tool call really fires, the shell lands, the opponent answers.
func _scene_test() -> void:
	var duel: Control = load("res://demo/artillery/duel.tscn").instantiate()
	root.add_child(duel)
	await process_frame
	await process_frame
	_check(duel.game != null and duel.tools != null, "duel scene builds its game")
	var res: Variant = duel.tools.fire({"weapon": "pebble", "angle": 55, "power": 66})
	_check(not _is_err(res) and duel.game.phase == "flying", "firing through the tools fires the scene's gun")
	var t_start := Time.get_ticks_msec()
	var t := 0.0
	while t < 20.0 and duel.game.last_result.get("by") != "enemy" and duel.game.phase != "round_over":
		await process_frame
		t = (Time.get_ticks_msec() - t_start) / 1000.0
	_check(duel.game.last_result.get("by") == "enemy", "the opponent answered with its own shot (%.1fs)" % t)
	# The recorded HUD replays offline (no key) into a clean program with a Fire button.
	var surf: OpenUISurface = duel.get_node("Panel/Column/Surface")
	if OUIProviders.resolve_api_key("", surf.provider) == "":
		var done := [false]
		surf.generation_finished.connect(func(_s: String) -> void: done[0] = true)
		surf.offline_speed = 20.0
		surf.generate("Build my battle HUD")
		t_start = Time.get_ticks_msec()
		t = 0.0
		while t < 15.0 and not done[0]:
			await process_frame
			t = (Time.get_ticks_msec() - t_start) / 1000.0
		_check(done[0] and surf.get_errors().is_empty() and surf.source.contains("Mutation(\"fire\""), "the recorded HUD replays offline without errors and wires Fire to the fire tool")
	duel.queue_free()
	await process_frame


func _is_err(v: Variant) -> bool:
	return v is OUIRuntime.ToolError


## Run the simulation until the shot and tank settling are done (max 30 simulated seconds).
func _settle(m: DuelMatch) -> void:
	var t := 0.0
	while m.step(1.0 / 60.0) and t < 30.0:
		t += 1.0 / 60.0


func _run() -> void:
	# Terrain
	var terr := DuelTerrain.new(1000.0, 900.0)
	var y0 := terr.surface_y(500.0)
	_check(terr.carve(500.0, y0, 40.0) > 0, "carve changes columns")
	_check(terr.surface_y(500.0) > y0 + 30.0, "carve lowers the surface at the centre")
	_check(absf(terr.surface_y(700.0) - y0) < 0.01, "carve leaves distant ground alone")
	var depth := terr.surface_y(500.0)
	terr.carve(500.0, y0 - 100.0, 20.0)
	_check(terr.surface_y(500.0) == depth, "a shape fully above the ground carves nothing")
	var ell := DuelTerrain.new(1000.0, 900.0)
	var ey := ell.surface_y(300.0)
	ell.carve(300.0, ey, 60.0, 15.0)
	_check(ell.surface_y(300.0) - ey > 12.0 and ell.surface_y(300.0) - ey < 16.0, "ellipse crater is wide and shallow")
	var g1 := DuelTerrain.new()
	g1.generate(_rng(7))
	var g2 := DuelTerrain.new()
	g2.generate(_rng(7))
	var g3 := DuelTerrain.new()
	g3.generate(_rng(8))
	_check(g1.top == g2.top and g1.top != g3.top, "terrain generation is seeded")

	# Match setup and determinism
	var a := DuelMatch.new(42)
	var b := DuelMatch.new(42)
	_check(a.terrain.top == b.terrain.top and a.wind == b.wind, "same seed, same round")
	_check(a.phase == "aiming" and a.turn == 0 and a.tanks[0]["hp"] == 100, "round starts on the player's turn")
	var gy: float = a.terrain.surface_y(a.tanks[0]["x"])
	_check(absf(a.tanks[0]["y"] - gy) < 0.01, "tank starts on the ground")

	# Projectile physics: no wind, 45 degrees on flat ground comes down near v^2/g away
	var f := DuelMatch.new(1)
	f.wind = 0
	f.terrain.top.fill(600.0)
	f.tanks[0]["y"] = 600.0
	var landing := f.simulate_impact(f.tanks[0], 45.0, 60.0)
	var v := 60.0 * DuelMatch.SPEED_PER_POWER
	_check(absf((landing.x - f.tanks[0]["x"]) - v * v / DuelMatch.GRAVITY) < 90.0, "45 degree range is about v^2/g")
	f.wind = 9
	var windy := f.simulate_impact(f.tanks[0], 45.0, 60.0)
	f.wind = -9
	var calm := f.simulate_impact(f.tanks[0], 45.0, 60.0)
	_check(windy.x > landing.x + 5.0 and calm.x < landing.x - 5.0, "wind pushes the shell with it")

	# Firing: crater, turn change, wind re-roll
	var m := DuelMatch.new(5)
	m.wind = 0
	m.set_aim(50.0, 55.0)
	var before := m.terrain.top.duplicate()
	_check(m.fire("pebble") == "" and m.phase == "flying", "fire starts a shot")
	_check(m.fire("pebble") != "", "cannot fire again while a shell is in flight")
	_settle(m)
	_check(m.terrain.top != before, "the shell carved a crater")
	_check(m.phase == "aiming" and m.turn == 1, "turn passes to the opponent after the shot")
	var evs := m.drain_events()
	var types := evs.map(func(e): return e["type"])
	_check("fire" in types and ("explosion" in types or "miss" in types), "events report the shot")
	_check(m.can_fire("pebble", 0) != "", "can_fire refuses the wrong turn")

	# Weapons and stock
	var s := DuelMatch.new(9)
	s.wind = 0
	var n: int = s.tanks[0]["stock"]["splitter"]
	s.set_aim(60.0, 70.0)
	s.fire("splitter")
	_check(s.tanks[0]["stock"]["splitter"] == n - 1, "firing uses one shell")
	var saw_split := false
	var guard := 0
	while s.step(1.0 / 60.0) and guard < 3000:
		guard += 1
		for e in s.events:
			if e["type"] == "split":
				saw_split = true
		if s.shots.size() == 3:
			saw_split = true
	_check(saw_split, "splitter breaks into three shells")
	var sh := DuelMatch.new(3)
	_check(sh.fire("shield") == "" and sh.tanks[0]["shield"] == 30 and sh.turn == 1, "shield is a turn that adds absorb points")
	var d := DuelMatch.new(3)
	d.tanks[0]["stock"]["digger"] = 0
	_check(d.fire("digger") != "", "no shell left is refused")

	# Damage, shield absorption and the win
	var w := DuelMatch.new(11)
	w.tanks[1]["x"] = 500.0
	w.tanks[1]["y"] = w.terrain.surface_y(500.0)
	w._shot_damage = [0, 0]
	w._hurt(1, 30, 0)
	_check(w.tanks[1]["hp"] == 70 and w.coins == DuelMatch.START_COINS + 30, "damage reduces hp and pays coins")
	w.tanks[1]["shield"] = 20
	w._hurt(1, 30, 0)
	_check(w.tanks[1]["hp"] == 60 and w.tanks[1]["shield"] == 0, "shield absorbs first")
	w.tanks[1]["hp"] = 0
	w.phase = "flying"
	w._finish_turn()
	_check(w.phase == "round_over" and w.winner == 0 and w.wins[0] == 1, "killing the opponent wins the round")
	_check(w.coins >= DuelMatch.START_COINS + 30 + DuelMatch.WIN_BONUS, "winning pays a bonus")

	# Shop between rounds
	var coins_before := w.coins
	_check(w.buy("splitter") == "" and w.coins == coins_before - 30 and w.tanks[0]["stock"]["splitter"] == 4, "buy spends coins and adds a shell")
	w.coins = 5
	_check(w.buy("digger") != "", "cannot buy without coins")
	var rno := w.round_no
	_check(w.next_round() == "" and w.round_no == rno + 1 and w.phase == "aiming" and w.tanks[1]["hp"] == 100, "next round resets hp and terrain, keeps stock")
	_check(w.buy("ember") != "", "the shop is closed during a round")

	# The opponent
	var ai := DuelMatch.new(21)
	ai.fire("shield")
	_check(ai.turn == 1, "setup: opponent's turn")
	var plan := ai.ai_plan()
	_check(plan["angle"] > 80.0 and plan["power"] >= 5.0 and DuelWeapons.is_weapon(plan["weapon"]), "ai plan is sane")
	var acted := ai.ai_act()
	_check(not acted.is_empty() and (ai.phase == "flying" or ai.turn == 0), "ai fires on its turn")
	# Over many tries the opponent lands near the player (it aims, with a little noise)
	var close := 0
	for i in 12:
		var g := DuelMatch.new(100 + i)
		g.wind = i - 6
		var p := g.ai_plan()
		var hit := g.simulate_impact(g.tanks[1], p["angle"], p["power"]).distance_to(Vector2(g.tanks[0]["x"], g.tanks[0]["y"]))
		if hit < 120.0:
			close += 1
	_check(close >= 8, "ai usually lands within 120 px of the player (%d/12)" % close)

	# Tools: validation, results, errors
	var tm := DuelMatch.new(33)
	var tools := DuelTools.new(tm)
	var st := tools.get_state({})
	_check(st["turn"] == "you" and st["your_hp"] == 100 and st["weapons"].size() == 6 and st["weapons"][0]["id"] == "pebble", "get_state reports the game")
	_check(_is_err(tools.set_aim({"angle": 200, "power": 50})), "angle above 180 is rejected")
	_check(_is_err(tools.set_aim({"angle": -1, "power": 50})), "negative angle is rejected")
	_check(_is_err(tools.set_aim({"angle": 45, "power": 500})), "power above 100 is rejected")
	_check(_is_err(tools.set_aim({"angle": "abc", "power": 50})), "non-numeric angle is rejected")
	_check(_is_err(tools.set_aim({})), "missing aim is rejected")
	var ok_aim: Variant = tools.set_aim({"angle": [70], "power": "80"})
	_check(not _is_err(ok_aim) and tm.tanks[0]["angle"] == 70.0 and tm.tanks[0]["power"] == 80.0, "a slider list and a numeric string are accepted")
	_check(_is_err(tools.fire({"weapon": "nuke"})), "unknown weapon is rejected")
	_check(_is_err(tools.fire({})), "missing weapon is rejected")
	_check(_is_err(tools.fire({"weapon": "pebble", "angle": 999})), "fire rejects a bad angle and fires nothing")
	_check(tm.phase == "aiming", "a rejected fire changes nothing")
	var fired: Variant = tools.fire({"weapon": "pebble", "angle": 55, "power": 66})
	_check(not _is_err(fired) and tm.phase == "flying" and tm.tanks[0]["power"] == 66.0, "fire aims and shoots in one call")
	_check(_is_err(tools.fire({"weapon": "pebble"})), "cannot fire while a shell is flying")
	_check(_is_err(tools.set_aim({"angle": 45, "power": 50})), "cannot aim while a shell is flying")
	_check(_is_err(tools.buy({"weapon": "splitter"})), "buy is refused mid-round")
	_check(_is_err(tools.next_round({})), "next_round is refused mid-round")
	tm.phase = "round_over"
	tm.winner = 0
	tm.coins = 100
	_check(_is_err(tools.buy({"weapon": "nuke"})), "buy rejects an unknown weapon")
	var bought: Variant = tools.buy({"weapon": "bouncer"})
	_check(not _is_err(bought) and bought["coins"] == 75 and bought["count"] == 3, "buy works between rounds")
	_check(not _is_err(tools.next_round({})) and tm.phase == "aiming", "next_round starts a fresh round")


func _rng(s: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = s
	return r
