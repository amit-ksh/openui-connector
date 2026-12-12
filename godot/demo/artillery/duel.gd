## Ridgeline Duel: a turn-based artillery duel whose battle HUD is written by a model.
## The game (DuelMatch) and the tools (DuelTools) are plain classes under core/. This scene
## draws the game, runs the opponent, and hands the model four tools through OpenUISurface:
## get_state, set_aim, fire, buy, next_round. The HUD, sliders, weapon picker and shop are
## all generated; pressing the generated Fire button really fires the game's gun.
##
## Runs with no API key: the surface replays duel.stream.json.
extends Control

const AI_THINK_SECONDS := 1.6

var game: DuelMatch
var tools: DuelTools
var seed_value := 7
var _ai_wait := 0.0
var _shop_asked_round := -1

@onready var _view: DuelView = $View
@onready var _surface: OpenUISurface = $Panel/Column/Surface
@onready var _status: Label = $Panel/Column/Status
@onready var _prompt: LineEdit = $Panel/Column/PromptBar/Prompt
@onready var _ask: Button = $Panel/Column/PromptBar/Ask


func _ready() -> void:
	theme = DuelTheme.make()
	var seed_env := OS.get_environment("DUEL_SEED")
	if seed_env.is_valid_int():
		seed_value = seed_env.to_int()
	game = DuelMatch.new(seed_value)
	var hp_env := OS.get_environment("DUEL_ENEMY_HP")  # demo knob: start the enemy weakened (video capture)
	if hp_env.is_valid_int():
		game.tanks[1]["hp"] = clampi(hp_env.to_int(), 1, DuelMatch.MAX_HP)
	tools = DuelTools.new(game)
	_view.game = game
	_register_tools()
	_surface.extra_rules = _rules()
	_surface.generation_started.connect(func(_p: String) -> void: _status.text = "Writing the HUD...")
	_surface.generation_finished.connect(func(_s: String) -> void: _status.text = "")
	_surface.generation_failed.connect(func(m: String) -> void: _status.text = "Failed: " + m)
	_ask.pressed.connect(_on_ask)
	_prompt.text_submitted.connect(func(_t: String) -> void: _on_ask())


func _on_ask() -> void:
	var text := _prompt.text.strip_edges()
	if text != "":
		_surface.generate(text)
		_prompt.clear()
		_prompt.placeholder_text = "Ask the model to change the HUD"


func _process(delta: float) -> void:
	game.step(delta)
	_view.consume(game.drain_events())
	_run_turns(delta)
	_view.banner = _banner()


func _run_turns(delta: float) -> void:
	if game.phase == "aiming" and game.turn == 1:
		_ai_wait += delta
		if _ai_wait >= AI_THINK_SECONDS:
			_ai_wait = 0.0
			game.ai_act()
	else:
		_ai_wait = 0.0
	if game.phase == "round_over" and _shop_asked_round != game.round_no and _surface.source != "" and not _surface.is_generating():
		_shop_asked_round = game.round_no
		_surface.generate("The round is over. Edit the HUD: show who won, my coins, a small weapon shop (a Buy button per weapon with its price) and a Next round button.")


func _banner() -> String:
	match game.phase:
		"flying":
			return "Shell away..."
		"round_over":
			return "Round over"
		_:
			if game.turn == 0:
				return "Your turn  -  wind %s" % _wind_text()
			return "Enemy is aiming  -  wind %s" % _wind_text()


func _wind_text() -> String:
	if game.wind == 0:
		return "calm"
	return "%d %s" % [absi(game.wind), "east" if game.wind > 0 else "west"]


# ── Tools ───────────────────────────────────────────────────────────────────

