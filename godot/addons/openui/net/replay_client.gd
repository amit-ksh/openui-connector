## Offline transport: plays back a recorded stream with its original timing.
## File/array format: [{"t": ms_offset, "text": "..."}, ...] (see OUILLMClient.save_recording).
## Same signals and polling contract as OUILLMClient, so the host cannot tell them apart.
class_name OUIReplayClient
extends OUITransport

## 1.0 = original timing, 2.0 = twice as fast, 0 = emit everything on the next poll.
var speed := 1.0

var _events: Array = []
var _next := 0
var _t0 := 0
var _active := false


## Load a recording from a JSON file. Returns the events ([] on error).
static func load_file(path: String) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var j: Variant = JSON.parse_string(f.get_as_text())
	return j if j is Array else []


func load_events(events: Array) -> void:
	_events = events


func load_path(path: String) -> bool:
	_events = load_file(path)
	return not _events.is_empty()


## `_messages` is ignored (the recording is fixed); kept for interface parity.
func start(_messages: Array = []) -> int:
	session_id += 1
	full_text = ""
	_next = 0
	_t0 = Time.get_ticks_msec()
	_active = true
	if _events.is_empty():
		_active = false
		failed.emit("No recording loaded")
	return session_id


func cancel() -> void:
	_active = false


func is_active() -> bool:
	return _active


func poll() -> void:
	if not _active:
		return
	var sid := session_id
	var elapsed := float(Time.get_ticks_msec() - _t0) * speed if speed > 0.0 else INF
	while _next < _events.size() and float(_events[_next].get("t", 0)) <= elapsed:
		var text := String(_events[_next].get("text", ""))
		_next += 1
		if text != "":
			full_text += text
			delta.emit(text)
			if sid != session_id or not _active:
				return
	if _next >= _events.size():
		_active = false
		finished.emit(full_text)
