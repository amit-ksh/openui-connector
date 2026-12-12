## The tool layer between the model-written HUD and the game. Every argument is model-supplied,
## so each tool checks its inputs and answers with a ToolError that says how to fix the call.
## Plain RefCounted over a DuelMatch, so it is tested headless.
class_name DuelTools
extends RefCounted

var game: DuelMatch


func _init(m: DuelMatch) -> void:
	game = m


static func err(msg: String) -> OUIRuntime.ToolError:
	return OUIRuntime.ToolError.new(msg)


## A number, or the first number of a one-element list (a Slider's value is a list).
static func num(v: Variant) -> Variant:
	if typeof(v) == TYPE_ARRAY and (v as Array).size() > 0:
		v = (v as Array)[0]
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return float(v)
	if typeof(v) == TYPE_STRING and (v as String).is_valid_float():
		return (v as String).to_float()
	return null


func get_state(_args: Dictionary) -> Dictionary:
	var me: Dictionary = game.tanks[0]
	var foe: Dictionary = game.tanks[1]
	var weapons := []
	for id in DuelWeapons.IDS:
		var d: Dictionary = DuelWeapons.DEFS[id]
		var n: int = me["stock"][id]
		weapons.append({"id": id, "name": d["name"], "blurb": d["blurb"], "count": n if n >= 0 else 99, "unlimited": n < 0, "price": d["price"]})
	return {
		"phase": game.phase,
		"turn": "you" if game.turn == 0 else "enemy",
		"round": game.round_no,
		"wind": game.wind,
		"your_hp": me["hp"], "your_shield": me["shield"], "angle": roundi(me["angle"]), "power": roundi(me["power"]),
		"enemy_hp": foe["hp"],
		"coins": game.coins,
		"wins": game.wins[0], "losses": game.wins[1],
		"winner": "" if game.winner < 0 else ("you" if game.winner == 0 else "enemy"),
		"last_shot": game.last_result.get("status", ""),
		"weapons": weapons,
	}


func set_aim(args: Dictionary) -> Variant:
	var a: Variant = num(args.get("angle"))
	var p: Variant = num(args.get("power"))
	if a == null or a < DuelMatch.MIN_ANGLE or a > DuelMatch.MAX_ANGLE:
		return err("angle must be a number from 0 to 180 degrees (0 = right, 90 = up, 180 = left), e.g. {\"angle\": 55, \"power\": 70}.")
	if p == null or p < DuelMatch.MIN_POWER or p > DuelMatch.MAX_POWER:
		return err("power must be a number from 5 to 100, e.g. {\"angle\": 55, \"power\": 70}.")
	if game.phase != "aiming" or game.turn != 0:
		return err("You can only aim on your own turn.")
	game.set_aim(a, p)
	return {"ok": true, "angle": roundi(a), "power": roundi(p)}


func fire(args: Dictionary) -> Variant:
	var w: Variant = args.get("weapon")
	if not DuelWeapons.is_weapon(w):
		return err("weapon must be one of %s, e.g. {\"weapon\": \"pebble\", \"angle\": 55, \"power\": 70}." % ", ".join(PackedStringArray(DuelWeapons.IDS)))
	# angle and power are optional here, so one button can aim and fire in a single call
	if args.has("angle") or args.has("power"):
		var aimed: Variant = set_aim({"angle": args.get("angle", game.tanks[0]["angle"]), "power": args.get("power", game.tanks[0]["power"])})
		if aimed is OUIRuntime.ToolError:
			return aimed
	var e := game.fire(w)
	if e != "":
		return err(e)
	return {"ok": true, "weapon": w, "message": "Fired %s." % DuelWeapons.DEFS[w]["name"]}


func buy(args: Dictionary) -> Variant:
	var w: Variant = args.get("weapon")
	if not DuelWeapons.is_weapon(w):
		return err("weapon must be one of %s, e.g. {\"weapon\": \"splitter\"}." % ", ".join(PackedStringArray(DuelWeapons.IDS)))
	var e := game.buy(w)
	if e != "":
		return err(e)
	return {"ok": true, "coins": game.coins, "count": game.tanks[0]["stock"][w]}


func next_round(_args: Dictionary) -> Variant:
	var e := game.next_round()
	if e != "":
		return err(e)
	return {"ok": true, "round": game.round_no}
