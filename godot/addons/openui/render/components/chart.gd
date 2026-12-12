## BarChart, LineChart, PieChart: one custom Control drawing with _draw().
## Colours come from the theme (type "OUIChart", colours series_0..series_7) with a
## built-in palette as the fallback.
class_name OUIChartView
extends Control

enum Kind { BAR, LINE, PIE }

const FALLBACK_PALETTE: Array[Color] = [
	Color("4f8cff"), Color("f5a524"), Color("2fbf71"), Color("e5484d"),
	Color("9b6bff"), Color("14b8c4"), Color("e879c6"), Color("a3a3a3"),
]
const PAD_LEFT := 36.0
const PAD_BOTTOM := 22.0
const PAD_TOP := 22.0

var kind: Kind = Kind.BAR:
	set(v):
		kind = v
		queue_redraw()
var labels: PackedStringArray = []
## Array of {name: String, values: PackedFloat64Array}; a pie has one series.
var series: Array = []
var stacked := false


## Replace the data; redraws only when something changed.
func set_data(new_labels: PackedStringArray, new_series: Array, new_stacked := false) -> void:
	if new_labels == labels and new_stacked == stacked and _same_series(new_series):
		return
	labels = new_labels
	series = new_series
	stacked = new_stacked
	queue_redraw()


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


func _draw() -> void:
	if series.is_empty():
		return
	match kind:
		Kind.PIE:
			_draw_pie()
		_:
			_draw_axes_chart()


func _draw_axes_chart() -> void:
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var plot := Rect2(PAD_LEFT, PAD_TOP, size.x - PAD_LEFT - 8.0, size.y - PAD_TOP - PAD_BOTTOM)
	if plot.size.x <= 0.0 or plot.size.y <= 0.0:
		return
	var n := labels.size()
	for s in series:
		n = maxi(n, (s["values"] as PackedFloat64Array).size())
	if n == 0:
		return
	var top := 0.0
	for i in n:
		var column := 0.0
		for s in series:
			var vals: PackedFloat64Array = s["values"]
			var v: float = vals[i] if i < vals.size() else 0.0
			column = column + v if (stacked and kind == Kind.BAR) else maxf(column, v)
		top = maxf(top, column)
	top = maxf(top, 1.0)
	var fg := _fg()
	var faint := Color(fg, 0.25)
	for g in 5:
		var y := plot.end.y - plot.size.y * g / 4.0
		draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), faint)
		draw_string(font, Vector2(2, y + fsize * 0.35), OUIEcma.number_to_string(roundf(top * g / 4.0 * 10.0) / 10.0), HORIZONTAL_ALIGNMENT_LEFT, PAD_LEFT - 4.0, fsize - 2, fg)
	var slot := plot.size.x / n
	for i in n:
		if i < labels.size():
			draw_string(font, Vector2(plot.position.x + slot * i, size.y - 6.0), labels[i], HORIZONTAL_ALIGNMENT_CENTER, slot, fsize - 2, fg)
	if kind == Kind.BAR:
		_draw_bars(plot, n, slot, top)
	else:
		_draw_lines(plot, n, slot, top)
	# Legend
	var x := plot.position.x
	for si in series.size():
		var name_text := String(series[si]["name"])
		if name_text == "":
			continue
		draw_rect(Rect2(x, 4.0, 10, 10), _series_color(si))
		draw_string(font, Vector2(x + 14.0, 14.0), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2, fg)
		x += 24.0 + font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2).x


func _draw_bars(plot: Rect2, n: int, slot: float, top: float) -> void:
	var count := 1 if stacked else series.size()
	var bar_w := slot * 0.7 / count
	for i in n:
		var base := 0.0
		for si in series.size():
			var vals: PackedFloat64Array = series[si]["values"]
			var v: float = vals[i] if i < vals.size() else 0.0
			var h := plot.size.y * v / top
			var x := plot.position.x + slot * i + slot * 0.15 + (0.0 if stacked else bar_w * si)
			var y := plot.end.y - h - (base if stacked else 0.0)
			draw_rect(Rect2(x, y, bar_w, h), _series_color(si))
			if stacked:
				base += h


func _draw_lines(plot: Rect2, n: int, slot: float, top: float) -> void:
	for si in series.size():
		var vals: PackedFloat64Array = series[si]["values"]
		var pts := PackedVector2Array()
		for i in vals.size():
			pts.append(Vector2(plot.position.x + slot * (i + 0.5), plot.end.y - plot.size.y * vals[i] / top))
		var col := _series_color(si)
		if pts.size() > 1:
			draw_polyline(pts, col, 2.0, true)
		for p in pts:
			draw_circle(p, 3.0, col)


func _draw_pie() -> void:
	var vals: PackedFloat64Array = series[0]["values"]
	var total := 0.0
	for v in vals:
		total += maxf(v, 0.0)
	if total <= 0.0:
		return
	var font := get_theme_default_font()
	var fsize := get_theme_default_font_size()
	var radius := minf(size.y, size.x * 0.5) * 0.5 - 4.0
	var center := Vector2(radius + 6.0, size.y * 0.5)
	var angle := -PI * 0.5
	for i in vals.size():
		var sweep := TAU * maxf(vals[i], 0.0) / total
		var pts := PackedVector2Array([center])
		var steps := maxi(int(sweep / 0.1), 2)
		for s in steps + 1:
			var a := angle + sweep * s / steps
			pts.append(center + Vector2(cos(a), sin(a)) * radius)
		draw_colored_polygon(pts, _series_color(i))
		angle += sweep
		var ly := 12.0 + i * (fsize + 6.0)
		draw_rect(Rect2(center.x + radius + 16.0, ly - 9.0, 10, 10), _series_color(i))
		var caption := "%s  %s" % [labels[i] if i < labels.size() else "", OUIEcma.number_to_string(vals[i])]
		draw_string(font, Vector2(center.x + radius + 32.0, ly), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, _fg())


## Shared by the three chart components.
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
		chart.set_data(labels, series, props.get("variant") == "stacked")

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


class PieChart:
	extends ChartComponent
	func _init() -> void:
		chart_kind = OUIChartView.Kind.PIE
