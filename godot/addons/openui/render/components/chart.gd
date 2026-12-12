## BarChart, LineChart, AreaChart, HorizontalBarChart, RadarChart, PieChart: one custom
## Control drawing with _draw(). Colours come from the theme (type "OUIChart", colours
## series_0..series_7) with a built-in palette as the fallback.
##
## Animation: when the data changes the drawn values tween from what is on screen to the new
## values (about 0.3 s, ease-out), and a chart that appears for the first time grows in from zero.
## Set `OUIChartView.default_animate = false` (or `chart.animate = false`) to apply data
## instantly; tests can also drive time themselves with `advance(delta)`.
## Hovering shows a tooltip with the series, label and value (`tooltip_at`).
class_name OUIChartView
extends Control

enum Kind { BAR, LINE, PIE, AREA, HBAR, RADAR }

const FALLBACK_PALETTE: Array[Color] = [
	Color("4f8cff"), Color("f5a524"), Color("2fbf71"), Color("e5484d"),
	Color("9b6bff"), Color("14b8c4"), Color("e879c6"), Color("a3a3a3"),
]
const PAD_LEFT := 36.0
const PAD_BOTTOM := 22.0
const PAD_TOP := 22.0
const ANIM_SECONDS := 0.3

## Default of `animate` for charts created afterwards.
static var default_animate := true

var kind: Kind = Kind.BAR:
	set(v):
		kind = v
		queue_redraw()
var labels: PackedStringArray = []
## Target data: array of {name: String, values: PackedFloat64Array}; a pie has one series.
var series: Array = []
var stacked := false
## Line/area interpolation: "linear", "natural" or "step".
var curve := "linear"
var animate := default_animate

var _shown: Array = []   # what is drawn now (same shape as `series`)
var _from: Array = []
var _t := 1.0


func _init() -> void:
	set_process(false)


## Replace the data; redraws (and starts the tween) only when something changed.
func set_data(new_labels: PackedStringArray, new_series: Array, new_stacked := false, new_curve := "linear") -> void:
	if new_labels == labels and new_stacked == stacked and new_curve == curve and _same_series(new_series):
		return
	_from = _resampled_shown(new_series)
	labels = new_labels
	series = new_series
	stacked = new_stacked
	curve = new_curve
	if animate:
		_t = 0.0
		_shown = _from.duplicate(true)
		set_process(true)
	else:
		_t = 1.0
		_shown = series
		set_process(false)
	queue_redraw()


func is_animating() -> bool:
	return _t < 1.0


## The values currently drawn for series `si` (equal to the target once the tween is over).
func shown_values(si: int) -> PackedFloat64Array:
	return _shown[si]["values"] if si < _shown.size() else PackedFloat64Array()


## Move the tween forward by `delta` seconds (called from _process while animating).
func advance(delta: float) -> void:
	if _t >= 1.0:
		return
	_t = minf(_t + delta / ANIM_SECONDS, 1.0)
	var e := 1.0 - pow(1.0 - _t, 3.0)
	_shown = []
	for si in series.size():
		var to: PackedFloat64Array = series[si]["values"]
		var from: PackedFloat64Array = _from[si]["values"]
		var cur := PackedFloat64Array()
		cur.resize(to.size())
		for i in to.size():
			cur[i] = lerpf(from[i], to[i], e)
		_shown.append({"name": series[si]["name"], "values": cur})
	if _t >= 1.0:
		_shown = series
		set_process(false)
	queue_redraw()


func _process(delta: float) -> void:
	advance(delta)


## On-screen values re-indexed to the shape of `target` (new points start at 0).
func _resampled_shown(target: Array) -> Array:
	var out: Array = []
	for si in target.size():
		var to: PackedFloat64Array = target[si]["values"]
		var vals := PackedFloat64Array()
		vals.resize(to.size())
		if si < _shown.size():
			var old: PackedFloat64Array = _shown[si]["values"]
			for i in mini(old.size(), to.size()):
				vals[i] = old[i]
		out.append({"name": target[si]["name"], "values": vals})
	return out


func _same_series(other: Array) -> bool:
	if other.size() != series.size():
		return false
	for i in other.size():
		if other[i]["name"] != series[i]["name"] or other[i]["values"] != series[i]["values"]:
			return false
	return true


