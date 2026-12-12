## Incremental Server-Sent Events parser for OpenAI-style streams.
##
## Feed raw bytes as they arrive. The parser splits on the newline byte (0x0A can
## never appear inside a multi-byte UTF-8 sequence), so a line is decoded only once
## it is complete and a code point split across two network chunks stays intact.
class_name OUISSEParser
extends RefCounted

var _buf := PackedByteArray()
var _scan := 0
var _data_lines: Array[String] = []


## Append bytes; returns the payloads (joined `data:` lines) of all events completed by them.
func feed(bytes: PackedByteArray) -> Array[String]:
	_buf.append_array(bytes)
	var events: Array[String] = []
	while true:
		var nl := _buf.find(10, _scan)
		if nl < 0:
			_scan = _buf.size()
			break
		var end := nl
		if end > 0 and _buf[end - 1] == 13:
			end -= 1
		var line := _buf.slice(0, end).get_string_from_utf8()
		_buf = _buf.slice(nl + 1)
		_scan = 0
		_line(line, events)
	return events


## End of stream: flush an unterminated last line and any pending event.
func finish() -> Array[String]:
	var events: Array[String] = []
	if not _buf.is_empty():
		var end := _buf.size()
		if _buf[end - 1] == 13:
			end -= 1
		var line := _buf.slice(0, end).get_string_from_utf8()
		_buf = PackedByteArray()
		_scan = 0
		_line(line, events)
	_dispatch(events)
	return events


func _line(line: String, events: Array[String]) -> void:
	if line == "":
		_dispatch(events)
	elif line.begins_with(":"):
		return  # comment / keep-alive
	elif line.begins_with("data:"):
		var v := line.substr(5)
		if v.begins_with(" "):
			v = v.substr(1)
		_data_lines.append(v)
	# other fields (event:, id:, retry:) are irrelevant for chat completions


func _dispatch(events: Array[String]) -> void:
	if _data_lines.is_empty():
		return
	events.append("\n".join(_data_lines))
	_data_lines.clear()


## Interpret one event payload of a chat-completions stream.
## Returns {"done": bool, "text": String, "error": String}.
static func parse_event(data: String) -> Dictionary:
	var out := {"done": false, "text": "", "error": ""}
	var s := data.strip_edges()
	if s == "[DONE]":
		out["done"] = true
		return out
	var parser := JSON.new()
	if parser.parse(s) != OK or not parser.data is Dictionary:
		return out  # tolerate non-JSON keep-alive payloads silently
	var j: Dictionary = parser.data
	if j.has("error") and j["error"] != null:
		var e: Variant = j["error"]
		out["error"] = String(e.get("message", JSON.stringify(e))) if e is Dictionary else String(e)
		return out
	var choices: Variant = j.get("choices")
	if choices is Array and not choices.is_empty() and choices[0] is Dictionary:
		var c: Dictionary = choices[0]
		var d: Variant = c.get("delta")
		if d is Dictionary and d.get("content") is String:
			out["text"] = d["content"]
		elif c.get("text") is String:
			out["text"] = c["text"]
		elif c.get("message") is Dictionary and c["message"].get("content") is String:
			out["text"] = c["message"]["content"]  # non-streaming reply
	return out
