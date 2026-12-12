@tool
## Conversation state for the dock: stored turns, the current program and the history.
##
## The first prompt generates a whole program. Later prompts use edit mode: the model
## answers with only the changed statements and OUIMerge folds them into the program,
## so existing statements (and the runtime's $state) survive.
class_name OUIConversation
extends RefCounted

var lib: OUILibrary
## Tool descriptions given to the model (see OUIEditorTools.specs()).
var tool_specs: Array = []
## Stored turns: [{"role": "user"|"assistant", "content": stored message}].
var turns: Array = []
## The current merged program.
var source := ""
## Finished generations: [{"prompt": String, "source": String}].
var history: Array = []

var _base := ""
var _prompt := ""
var _user_text := ""
var _edit := false


func _init(library: OUILibrary, tools: Array = []) -> void:
	lib = library
	tool_specs = tools


func has_program() -> bool:
	return source != ""


## True when the running generation answers with a patch to merge.
func is_edit() -> bool:
	return _edit


func system_prompt(edit: bool) -> String:
	var rules: Array = ["The UI is shown inside the Godot editor. Prefer sliders, switches and inputs bound to $variables, and tools for reading or changing the scene."]
	rules.append_array(OUIPromptBuilder.TOOL_USE_RULES)
	var options := {"tools": tool_specs, "editMode": edit, "additionalRules": rules}
	return OUIPromptBuilder.generate(lib.spec, options)


## Start a generation. Returns the `messages` array for the transport.
## `context` (e.g. the selection) is appended to the user turn as JSON when not null.
func begin(prompt: String, context: Variant = null) -> Array:
	_edit = has_program()
	_base = source
	_prompt = prompt
	_user_text = prompt
	if context != null:
		_user_text += "\n\nEditor context: " + JSON.stringify(context)
	return OUIMessages.build(system_prompt(_edit), turns + [{"role": "user", "content": _user_text}])


## The program to show for the model output so far. While streaming in edit mode only
## complete lines are merged, so a half-written statement never replaces a good one.
func program_for(output: String, complete: bool) -> String:
	if not _edit:
		return output
	if not complete:
		var cut := output.rfind("\n")
		output = "" if cut < 0 else output.substr(0, cut + 1)
	return OUIMerge.merge(_base, output)


## Record the finished generation. Returns the final program.
func finish(output: String) -> String:
	source = program_for(output, true)
	turns.append({"role": "user", "content": _user_text})
	turns.append({"role": "assistant", "content": OUIMessages.wrap_stored(source)})
	history.append({"prompt": _prompt, "source": source})
	return source


## Start over (new conversation).
func reset() -> void:
	turns.clear()
	history.clear()
	source = ""


## Name of the recorded stream (samples/<name>.stream.json) that fits a prompt, or "".
## `current_source` lets "add a reset button" pick the follow-up patch only when it applies.
static func offline_sample(prompt: String, current_source: String = "") -> String:
	var p := prompt.to_lower()
	if current_source.contains("apply_row") and ("reset" in p or "undo" in p):
		return "node_tuning_reset"
	for rule in [
		[["shop", "store", "buy", "armour", "inventory"], "shop"],
		[["dashboard", "metric", "chart", "stats", "revenue"], "dashboard"],
		[["node", "select", "tune", "tuning", "character", "slider", "property", "panel"], "node_tuning"],
	]:
		for word in rule[0]:
			if word in p:
				return rule[1]
	return ""
