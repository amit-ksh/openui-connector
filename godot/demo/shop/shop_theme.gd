## The shop game's own Theme: dark wood, parchment and gold. The generated UI is not
## styled anywhere else, so everything the model draws picks its look up from here.
## It starts from OUITheme.make() so every OUI* type variation exists, then restyles them.
class_name ShopTheme
extends RefCounted

const WOOD := Color("3b2a1e")
const WOOD_DARK := Color("271a12")
const PARCHMENT := Color("e9d8b4")
const INK := Color("2d1f14")
const GOLD := Color("e0b04a")
const GOLD_DARK := Color("a67c1f")
const MOSS := Color("5f8a3c")
const BRICK := Color("a8402f")


static func make() -> Theme:
	var t := OUITheme.make()
	t.default_font_size = 18
	t.set_color("font_color", "Label", PARCHMENT)
	t.set_color("font_color", "Button", PARCHMENT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_focus_color", "Button", Color.WHITE)
	t.set_color("font_color", "OUILabelMuted", Color("b9a47a"))
	t.set_color("font_color", "OUILabelLargeHeavy", GOLD)
	t.set_font_size("font_size", "OUILabelLargeHeavy", 30)
	t.set_font_size("font_size", "OUILabelLarge", 24)
	t.set_color("font_color", "OUILabelLarge", GOLD)

	for card in ["OUICard", "OUICardSunk"]:
		var fill := WOOD if card == "OUICard" else WOOD_DARK
		t.set_stylebox("panel", card, _box(fill, GOLD_DARK, 2, 10, 12))

	var kinds := {"Primary": GOLD_DARK, "Secondary": WOOD, "Tertiary": Color(0, 0, 0, 0), "Destructive": BRICK}
	for k in kinds:
		var type: String = "OUIButton" + k
		t.set_stylebox("normal", type, _box(kinds[k], GOLD, 2, 8, 8))
		t.set_stylebox("hover", type, _box(kinds[k].lightened(0.15), Color.WHITE, 2, 8, 8))
		t.set_stylebox("pressed", type, _box(kinds[k].darkened(0.2), GOLD, 2, 8, 8))
		t.set_stylebox("disabled", type, _box(kinds[k].darkened(0.4), WOOD, 2, 8, 8))
		t.set_stylebox("focus", type, _box(Color(0, 0, 0, 0), Color.WHITE, 3, 8, 8))
		t.set_color("font_color", type, Color.WHITE if k == "Primary" else PARCHMENT)
	# The host's own buttons (Talk, Close) use the plain Button type.
	t.set_stylebox("normal", "Button", _box(WOOD, GOLD, 2, 8, 8))
	t.set_stylebox("hover", "Button", _box(WOOD.lightened(0.15), Color.WHITE, 2, 8, 8))
	t.set_stylebox("pressed", "Button", _box(WOOD.darkened(0.2), GOLD, 2, 8, 8))
	t.set_stylebox("focus", "Button", _box(Color(0, 0, 0, 0), Color.WHITE, 3, 8, 8))

	var tags := {"Neutral": WOOD_DARK, "Info": Color("3d5a80"), "Success": MOSS, "Warning": GOLD_DARK, "Danger": BRICK}
	for k in tags:
		t.set_stylebox("normal", "OUITag" + k, _box(tags[k], Color(0, 0, 0, 0), 0, 10, 3))
		t.set_color("font_color", "OUITag" + k, Color.WHITE)
	var callouts := {"Info": Color("2f4a63"), "Warning": Color("6b4e12"), "Error": Color("6b2518"), "Success": Color("2f5a2a"), "Neutral": WOOD_DARK}
	for k in callouts:
		t.set_stylebox("panel", "OUICallout" + k, _box(callouts[k], GOLD_DARK, 1, 6, 10))
	return t


static func _box(fill: Color, border: Color, border_w: int, radius: int, margin: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = border
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	return s