func _register_tools() -> void:
	var weapon_ids := {"type": "string", "enum": DuelWeapons.IDS}
	_surface.register_tool("get_state", tools.get_state, {
		"description": "Read the whole game: whose turn it is, wind, your hp, the enemy's hp, your current angle and power, coins, and every weapon with how many shells you have. Use it as a Query with a 1 second refresh for live readouts, e.g. st = Query(\"get_state\", {}, {your_hp: 100, enemy_hp: 100, wind: 0, coins: 0, turn: \"you\", weapons: []}, 1). wind is -9..9: negative blows left (west), positive blows right (east). turn is \"you\" or \"enemy\". phase is \"aiming\", \"flying\" or \"round_over\".",
		"outputSchema": {"type": "object", "properties": {
			"phase": {"type": "string"}, "turn": {"type": "string"}, "round": {"type": "number"}, "wind": {"type": "number"},
			"your_hp": {"type": "number"}, "your_shield": {"type": "number"}, "angle": {"type": "number"}, "power": {"type": "number"},
			"enemy_hp": {"type": "number"}, "coins": {"type": "number"}, "wins": {"type": "number"}, "losses": {"type": "number"},
			"winner": {"type": "string"}, "last_shot": {"type": "string"},
			"weapons": {"type": "array", "items": {"type": "object", "properties": {
				"id": {"type": "string"}, "name": {"type": "string"}, "blurb": {"type": "string"},
				"count": {"type": "number"}, "unlimited": {"type": "boolean"}, "price": {"type": "number"}}}}}}})
	_surface.register_tool("set_aim", tools.set_aim, {
		"description": "Point your gun without firing. angle is 0 to 180 degrees (0 = right, 90 = straight up, 180 = left; your tank is on the left so 30..70 aims at the enemy). power is 5 to 100. Example: {\"angle\": 55, \"power\": 70}. Fails if it is not your turn.",
		"inputSchema": {"type": "object", "properties": {"angle": {"type": "number", "minimum": 0, "maximum": 180}, "power": {"type": "number", "minimum": 5, "maximum": 100}}, "required": ["angle", "power"]},
		"outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}, "angle": {"type": "number"}, "power": {"type": "number"}}}},
		OpenUISurface.RISK_LOW)
	_surface.register_tool("fire", tools.fire, {
		"description": "Fire a weapon on your turn. Pass the aim too so one button aims and fires: {\"weapon\": \"pebble\", \"angle\": 55, \"power\": 70}. weapon is one of pebble (unlimited), splitter, digger, bouncer, ember, shield; the others have limited shells (see get_state). shield fires nothing: it absorbs the next 30 damage. Fails if the weapon is used up or it is not your turn.",
		"inputSchema": {"type": "object", "properties": {"weapon": weapon_ids, "angle": {"type": "number", "minimum": 0, "maximum": 180}, "power": {"type": "number", "minimum": 5, "maximum": 100}}, "required": ["weapon"]},
		"outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}, "weapon": {"type": "string"}, "message": {"type": "string"}}}},
		OpenUISurface.RISK_MEDIUM)
	_surface.register_tool("buy", tools.buy, {
		"description": "Buy one more shell of a weapon with coins. Only works between rounds (phase \"round_over\"). Example: {\"weapon\": \"splitter\"}. Prices are in get_state weapons[].price.",
		"inputSchema": {"type": "object", "properties": {"weapon": weapon_ids}, "required": ["weapon"]},
		"outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}, "coins": {"type": "number"}, "count": {"type": "number"}}}},
		OpenUISurface.RISK_MEDIUM)
	_surface.register_tool("next_round", tools.next_round, {
		"description": "Start the next round on fresh ground. Only works when the round is over. No arguments.",
		"outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}, "round": {"type": "number"}}}},
		OpenUISurface.RISK_LOW)


func _rules() -> String:
	return "This is the battle HUD of a turn-based tank duel; you are the player on the left. The panel is about 560 px wide and only a little taller than a phone, so keep it compact (small gaps, no big headings). " \
		+ "Show, refreshed every second from get_state: your HP, the enemy's HP, the wind (say 'east' or 'west' with its strength), the round, your coins and whose turn it is. " \
		+ "Give me an Angle slider (0 to 180) and a Power slider (5 to 100), each with its live number, and a weapon picker built from get_state weapons showing each name and how many shells are left (pebble is unlimited). " \
		+ "A big primary Fire button must call fire with the chosen weapon and the slider values in ONE call. Make the Fire button's action also refresh the state. " \
		+ "A statement cannot see an @Each loop variable, so write each weapon Button inline inside the @Each call itself, e.g. @Each(st.weapons, \"w\", Button(w.name + \" x\" + w.count, Action([@Set($weapon, w.id)]), \"secondary\")), and show it as a row of buttons. " \
		+ "Use ONLY the registered tools for game state; never invent numbers."
