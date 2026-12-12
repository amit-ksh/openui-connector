## A row/column container that can also distribute free space the way CSS does:
## `between`, `around` and `evenly` (BoxContainer only knows start, center and end).
## Used by Stack and Card when `justify` is one of those three; children keep their
## minimum size on the main axis and honour their size flags across it.
class_name OUIJustifyBox
extends Container

enum Mode { BETWEEN, AROUND, EVENLY }

var vertical := true:
	set(v):
		vertical = v
		update_minimum_size()
		queue_sort()
var mode: Mode = Mode.BETWEEN:
	set(v):
		mode = v
		queue_sort()
var gap := 8:
	set(v):
		gap = v
		update_minimum_size()
		queue_sort()


static func mode_of(justify: Variant) -> int:
	return {"between": Mode.BETWEEN, "around": Mode.AROUND, "evenly": Mode.EVENLY}.get(justify, -1)


func _visible_children() -> Array[Control]:
	var out: Array[Control] = []
	for c in get_children():
		if c is Control and c.visible and not c.top_level:
			out.append(c)
	return out


func _get_minimum_size() -> Vector2:
	var main := 0.0
	var cross := 0.0
	var kids := _visible_children()
	for c in kids:
		var m := c.get_combined_minimum_size()
		main += m.y if vertical else m.x
		cross = maxf(cross, m.x if vertical else m.y)
	main += gap * maxi(kids.size() - 1, 0)
	return Vector2(cross, main) if vertical else Vector2(main, cross)


func _notification(what: int) -> void:
	if what != NOTIFICATION_SORT_CHILDREN:
		return
	var kids := _visible_children()
	if kids.is_empty():
		return
	var total := size.y if vertical else size.x
	var used := 0.0
	for c in kids:
		var m := c.get_combined_minimum_size()
		used += m.y if vertical else m.x
	var free := maxf(total - used, 0.0)
	var n := kids.size()
	var start := 0.0
	var step := float(gap)
	match mode:
		Mode.BETWEEN:
			step = free / (n - 1) if n > 1 else 0.0
		Mode.AROUND:
			step = free / n
			start = step * 0.5
		Mode.EVENLY:
			step = free / (n + 1)
			start = step
	var pos := start
	for c in kids:
		var m := c.get_combined_minimum_size()
		var main := m.y if vertical else m.x
		var rect := Rect2(0.0, pos, size.x, main) if vertical else Rect2(pos, 0.0, main, size.y)
		fit_child_in_rect(c, rect)
		pos += main + step
