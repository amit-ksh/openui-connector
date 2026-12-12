## The weapon table for Ridgeline Duel. All numbers live here so the HUD, tools and tests agree.
class_name DuelWeapons
extends RefCounted

const IDS := ["pebble", "splitter", "digger", "bouncer", "ember", "shield"]

const DEFS := {
	"pebble": {"name": "Pebble", "blurb": "Plain shell, medium crater. Unlimited.", "radius": 30.0, "damage": 22, "price": 0, "start": -1},
	"splitter": {"name": "Splitter", "blurb": "Splits into 3 shells at the top of its arc.", "radius": 20.0, "damage": 16, "price": 30, "start": 3},
	"digger": {"name": "Digger", "blurb": "Bores down into the ground and blasts a deep hole.", "radius": 22.0, "damage": 28, "price": 30, "start": 2},
	"bouncer": {"name": "Bouncer", "blurb": "Skips twice off the ground before it explodes.", "radius": 30.0, "damage": 26, "price": 25, "start": 2},
	"ember": {"name": "Ember", "blurb": "Burns a wide, shallow crater.", "radius": 56.0, "damage": 20, "price": 25, "start": 2},
	"shield": {"name": "Shield", "blurb": "No shot: absorbs the next 30 damage you take.", "radius": 0.0, "damage": 0, "price": 20, "start": 2},
}


static func is_weapon(id: Variant) -> bool:
	return typeof(id) == TYPE_STRING and DEFS.has(id)


static func starting_stock() -> Dictionary:
	var d := {}
	for id in IDS:
		d[id] = int(DEFS[id]["start"])  # -1 = unlimited
	return d
