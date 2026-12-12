## Destructible terrain for Ridgeline Duel: a heightmap of solid ground (no caves).
## `top[i]` is the y of the ground surface at column i (y grows downward). Pure data, no nodes.
class_name DuelTerrain
extends RefCounted

const STEP := 2.0  # world pixels per column

var width := 1000.0
var height := 900.0
var top := PackedFloat32Array()


func _init(w := 1000.0, h := 900.0) -> void:
	width = w
	height = h
	top.resize(int(w / STEP) + 1)
	top.fill(h * 0.6)


## Rolling ridges from a few seeded sine waves.
func generate(rng: RandomNumberGenerator) -> void:
	var base := height * 0.62
	var waves := []
	for i in 4:
		waves.append({"a": rng.randf_range(25.0, 70.0) / (i + 1) * 1.6, "f": rng.randf_range(0.004, 0.012) * (i + 1) * 0.7, "p": rng.randf() * TAU})
	for i in top.size():
		var x := i * STEP
		var y := base
		for w in waves:
			y += w["a"] * sin(x * w["f"] + w["p"])
		top[i] = clampf(y, height * 0.35, height * 0.85)
	# flatten two landing pads so tanks start level
	_flat(140.0)
	_flat(width - 140.0)


func _flat(cx: float) -> void:
	var c := clampi(int(cx / STEP), 0, top.size() - 1)
	var y := top[c]
	for i in range(maxi(c - 12, 0), mini(c + 13, top.size())):
		top[i] = lerpf(top[i], y, 0.9)


func surface_y(x: float) -> float:
	var f := clampf(x / STEP, 0.0, float(top.size() - 1))
	var i := int(f)
	var j := mini(i + 1, top.size() - 1)
	return lerpf(top[i], top[j], f - i)


func is_solid(x: float, y: float) -> bool:
	return y >= surface_y(x)


## Remove a circle (`ry` == 0 means a circle of radius `rx`; otherwise an ellipse rx by ry).
## Carving only lowers the surface where the shape reaches it. Returns the columns changed.
func carve(cx: float, cy: float, rx: float, ry := 0.0) -> int:
	if ry <= 0.0:
		ry = rx
	var changed := 0
	var i0 := maxi(int((cx - rx) / STEP), 0)
	var i1 := mini(int((cx + rx) / STEP) + 1, top.size() - 1)
	for i in range(i0, i1 + 1):
		var dx := (i * STEP - cx) / rx
		if absf(dx) >= 1.0:
			continue
		var dy := ry * sqrt(1.0 - dx * dx)
		# only where the shape touches the ground (no floating caves in a heightmap)
		if cy - dy <= top[i] and cy + dy > top[i]:
			top[i] = minf(cy + dy, height)
			changed += 1
	return changed


func duplicate_terrain() -> DuelTerrain:
	var t := DuelTerrain.new(width, height)
	t.top = top.duplicate()
	return t
