## The duel's own Theme: night navy, teal and amber. Everything the model draws picks its look
## up from here. Starts from OUITheme.make() so every OUI* variation exists, then restyles them.
class_name DuelTheme
extends RefCounted

const NAVY := Color("18203f")
const NAVY_DARK := Color("0f1530")
const TEAL := Color("4fd1c5")
const AMBER := Color("ffb454")
const INK := Color("e8ecff")
const MUTED := Color("93a0cf")
const CORAL := Color("f06a5c")


static func make() -> Theme:
	var t := OUITheme.make()
	t.default_font_size = 18
	t.set_color("font_color", "Label", INK)
	t.set_color("font_color", "Button", INK)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_color", "OUILabelMuted", MUTED)
	t.set_color("font_color", "OUILabelLargeHeavy", TEAL)
	t.set_font_size("font_size", "OUILabelLargeHeavy", 28)
	t.set_font_size("font_size", "OUILabelLarge", 22)
	t.set_color("font_color", "OUILabelLarge", AMBER)
	for card in ["OUICard", "OUICardSunk"]:
		t.set_stylebox("panel", card, _box(NAVY if card == "OUICard" else NAVY_DARK, Color("33407a"), 2, 10, 10))
	var kinds := {"Primary": Color("e0782f"), "Secondary": NAVY, "Tertiary": Color(0, 0, 0, 0), "Destructive": CORAL}
	for k in kinds:
		var type: String = "OUIButton" + k
		t.set_stylebox("normal", type, _box(kinds[k], AMBER if k == "Primary" else Color("4a5aa0"), 2, 8, 8))
		t.set_stylebox("hover", type, _box(kinds[k].lightened(0.15), Color.WHITE, 2, 8, 8))
		t.set_stylebox("pressed", type, _box(kinds[k].darkened(0.2), AMBER, 2, 8, 8))
		t.set_stylebox("disabled", type, _box(kinds[k].darkened(0.4), NAVY, 2, 8, 8))
		t.set_stylebox("focus", type, _box(Color(0, 0, 0, 0), Color.WHITE, 3, 8, 8))
		t.set_color("font_color", type, Color.WHITE)
	t.set_stylebox("normal", "Button", _box(NAVY, Color("4a5aa0"), 2, 8, 8))
	t.set_stylebox("hover", "Button", _box(NAVY.lightened(0.15), Color.WHITE, 2, 8, 8))
	t.set_stylebox("pressed", "Button", _box(NAVY.darkened(0.2), AMBER, 2, 8, 8))
	t.set_stylebox("focus", "Button", _box(Color(0, 0, 0, 0), Color.WHITE, 3, 8, 8))
	var tags := {"Neutral": NAVY_DARK, "Info": Color("3d5a9a"), "Success": Color("2f8a62"), "Warning": Color("a8701f"), "Danger": Color("a8402f")}
	for k in tags:
		t.set_stylebox("normal", "OUITag" + k, _box(tags[k], Color(0, 0, 0, 0), 0, 10, 3))
		t.set_color("font_color", "OUITag" + k, Color.WHITE)
	return t


static func _box(fill: Color, border: Color, border_w: int, radius: int, margin: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = border
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	return s
