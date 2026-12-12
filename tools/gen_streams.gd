## Regenerates the offline demo recordings (samples/*.stream.json) from the .oui samples.
##
##   tools/godot.sh --headless --path godot --script ../tools/gen_streams.gd
##
## Each program is cut into token-sized pieces (2 to 8 characters) with 15 to 40 ms of
## jitter between them, in the format OUIReplayClient reads: [{"t": ms, "text": "..."}].
## The seed is fixed, so the output is reproducible.
extends SceneTree

const SAMPLES_DIR := "res://addons/openui/samples/"
const NAMES := ["dashboard", "shop", "node_tuning", "node_tuning_reset", "showcase"]


func _init() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261219
	for n in NAMES:
		var text := FileAccess.get_file_as_string(SAMPLES_DIR + n + ".oui")
		if text == "":
			push_error("missing sample " + n)
			continue
		var out := FileAccess.open(SAMPLES_DIR + n + ".stream.json", FileAccess.WRITE)
		out.store_string(_encode(_split(text, rng)))
		print("wrote %s.stream.json" % n)
	quit()


func _split(text: String, rng: RandomNumberGenerator) -> Array:
	var events: Array = []
	var t := 0
	var pos := 0
	while pos < text.length():
		var len := rng.randi_range(2, 8)
		events.append({"t": t, "text": text.substr(pos, len)})
		pos += len
		t += rng.randi_range(15, 40)
	return events


## One event per line keeps the files diff-friendly.
func _encode(events: Array) -> String:
	var lines := PackedStringArray()
	for e in events:
		lines.append("  " + JSON.stringify(e))
	return "[\n" + ",\n".join(lines) + "\n]\n"