func _series_color(i: int) -> Color:
	var n := "series_%d" % (i % 8)
	if has_theme_color(n, &"OUIChart"):
		return get_theme_color(n, &"OUIChart")
	return FALLBACK_PALETTE[i % FALLBACK_PALETTE.size()]


func _fg() -> Color:
	return get_theme_color(&"font_color", &"Label")


func _fmt(v: float) -> String:
	return OUIEcma.number_to_string(roundf(v * 100.0) / 100.0)


# ── Geometry shared by drawing and tooltips ──────────────────────────────────

func _count() -> int:
	var n := labels.size()
	for s in series:
		n = maxi(n, (s["values"] as PackedFloat64Array).size())
	return n


## Axis maximum from the target data (not the tween), so bars grow towards a fixed scale.
func _top() -> float:
	var top := 0.0
	var stack := stacked and (kind == Kind.BAR or kind == Kind.HBAR)
	for i in _count():
		var column := 0.0
		for s in series:
			var vals: PackedFloat64Array = s["values"]
			var v: float = vals[i] if i < vals.size() else 0.0
			column = column + v if stack else maxf(column, v)
		top = maxf(top, column)
	return maxf(top, 1.0)


func _plot_rect() -> Rect2:
	var left := PAD_LEFT
	if kind == Kind.HBAR:
		var font := get_theme_default_font()
		var fsize := get_theme_default_font_size() - 2
		var widest := 0.0
		for l in labels:
			widest = maxf(widest, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x)
		left = clampf(widest + 10.0, PAD_LEFT, maxf(size.x * 0.4, PAD_LEFT))
	return Rect2(left, PAD_TOP, size.x - left - 8.0, size.y - PAD_TOP - PAD_BOTTOM)


func _value_at(vals: PackedFloat64Array, i: int) -> float:
	return vals[i] if i < vals.size() else 0.0


## Rect of one bar (BAR), stacked or grouped, with values taken from `data`.
func _bar_rect(data: Array, plot: Rect2, slot: float, top: float, i: int, si: int) -> Rect2:
	var count := 1 if stacked else data.size()
	var bar_w := slot * 0.7 / count
	var base := 0.0
	if stacked:
		for k in si:
			base += plot.size.y * _value_at(data[k]["values"], i) / top
	var h := plot.size.y * _value_at(data[si]["values"], i) / top
	var x := plot.position.x + slot * i + slot * 0.15 + (0.0 if stacked else bar_w * si)
	return Rect2(x, plot.end.y - h - base, bar_w, h)


## Rect of one horizontal bar.
func _hbar_rect(data: Array, plot: Rect2, slot: float, top: float, i: int, si: int) -> Rect2:
	var count := 1 if stacked else data.size()
	var bar_h := slot * 0.7 / count
	var base := 0.0
	if stacked:
		for k in si:
			base += plot.size.x * _value_at(data[k]["values"], i) / top
	var w := plot.size.x * _value_at(data[si]["values"], i) / top
	var y := plot.position.y + slot * i + slot * 0.15 + (0.0 if stacked else bar_h * si)
	return Rect2(plot.position.x + base, y, w, bar_h)


func _line_point(vals: PackedFloat64Array, plot: Rect2, slot: float, top: float, i: int) -> Vector2:
	return Vector2(plot.position.x + slot * (i + 0.5), plot.end.y - plot.size.y * _value_at(vals, i) / top)


func _radar_geometry() -> Dictionary:
	var font_h := float(get_theme_default_font_size())
	var radius := maxf(minf(size.x * 0.5 - 60.0, (size.y - PAD_TOP) * 0.5 - font_h - 6.0), 10.0)
	return {"center": Vector2(size.x * 0.5, PAD_TOP + (size.y - PAD_TOP) * 0.5), "radius": radius}


func _radar_point(g: Dictionary, i: int, n: int, v: float, top: float) -> Vector2:
	var a := -PI * 0.5 + TAU * i / n
	return g["center"] + Vector2(cos(a), sin(a)) * (g["radius"] * clampf(v / top, 0.0, 1.0))


func _pie_geometry() -> Dictionary:
	var radius := minf(size.y, size.x * 0.5) * 0.5 - 4.0
	return {"center": Vector2(radius + 6.0, size.y * 0.5), "radius": radius}


