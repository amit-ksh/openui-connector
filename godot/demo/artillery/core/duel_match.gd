## Rules and physics of Ridgeline Duel, a turn-based artillery duel. Plain GDScript with no nodes,
## no autoloads and no wall clock: given the same seed and the same calls it replays identically,
## so it is tested headless. The scene (duel.gd, duel_view.gd) only draws it and feeds it `step(dt)`.
##
## Coordinates: world pixels, x right, y DOWN. Angle: degrees, 0 = right, 90 = straight up,
## 180 = left. Power 5..100 sets the muzzle speed.
class_name DuelMatch
extends RefCounted

const W := 1000.0
const H := 900.0
const GRAVITY := 300.0
const SPEED_PER_POWER := 5.2
const WIND_ACCEL := 3.0        # px/s^2 per wind unit (wind is -9..9)
const TANK_R := 26.0
const TANK_CENTER_DY := 18.0  # height of a tank's middle above its ground point
const MAX_HP := 100
const FIXED_DT := 1.0 / 120.0
const SETTLE_SPEED := 260.0    # px/s a tank falls when the ground goes from under it
const MIN_ANGLE := 0.0
const MAX_ANGLE := 180.0
const MIN_POWER := 5.0
const MAX_POWER := 100.0
const SHIELD_POINTS := 30
const WIN_BONUS := 25
const START_COINS := 40

var seed_value := 0
var rng := RandomNumberGenerator.new()
var terrain: DuelTerrain
var tanks: Array = []        # [0] = player (left), [1] = AI (right)
var turn := 0
var phase := "aiming"        # "aiming" | "flying" | "round_over"
var wind := 0
var round_no := 0
var wins := [0, 0]
var coins := START_COINS
var shots: Array = []        # live projectiles
var events: Array = []       # drained by the view each frame
var last_result := {}        # what the most recent shot did, for get_state
var winner := -1
var _acc := 0.0
var _shot_damage := [0, 0]   # damage dealt this shot by [player, ai]


func _init(p_seed := 1) -> void:
	seed_value = p_seed
	rng.seed = p_seed
	var stock := DuelWeapons.starting_stock()
	for i in 2:
		tanks.append({"x": 0.0, "y": 0.0, "hp": MAX_HP, "shield": 0, "angle": 55.0 if i == 0 else 125.0,
			"power": 60.0, "stock": stock.duplicate()})
	start_round()


func start_round() -> void:
	round_no += 1
	terrain = DuelTerrain.new(W, H)
	terrain.generate(rng)
	for i in 2:
		var t: Dictionary = tanks[i]
		t["x"] = 140.0 if i == 0 else W - 140.0
		t["y"] = terrain.surface_y(t["x"])
		t["hp"] = MAX_HP
		t["shield"] = 0
	shots.clear()
	winner = -1
	turn = 0
	phase = "aiming"
	last_result = {}
	_roll_wind()


func _roll_wind() -> void:
	wind = rng.randi_range(-9, 9)


# ── Player actions (validated by DuelTools; these assume clean input) ───────

func set_aim(angle: float, power: float) -> void:
	var t: Dictionary = tanks[turn]
	t["angle"] = clampf(angle, MIN_ANGLE, MAX_ANGLE)
	t["power"] = clampf(power, MIN_POWER, MAX_POWER)


func can_fire(weapon: String, who := 0) -> String:
	if phase != "aiming":
		return "Wait: the shot is still in flight or the round is over."
	if turn != who:
		return "It is not your turn."
	var n: int = tanks[who]["stock"].get(weapon, 0)
	if n == 0:
		return "You have no %s left." % DuelWeapons.DEFS[weapon]["name"]
	return ""


## Fire `weapon` from the tank whose turn it is. Returns "" on success or an error message.
func fire(weapon: String) -> String:
	var err := can_fire(weapon, turn)
	if err != "":
		return err
	var t: Dictionary = tanks[turn]
	if t["stock"][weapon] > 0:
		t["stock"][weapon] -= 1
	_shot_damage = [0, 0]
	last_result = {"weapon": weapon, "by": "player" if turn == 0 else "enemy", "status": "in flight"}
	if weapon == "shield":
		t["shield"] = mini(int(t["shield"]) + SHIELD_POINTS, SHIELD_POINTS * 2)
		events.append({"type": "shield", "tank": turn})
		last_result["status"] = "shielded"
		_finish_turn()
		return ""
	var a := deg_to_rad(float(t["angle"]))
	var dir := Vector2(cos(a), -sin(a))
	var muzzle := Vector2(t["x"], t["y"] - 14.0) + dir * 26.0
	shots.append(_new_shot(muzzle, dir * float(t["power"]) * SPEED_PER_POWER, weapon, turn))
	events.append({"type": "fire", "x": muzzle.x, "y": muzzle.y, "weapon": weapon})
	phase = "flying"
	return ""


