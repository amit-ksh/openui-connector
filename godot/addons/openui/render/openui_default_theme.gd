## A small default Theme that defines the type variations the components request
## ("OUIButtonPrimary", "OUILabelLargeHeavy", "OUICard", ...). Games normally skip this
## and define the same variation names in their own Theme (any missing variation simply
## falls back to the base control's look). Build it with `OUITheme.make()`.
class_name OUITheme
extends RefCounted

const CALLOUTS := {
	"Info": Color("1f3b63"), "Warning": Color("5c4510"), "Error": Color("5c1d1d"),
	"Success": Color("1c4a32"), "Neutral": Color("2c2f36"),
}
const TAGS := {
	"Neutral": Color("3a3f4a"), "Info": Color("22507d"), "Success": Color("1f6b45"),
	"Warning": Color("7a5a12"), "Danger": Color("84282d"),
}
const BUTTONS := {
	"Primary": Color("3d6fd6"), "Secondary": Color("3a3f4a"), "Tertiary": Color("00000000"), "Destructive": Color("b53a40"),
}


static func make() -> Theme:
	var t := Theme.new()
	var bold := FontVariation.new()
	bold.base_font = ThemeDB.fallback_font
	bold.variation_embolden = 0.7
	var base_size := ThemeDB.fallback_font_size
	t.default_font_size = base_size
	var sizes := {"Small": 0.85, "Large": 1.3, "SmallHeavy": 0.85, "LargeHeavy": 1.45}
	for k in sizes:
		t.set_type_variation("OUILabel" + k, "Label")
		t.set_font_size("font_size", "OUILabel" + k, int(base_size * sizes[k]))
		if k.ends_with("Heavy"):
			t.set_font("font", "OUILabel" + k, bold)
	t.set_type_variation("OUILabelMuted", "Label")
	t.set_color("font_color", "OUILabelMuted", Color(0.65, 0.68, 0.74))
	t.set_type_variation("OUITableHeader", "Label")
	t.set_font("font", "OUITableHeader", bold)
	t.set_type_variation("OUIAccordionHeader", "Button")
	t.set_stylebox("normal", "OUIAccordionHeader", _box(Color("2c2f36"), 6, 8))
	for k in CARD_TYPES:
		t.set_type_variation(k, "PanelContainer")
	t.set_stylebox("panel", "OUICard", _box(Color("23262d"), 8, 12))
	t.set_stylebox("panel", "OUICardSunk", _box(Color("191b20"), 8, 12))
	t.set_stylebox("panel", "OUICardClear", StyleBoxEmpty.new())
	for k in CALLOUTS:
		t.set_type_variation("OUICallout" + k, "PanelContainer")
		t.set_stylebox("panel", "OUICallout" + k, _box(CALLOUTS[k], 6, 10))
	for k in TAGS:
		t.set_type_variation("OUITag" + k, "Label")
		t.set_stylebox("normal", "OUITag" + k, _box(TAGS[k], 10, 3))
		t.set_font_size("font_size", "OUITag" + k, int(base_size * 0.85))
	for k in BUTTONS:
		var type: String = "OUIButton" + k
		t.set_type_variation(type, "Button")
		t.set_stylebox("normal", type, _box(BUTTONS[k], 6, 8))
		t.set_stylebox("hover", type, _box(BUTTONS[k].lightened(0.15), 6, 8))
		t.set_stylebox("pressed", type, _box(BUTTONS[k].darkened(0.15), 6, 8))
		t.set_stylebox("disabled", type, _box(BUTTONS[k].darkened(0.3), 6, 8))
	var palette: Array[Color] = OUIChartView.FALLBACK_PALETTE
	for i in palette.size():
		t.set_color("series_%d" % i, "OUIChart", palette[i])
	return t


const CARD_TYPES := ["OUICard", "OUICardSunk", "OUICardClear"]


static func _box(color: Color, radius: int, margin: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	return s