# ── Drawing ──────────────────────────────────────────────────────────────────

func _draw() -> void:
	if _shown.is_empty():
		return
	match kind:
		Kind.PIE:
			_draw_pie()
		Kind.RADAR:
			_draw_radar()
		_:
			_draw_axes_chart()


func _draw_axes_chart() -> void:
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var plot := _plot_rect()
	if plot.size.x <= 0.0 or plot.size.y <= 0.0:
		return
	var n := _count()
	if n == 0:
		return
	var top := _top()
	var fg := _fg()
	var faint := Color(fg, 0.25)
	var slot := (plot.size.y if kind == Kind.HBAR else plot.size.x) / n
	for g in 5:
		var tick := _fmt(top * g / 4.0)
		if kind == Kind.HBAR:
			var x := plot.position.x + plot.size.x * g / 4.0
			draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), faint)
			draw_string(font, Vector2(x - 20.0, size.y - 6.0), tick, HORIZONTAL_ALIGNMENT_CENTER, 40.0, fsize - 2, fg)
		else:
			var y := plot.end.y - plot.size.y * g / 4.0
			draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), faint)
			draw_string(font, Vector2(2, y + fsize * 0.35), tick, HORIZONTAL_ALIGNMENT_LEFT, PAD_LEFT - 4.0, fsize - 2, fg)
	for i in mini(n, labels.size()):
		if kind == Kind.HBAR:
			draw_string(font, Vector2(4.0, plot.position.y + slot * (i + 0.5) + fsize * 0.35), labels[i], HORIZONTAL_ALIGNMENT_LEFT, plot.position.x - 8.0, fsize - 2, fg)
		else:
			draw_string(font, Vector2(plot.position.x + slot * i, size.y - 6.0), labels[i], HORIZONTAL_ALIGNMENT_CENTER, slot, fsize - 2, fg)
	match kind:
		Kind.BAR:
			for si in _shown.size():
				for i in n:
					draw_rect(_bar_rect(_shown, plot, slot, top, i, si), _series_color(si))
		Kind.HBAR:
			for si in _shown.size():
				for i in n:
					draw_rect(_hbar_rect(_shown, plot, slot, top, i, si), _series_color(si))
		_:
			_draw_lines(plot, slot, top)
	_draw_legend(plot.position.x)


func _draw_legend(x0: float) -> void:
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var x := x0
	for si in _shown.size():
		var name_text := String(_shown[si]["name"])
		if name_text == "":
			continue
		draw_rect(Rect2(x, 4.0, 10, 10), _series_color(si))
		draw_string(font, Vector2(x + 14.0, 14.0), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2, _fg())
		x += 24.0 + font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2).x


func _draw_lines(plot: Rect2, slot: float, top: float) -> void:
	for si in _shown.size():
		var vals: PackedFloat64Array = _shown[si]["values"]
		var raw := PackedVector2Array()
		for i in vals.size():
			raw.append(_line_point(vals, plot, slot, top, i))
		var col := _series_color(si)
		var path := _curve_points(raw)
		if kind == Kind.AREA:
			for k in path.size() - 1:
				var a := path[k]
				var b := path[k + 1]
				if b.x - a.x > 0.01 and (a.y < plot.end.y - 0.01 or b.y < plot.end.y - 0.01):
					draw_primitive(PackedVector2Array([a, b, Vector2(b.x, plot.end.y), Vector2(a.x, plot.end.y)]),
						PackedColorArray([Color(col, 0.35), Color(col, 0.35), Color(col, 0.05), Color(col, 0.05)]), PackedVector2Array())
		if path.size() > 1:
			draw_polyline(path, col, 2.0, true)
		for p in raw:
			draw_circle(p, 3.0, col)


## Interpolated polyline through `pts` for the chosen curve.
func _curve_points(pts: PackedVector2Array) -> PackedVector2Array:
	if pts.size() < 2 or curve == "linear":
		return pts
	var out := PackedVector2Array()
	if curve == "step":
		for i in pts.size() - 1:
			var mid := (pts[i].x + pts[i + 1].x) * 0.5
			out.append(pts[i])
			out.append(Vector2(mid, pts[i].y))
			out.append(Vector2(mid, pts[i + 1].y))
		out.append(pts[pts.size() - 1])
		return out
	for i in pts.size() - 1:  # "natural": Catmull-Rom through the points
		var p0 := pts[maxi(i - 1, 0)]
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p3 := pts[mini(i + 2, pts.size() - 1)]
		for s in 8:
			out.append(p1.cubic_interpolate(p2, p0, p3, s / 8.0))
	out.append(pts[pts.size() - 1])
	return out