func _new_shot(pos: Vector2, vel: Vector2, weapon: String, owner: int, part := false) -> Dictionary:
	var d: Dictionary = DuelWeapons.DEFS[weapon]
	return {"pos": pos, "vel": vel, "weapon": weapon, "owner": owner, "age": 0.0, "bounces": 0,
		"radius": float(d["radius"]) * (0.8 if part else 1.0), "damage": int(d["damage"]) if not part else 16, "split": part, "trail": [pos]}


# ── Simulation ──────────────────────────────────────────────────────────────

## Advance the world. Returns true while something is still moving.
func step(dt: float) -> bool:
	_acc += dt
	var n := 0
	while _acc >= FIXED_DT and n < 60:
		_acc -= FIXED_DT
		n += 1
		_tick(FIXED_DT)
	return phase == "flying" or not _settled()


func _tick(dt: float) -> void:
	var i := shots.size() - 1
	while i >= 0:
		if _advance(shots[i], dt):
			shots.remove_at(i)
		i -= 1
	_settle_tanks(dt)
	if phase == "flying" and shots.is_empty() and _settled():
		_finish_turn()


## Move one projectile. Returns true when it is gone (exploded or left the world).
func _advance(p: Dictionary, dt: float) -> bool:
	p["age"] += dt
	var vel: Vector2 = p["vel"]
	vel.x += wind * WIND_ACCEL * dt
	vel.y += GRAVITY * dt
	var prev: Vector2 = p["pos"]
	var pos := prev + vel * dt
	p["vel"] = vel
	p["pos"] = pos
	if int(p["age"] * 120.0) % 3 == 0:
		(p["trail"] as Array).append(pos)
	if pos.x < -60.0 or pos.x > W + 60.0 or pos.y > H + 40.0 or p["age"] > 14.0:
		events.append({"type": "miss", "x": clampf(pos.x, 0.0, W), "y": minf(pos.y, H)})
		if last_result.get("status") == "in flight":
			last_result["status"] = "missed"
		return true
	if p["weapon"] == "splitter" and not p["split"] and vel.y > 0.0:
		for dx in [-75.0, 0.0, 75.0]:
			shots.append(_new_shot(pos, vel + Vector2(dx, 0.0), "splitter", p["owner"], true))
		events.append({"type": "split", "x": pos.x, "y": pos.y})
		return true
	# direct hit on a tank (not the shooter's own in the first moments)
	for ti in 2:
		if ti == p["owner"] and p["age"] < 0.5:
			continue
		var t: Dictionary = tanks[ti]
		if int(t["hp"]) > 0 and pos.distance_to(Vector2(t["x"], t["y"] - TANK_CENTER_DY)) < TANK_R:
			_explode(p, pos)
			return true
	if terrain.is_solid(pos.x, pos.y) and pos.x >= 0.0 and pos.x <= W:
		if p["weapon"] == "bouncer" and p["bounces"] < 2:
			p["bounces"] += 1
			p["pos"] = Vector2(pos.x, terrain.surface_y(pos.x) - 1.0)
			p["vel"] = Vector2(vel.x * 0.8, -absf(vel.y) * 0.55)
			events.append({"type": "bounce", "x": pos.x, "y": pos.y})
			return false
		_explode(p, pos)
		return true
	return false


func _explode(p: Dictionary, pos: Vector2) -> void:
	var r: float = p["radius"]
	var weapon: String = p["weapon"]
	if weapon == "ember" and not p["split"]:
		terrain.carve(pos.x, pos.y, r, 16.0)
	elif weapon == "digger" and not p["split"]:
		for k in 4:
			terrain.carve(pos.x, pos.y + k * 13.0, r)
	else:
		terrain.carve(pos.x, pos.y, r)
	events.append({"type": "explosion", "x": pos.x, "y": pos.y, "radius": r * (1.3 if weapon == "ember" else 1.0), "weapon": weapon})
	for ti in 2:
		var t: Dictionary = tanks[ti]
		if int(t["hp"]) <= 0:
			continue
		var d := pos.distance_to(Vector2(t["x"], t["y"] - TANK_CENTER_DY))
		var reach := r + TANK_R
		if weapon == "digger":
			reach += 24.0  # the deep blast shakes loose ground around it
		if d <= reach:
			var dmg := int(round(float(p["damage"]) * maxf(0.4, 1.0 - d / reach)))
			_hurt(ti, dmg, p["owner"])


