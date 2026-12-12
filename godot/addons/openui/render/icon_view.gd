## A small vector icon drawn with `_draw()`: no font glyphs, no texture files, so it looks the
## same in the editor dock and in exported games. Names follow the lucide kebab-case names the
## OpenUI `Icon(name)` component uses; a few aliases map to the same drawing. Unknown names
## draw a dot instead of nothing (and carry the name as tooltip).
class_name OUIIconView
extends Control

## Canonical icon name -> aliases that draw the same shape.
const ALIASES := {
	"check": ["check", "tick", "done"],
	"x": ["x", "close", "cross"],
	"plus": ["plus", "add"],
	"minus": ["minus", "remove"],
	"chevron-left": ["chevron-left", "arrow-left-small"],
	"chevron-right": ["chevron-right", "arrow-right-small"],
	"chevron-up": ["chevron-up"],
	"chevron-down": ["chevron-down"],
	"arrow-left": ["arrow-left"],
	"arrow-right": ["arrow-right"],
	"arrow-up": ["arrow-up"],
	"arrow-down": ["arrow-down"],
	"circle": ["circle", "dot"],
	"circle-check": ["circle-check", "check-circle", "badge-check"],
	"circle-x": ["circle-x", "x-circle"],
	"circle-alert": ["circle-alert", "alert-circle", "info", "circle-help", "help-circle", "circle-question-mark"],
	"triangle-alert": ["triangle-alert", "alert-triangle", "alert", "warning"],
	"star": ["star"],
	"heart": ["heart"],
	"play": ["play"],
	"pause": ["pause"],
	"menu": ["menu"],
	"search": ["search"],
	"home": ["home", "house"],
	"settings": ["settings", "cog", "gear"],
	"user": ["user", "person"],
	"clock": ["clock", "timer", "history"],
	"trash": ["trash", "trash-2"],
	"external-link": ["external-link"],
}

var icon_name := "":
	set(v):
		if v != icon_name:
			icon_name = v
			tooltip_text = v if canonical(v) == "" else ""
			queue_redraw()
## Stroke colour; transparent means the theme's Label font colour.
var color := Color(0, 0, 0, 0):
	set(v):
		color = v
		queue_redraw()


func _init() -> void:
	custom_minimum_size = Vector2(16, 16)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## The canonical drawing name for `n`, or "" when it is unknown.
static func canonical(n: String) -> String:
	var key := n.strip_edges().to_lower().replace("_", "-").replace(" ", "-")
	for c in ALIASES:
		if key in ALIASES[c]:
			return c
	return ""


