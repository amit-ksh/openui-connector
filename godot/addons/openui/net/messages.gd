## Chat history building and the stored-message protocol (spec prompt.md sections 6 and 7).
##
## Stored form (what a host persists):
##   assistant: "]]>openui:content?library=id%40ver\n<program>\n]]>openui:end"
##   user action: "]]>openui:content\n<message>\n]]>openui:context\n[\"User clicked: <message>\", {formState}, <context>]"
## Model-visible form: markers and context/form-state sections of assistant turns are
## dropped (program text only); an action turn becomes "<message>\ncontext and form values = <JSON>".
class_name OUIMessages
extends RefCounted

const MARKER := "]]>openui:"
const CONTENT_MARKER := "]]>openui:content"


## Wrap a program as a stored assistant message.
static func wrap_stored(source: String, library_id: String = "", library_version: String = "", complete: bool = true) -> String:
	var head := CONTENT_MARKER
	if library_id != "":
		var lib := library_id if library_version == "" else "%s@%s" % [library_id, library_version]
		head += "?library=" + lib.uri_encode().replace("%20", "+")
	var s := head + "\n" + source
	if complete:
		s += "\n" + MARKER + "end"
	return s


## Stored user turn for an action: message plus [ "User clicked: msg", formState, context? ].
static func wrap_user_action(message: String, form_state: Dictionary = {}, context: Variant = null) -> String:
	var ctx: Array = ["User clicked: " + message, form_state]
	if context != null:
		ctx.append(context)
	return "%s\n%s\n%scontext\n%s" % [CONTENT_MARKER, message, MARKER, OUIJsonCompact.stringify(ctx)]


## Split a stored message into {"has_markers", "content", "context"}. Last content wins;
## a content marker in the middle of a line starts a new line there.
static func parse_stored(text: String) -> Dictionary:
	var lines: Array[String] = []
	for raw in text.replace("\r\n", "\n").split("\n"):
		var line: String = raw
		while true:
			var at := line.find(CONTENT_MARKER, 1)
			if line.begins_with(MARKER) or at < 0:
				break
			var after := at + CONTENT_MARKER.length()
			if after == line.length() or line[after] == "?":
				lines.append(line.substr(0, at))
				line = line.substr(at)
			else:
				break
		lines.append(line)
	var has_markers := false
	var content_lines: Array[String] = []
	var context_lines: Array[String] = []
	var kind := ""
	for line in lines:
		if line.begins_with(MARKER):
			has_markers = true
			var rest := line.substr(MARKER.length())
			kind = rest.get_slice("?", 0)
			if kind == "content":
				content_lines = []  # the last content section wins
				context_lines = []
			continue
		match kind:
			"content":
				content_lines.append(line)
			"context":
				context_lines.append(line)
	if not has_markers:
		return {"has_markers": false, "content": text, "context": ""}
	return {"has_markers": true, "content": "\n".join(content_lines), "context": "\n".join(context_lines)}


## Assistant turn as the model should see it: the program text only.
static func assistant_for_model(stored: String) -> String:
	return parse_stored(stored)["content"]


## User turn as the model should see it.
static func user_for_model(stored: String) -> String:
	var p := parse_stored(stored)
	if p["context"] != "":
		return "%s\ncontext and form values = %s" % [p["content"], p["context"]]
	return p["content"]


## Build the `messages` array: system prompt, then the turns in order.
## `turns` = [{"role": "user"|"assistant", "content": <stored or plain text>}, ...].
static func build(system_prompt: String, turns: Array) -> Array:
	var out: Array = [{"role": "system", "content": system_prompt}]
	for t in turns:
		var role := String(t.get("role", "user"))
		var content := String(t.get("content", ""))
		out.append({"role": role, "content": assistant_for_model(content) if role == "assistant" else user_for_model(content)})
	return out