func _hurt(ti: int, dmg: int, by: int) -> void:
	var t: Dictionary = tanks[ti]
	var absorbed := mini(int(t["shield"]), dmg)
	t["shield"] -= absorbed
	dmg -= absorbed
	t["hp"] = maxi(0, int(t["hp"]) - dmg)
	_shot_damage[by] += dmg
	if by == 0 and ti == 1:
		coins += dmg
	events.append({"type": "damage", "tank": ti, "amount": dmg, "absorbed": absorbed})


func _settle_tanks(dt: float) -> void:
	for t in tanks:
		var ground := terrain.surface_y(t["x"])
		if t["y"] < ground:
			t["y"] = minf(t["y"] + SETTLE_SPEED * dt, ground)


func _settled() -> bool:
	for t in tanks:
		if t["y"] < terrain.surface_y(t["x"]) - 0.01:
			return false
	return true


func _finish_turn() -> void:
	last_result["damage_dealt"] = _shot_damage[turn]
	if last_result.get("status") == "in flight":
		last_result["status"] = "hit" if _shot_damage[turn] > 0 else "missed"
	for i in 2:
		if int(tanks[i]["hp"]) <= 0:
			winner = 1 - i
	if winner >= 0:
		wins[winner] += 1
		if winner == 0:
			coins += WIN_BONUS
		phase = "round_over"
		events.append({"type": "round_over", "winner": winner})
		return
	turn = 1 - turn
	phase = "aiming"
	_roll_wind()


# ── Between rounds ──────────────────────────────────────────────────────────

func buy(weapon: String) -> String:
	if phase != "round_over":
		return "The shop is only open between rounds."
	if weapon == "pebble":
		return "Pebbles are free and unlimited."
	var price: int = DuelWeapons.DEFS[weapon]["price"]
	if coins < price:
		return "Not enough coins for %s: costs %d, you have %d." % [DuelWeapons.DEFS[weapon]["name"], price, coins]
	coins -= price
	tanks[0]["stock"][weapon] += 1
	return ""


func next_round() -> String:
	if phase != "round_over":
		return "The round is not over yet."
	start_round()
	return ""


# ── The opponent ────────────────────────────────────────────────────────────

## Where would a plain shell from `tank` land? (impact point; the same physics as `_advance`)
func simulate_impact(tank: Dictionary, angle: float, power: float, dt := 1.0 / 40.0) -> Vector2:
	var a := deg_to_rad(angle)
	var pos := Vector2(tank["x"], tank["y"] - 14.0) + Vector2(cos(a), -sin(a)) * 26.0
	var vel := Vector2(cos(a), -sin(a)) * power * SPEED_PER_POWER
	var age := 0.0
	while age < 14.0:
		age += dt
		vel.x += wind * WIND_ACCEL * dt
		vel.y += GRAVITY * dt
		pos += vel * dt
		if pos.x < -60.0 or pos.x > W + 60.0 or pos.y > H + 40.0:
			return pos
		if age > 0.5 and terrain.is_solid(pos.x, pos.y) and pos.x >= 0.0 and pos.x <= W:
			return pos
	return pos


## The opponent picks the aim that lands nearest the player, then misses a little (seeded noise).
func ai_plan() -> Dictionary:
	var me: Dictionary = tanks[1]
	var foe := Vector2(tanks[0]["x"], tanks[0]["y"])
	var best := {"angle": 125.0, "power": 60.0}
	var best_d := INF
	for a in range(100, 171, 3):
		for p in range(30, 101, 4):
			var d := simulate_impact(me, float(a), float(p)).distance_to(foe)
			if d < best_d:
				best_d = d
				best = {"angle": float(a), "power": float(p)}
	best["angle"] = clampf(best["angle"] + rng.randfn(0.0, 2.2), MIN_ANGLE, MAX_ANGLE)
	best["power"] = clampf(best["power"] + rng.randfn(0.0, 3.5), MIN_POWER, MAX_POWER)
	var pool := ["pebble", "pebble", "pebble"]
	for w in ["splitter", "bouncer", "ember", "digger"]:
		if int(tanks[1]["stock"][w]) > 0:
			pool.append(w)
	best["weapon"] = pool[rng.randi() % pool.size()]
	return best


## Take the opponent's turn: aim, then fire. Returns the plan used.
func ai_act() -> Dictionary:
	if phase != "aiming" or turn != 1:
		return {}
	var plan := ai_plan()
	set_aim(plan["angle"], plan["power"])
	fire(plan["weapon"])
	return plan


func drain_events() -> Array:
	var e := events
	events = []
	return e