func _draw() -> void:
	var col := color if color.a > 0.0 else get_theme_color(&"font_color", &"Label")
	var s := minf(size.x, size.y)
	if s <= 1.0:
		return
	var o := (size - Vector2(s, s)) * 0.5
	var u := s / 24.0  # drawn on a 24-unit grid
	var w := maxf(1.5, 2.0 * u)
	var p := func(x: float, y: float) -> Vector2: return o + Vector2(x, y) * u
	match canonical(icon_name):
		"check":
			draw_polyline(PackedVector2Array([p.call(4, 12.5), p.call(9.5, 18), p.call(20, 6.5)]), col, w, true)
		"x":
			_cross(p, 6.0, col, w)
		"plus":
			draw_line(p.call(12, 4), p.call(12, 20), col, w)
			draw_line(p.call(4, 12), p.call(20, 12), col, w)
		"minus":
			draw_line(p.call(4, 12), p.call(20, 12), col, w)
		"chevron-left":
			draw_polyline(PackedVector2Array([p.call(15, 5), p.call(8, 12), p.call(15, 19)]), col, w, true)
		"chevron-right":
			draw_polyline(PackedVector2Array([p.call(9, 5), p.call(16, 12), p.call(9, 19)]), col, w, true)
		"chevron-up":
			draw_polyline(PackedVector2Array([p.call(5, 15), p.call(12, 8), p.call(19, 15)]), col, w, true)
		"chevron-down":
			draw_polyline(PackedVector2Array([p.call(5, 9), p.call(12, 16), p.call(19, 9)]), col, w, true)
		"arrow-left":
			draw_line(p.call(20, 12), p.call(4, 12), col, w)
			draw_polyline(PackedVector2Array([p.call(10, 6), p.call(4, 12), p.call(10, 18)]), col, w, true)
		"arrow-right":
			draw_line(p.call(4, 12), p.call(20, 12), col, w)
			draw_polyline(PackedVector2Array([p.call(14, 6), p.call(20, 12), p.call(14, 18)]), col, w, true)
		"arrow-up":
			draw_line(p.call(12, 20), p.call(12, 4), col, w)
			draw_polyline(PackedVector2Array([p.call(6, 10), p.call(12, 4), p.call(18, 10)]), col, w, true)
		"arrow-down":
			draw_line(p.call(12, 4), p.call(12, 20), col, w)
			draw_polyline(PackedVector2Array([p.call(6, 14), p.call(12, 20), p.call(18, 14)]), col, w, true)
		"circle":
			draw_arc(p.call(12, 12), 9 * u, 0.0, TAU, 32, col, w, true)
		"circle-check":
			draw_arc(p.call(12, 12), 9 * u, 0.0, TAU, 32, col, w, true)
			draw_polyline(PackedVector2Array([p.call(8, 12.5), p.call(11, 15.5), p.call(16, 9)]), col, w, true)
		"circle-x":
			draw_arc(p.call(12, 12), 9 * u, 0.0, TAU, 32, col, w, true)
			_cross(p, 3.5, col, w)
		"circle-alert":
			draw_arc(p.call(12, 12), 9 * u, 0.0, TAU, 32, col, w, true)
			draw_line(p.call(12, 7.5), p.call(12, 13), col, w)
			draw_circle(p.call(12, 16.5), 1.2 * u, col)
		"triangle-alert":
			draw_polyline(PackedVector2Array([p.call(12, 3.5), p.call(21.5, 20), p.call(2.5, 20), p.call(12, 3.5)]), col, w, true)
			draw_line(p.call(12, 9.5), p.call(12, 14.5), col, w)
			draw_circle(p.call(12, 17.3), 1.1 * u, col)
		"star":
			var pts := PackedVector2Array()
			for i in 10:
				var r := 10.0 if i % 2 == 0 else 4.2
				var a := -PI * 0.5 + i * PI / 5.0
				pts.append(p.call(12 + cos(a) * r, 12.5 + sin(a) * r))
			pts.append(pts[0])
			draw_polyline(pts, col, w, true)
		"heart":
			draw_arc(p.call(7.8, 8.6), 4.6 * u, PI * 0.85, PI * 2.0, 12, col, w, true)
			draw_arc(p.call(16.2, 8.6), 4.6 * u, PI, PI * 2.15, 12, col, w, true)
			draw_polyline(PackedVector2Array([p.call(3.4, 10), p.call(12, 20.5), p.call(20.6, 10)]), col, w, true)
		"play":
			draw_colored_polygon(PackedVector2Array([p.call(7, 4), p.call(20, 12), p.call(7, 20)]), col)
		"pause":
			draw_rect(Rect2(p.call(6, 4), Vector2(4, 16) * u), col)
			draw_rect(Rect2(p.call(14, 4), Vector2(4, 16) * u), col)
		"menu":
			for y in [6.0, 12.0, 18.0]:
				draw_line(p.call(4, y), p.call(20, y), col, w)
		"search":
			draw_arc(p.call(10.5, 10.5), 6.5 * u, 0.0, TAU, 28, col, w, true)
			draw_line(p.call(15.5, 15.5), p.call(21, 21), col, w)
		"home":
			draw_polyline(PackedVector2Array([p.call(3, 11.5), p.call(12, 4), p.call(21, 11.5)]), col, w, true)
			draw_polyline(PackedVector2Array([p.call(5.5, 10), p.call(5.5, 20), p.call(18.5, 20), p.call(18.5, 10)]), col, w, true)
		"settings":
			draw_arc(p.call(12, 12), 3.5 * u, 0.0, TAU, 20, col, w, true)
			for i in 8:
				var a := i * TAU / 8.0
				draw_line(p.call(12 + cos(a) * 7.5, 12 + sin(a) * 7.5), p.call(12 + cos(a) * 10, 12 + sin(a) * 10), col, w)
		"user":
			draw_arc(p.call(12, 8), 4 * u, 0.0, TAU, 20, col, w, true)
			draw_arc(p.call(12, 21), 8 * u, PI, TAU, 20, col, w, true)
		"clock":
			draw_arc(p.call(12, 12), 9 * u, 0.0, TAU, 32, col, w, true)
			draw_polyline(PackedVector2Array([p.call(12, 6.5), p.call(12, 12), p.call(16, 14)]), col, w, true)
		"trash":
			draw_line(p.call(4, 6.5), p.call(20, 6.5), col, w)
			draw_polyline(PackedVector2Array([p.call(6.5, 6.5), p.call(7.5, 20.5), p.call(16.5, 20.5), p.call(17.5, 6.5)]), col, w, true)
			draw_polyline(PackedVector2Array([p.call(9.5, 6.5), p.call(9.5, 3.5), p.call(14.5, 3.5), p.call(14.5, 6.5)]), col, w, true)
		"external-link":
			draw_polyline(PackedVector2Array([p.call(10, 5), p.call(4, 5), p.call(4, 20), p.call(19, 20), p.call(19, 14)]), col, w, true)
			draw_line(p.call(12, 12), p.call(20, 4), col, w)
			draw_polyline(PackedVector2Array([p.call(14, 4), p.call(20, 4), p.call(20, 10)]), col, w, true)
		_:
			draw_circle(p.call(12, 12), 3.5 * u, Color(col, 0.7))


func _cross(p: Callable, r: float, col: Color, w: float) -> void:
	draw_line(p.call(12 - r, 12 - r), p.call(12 + r, 12 + r), col, w)
	draw_line(p.call(12 + r, 12 - r), p.call(12 - r, 12 + r), col, w)