func _draw_radar() -> void:
	var n := _count()
	if n < 1:
		return
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var g := _radar_geometry()
	var top := _top()
	var fg := _fg()
	var faint := Color(fg, 0.25)
	for ring in range(1, 5):
		var ring_pts := PackedVector2Array()
		for i in n:
			ring_pts.append(_radar_point(g, i, n, top * ring / 4.0, top))
		ring_pts.append(ring_pts[0])
		draw_polyline(ring_pts, faint, 1.0)
	for i in n:
		draw_line(g["center"], _radar_point(g, i, n, top, top), faint)
		if i < labels.size():
			var tip := _radar_point(g, i, n, top * 1.12, top)
			var w := font.get_string_size(labels[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2).x
			draw_string(font, tip + Vector2(-w * 0.5, fsize * 0.35), labels[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2, fg)
	for si in _shown.size():
		var vals: PackedFloat64Array = _shown[si]["values"]
		var pts := PackedVector2Array()
		for i in n:
			pts.append(_radar_point(g, i, n, _value_at(vals, i), top))
		var col := _series_color(si)
		if n >= 3:
			for i in n:
				var a: Vector2 = pts[i]
				var b: Vector2 = pts[(i + 1) % n]
				var c: Vector2 = g["center"]
				if absf((a - c).cross(b - c)) > 0.01:
					draw_primitive(PackedVector2Array([c, a, b]), PackedColorArray([Color(col, 0.3), Color(col, 0.3), Color(col, 0.3)]), PackedVector2Array())
		if n >= 2:
			var closed := pts.duplicate()
			closed.append(pts[0])
			draw_polyline(closed, col, 2.0, true)
		for p in pts:
			draw_circle(p, 3.0, col)
	_draw_legend(4.0)


func _draw_pie() -> void:
	var vals: PackedFloat64Array = _shown[0]["values"]
	var total := 0.0
	for v in vals:
		total += maxf(v, 0.0)
	if total <= 0.0:
		return
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var g := _pie_geometry()
	var radius: float = g["radius"]
	var center: Vector2 = g["center"]
	var target: PackedFloat64Array = series[0]["values"]
	var angle := -PI * 0.5
	for i in vals.size():
		var sweep := TAU * maxf(vals[i], 0.0) / total
		if sweep > 0.001:
			var pts := PackedVector2Array([center])
			var steps := maxi(int(sweep / 0.1), 2)
			for s in steps + 1:
				var a := angle + sweep * s / steps
				pts.append(center + Vector2(cos(a), sin(a)) * radius)
			draw_colored_polygon(pts, _series_color(i))
		angle += sweep
		var ly := 12.0 + i * (fsize + 6.0)
		draw_rect(Rect2(center.x + radius + 16.0, ly - 9.0, 10, 10), _series_color(i))
		var caption := "%s  %s" % [labels[i] if i < labels.size() else "", OUIEcma.number_to_string(target[i] if i < target.size() else vals[i])]
		draw_string(font, Vector2(center.x + radius + 32.0, ly), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, _fg())


# ── Tooltips ─────────────────────────────────────────────────────────────────

func _get_tooltip(at_position: Vector2) -> String:
	return tooltip_at(at_position)


## Text for the data point under `pos` (series, label, value), or "" when there is none.
func tooltip_at(pos: Vector2) -> String:
	if series.is_empty():
		return ""
	match kind:
		Kind.PIE:
			return _pie_tooltip(pos)
		Kind.RADAR:
			return _radar_tooltip(pos)
		_:
			return _axes_tooltip(pos)


func _point_text(si: int, i: int) -> String:
	var label := labels[i] if i < labels.size() else ""
	var name_text := String(series[si]["name"])
	var v := _fmt(_value_at(series[si]["values"], i))
	var head := name_text if name_text != "" else label
	if name_text != "" and label != "":
		return "%s\n%s: %s" % [label, name_text, v]
	return "%s: %s" % [head, v] if head != "" else v


func _axes_tooltip(pos: Vector2) -> String:
	var plot := _plot_rect()
	var n := _count()
	if n == 0 or not plot.grow(2.0).has_point(pos):
		return ""
	var top := _top()
	var horizontal := kind == Kind.HBAR
	var slot := (plot.size.y if horizontal else plot.size.x) / n
	var i := clampi(int(((pos.y - plot.position.y) if horizontal else (pos.x - plot.position.x)) / slot), 0, n - 1)
	if kind == Kind.BAR or horizontal:
		for si in series.size():
			var r := _hbar_rect(series, plot, slot, top, i, si) if horizontal else _bar_rect(series, plot, slot, top, i, si)
			var hit := Rect2(r.position.x, plot.position.y, r.size.x, plot.size.y) if not horizontal else Rect2(plot.position.x, r.position.y, plot.size.x, r.size.y)
			if hit.has_point(pos):
				return _point_text(si, i)
		return ""
	var best := -1
	var best_d := INF
	for si in series.size():
		var d := absf(_line_point(series[si]["values"], plot, slot, top, i).y - pos.y)
		if d < best_d:
			best_d = d
			best = si
	return _point_text(best, i) if best >= 0 else ""


func _radar_tooltip(pos: Vector2) -> String:
	var n := _count()
	var g := _radar_geometry()
	var top := _top()
	var best_d := 18.0
	var out := ""
	for si in series.size():
		for i in n:
			var d := _radar_point(g, i, n, _value_at(series[si]["values"], i), top).distance_to(pos)
			if d < best_d:
				best_d = d
				out = _point_text(si, i)
	return out


func _pie_tooltip(pos: Vector2) -> String:
	var g := _pie_geometry()
	var rel: Vector2 = pos - g["center"]
	if rel.length() > g["radius"]:
		return ""
	var vals: PackedFloat64Array = series[0]["values"]
	var total := 0.0
	for v in vals:
		total += maxf(v, 0.0)
	if total <= 0.0:
		return ""
	var a := fposmod(rel.angle() + PI * 0.5, TAU)
	var acc := 0.0
	for i in vals.size():
		acc += TAU * maxf(vals[i], 0.0) / total
		if a <= acc:
			var label := labels[i] if i < labels.size() else ""
			return "%s: %s (%s%%)" % [label, _fmt(vals[i]), _fmt(100.0 * maxf(vals[i], 0.0) / total)]
	return ""


## Shared by the chart components.
class ChartComponent:
	extends OUIComponent
	var chart_kind := OUIChartView.Kind.BAR

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var c := OUIChartView.new()
		c.kind = chart_kind
		c.custom_minimum_size = Vector2(240, 200)
		return c

	func update(control: Control, node: Dictionary, _ctx: OUIRenderCtx) -> void:
		var props: Dictionary = node["props"]
		var chart := control as OUIChartView
		chart.custom_minimum_size.y = maxf(OUIRenderCtx.num(props.get("height"), 200.0), 80.0)
		var labels := PackedStringArray()
		for l in OUIRenderCtx.list(props.get("labels")):
			labels.append(OUIRenderCtx.text(l))
		var series: Array = []
		if chart_kind == OUIChartView.Kind.PIE:
			series.append({"name": "", "values": _floats(props.get("values"))})
		else:
			for s in OUIRenderCtx.list(props.get("series")):
				if OUIAst.is_element(s):
					series.append({"name": OUIRenderCtx.text(s["props"].get("category")), "values": _floats(s["props"].get("values"))})
		var variant: Variant = props.get("variant")
		var curve: String = variant if variant in ["natural", "step"] else "linear"
		chart.set_data(labels, series, variant == "stacked", curve)

	static func _floats(v: Variant) -> PackedFloat64Array:
		var out := PackedFloat64Array()
		for x in OUIRenderCtx.list(v):
			out.append(OUIRenderCtx.num(x, 0.0))
		return out


class BarChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.BAR


class LineChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.LINE


class AreaChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.AREA


class HorizontalBarChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.HBAR


class RadarChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.RADAR


class PieChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.PIE
