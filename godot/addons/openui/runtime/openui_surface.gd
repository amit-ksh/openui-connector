## A Control that turns OpenUI Lang (written by an LLM, or replayed from a recording) into
## native Godot Controls inside your game. No editor APIs: it works in exported builds.
##
##   @onready var ui: OpenUISurface = $OpenUISurface
##
##   func _ready() -> void:
##       ui.provider = "nebius_flash"      # preset: nebius_flash, nebius_pro, openai or custom
##       # custom: ui.base_url = "http://localhost:11434/v1"; ui.model = "llama3.1"
##       # key: ui.api_key, else OPENUI_API_KEY, else the preset's variable (e.g. NEBIUS_API_KEY)
##       ui.offline_stream = "res://demo/shop/shop.stream.json"   # used when there is no key
##       ui.register_tool("get_inventory", _get_inventory, {"description": "List shop items"})
##       ui.register_tool("buy_item", _buy_item, {"description": "Buy one item",
##               "inputSchema": {"type": "object", "properties": {"item_id": {"type": "string"}},
##               "required": ["item_id"]}}, OpenUISurface.RISK_MEDIUM)
##       ui.register_action("EquipItem", _on_equip)     # model may write @EquipItem("sword")
##       ui.host_event.connect(_on_host_event)          # @ToAssistant, @OpenUrl, ...
##
##   func _on_npc_talk() -> void:
##       ui.generate("Show the shop for a level %d ranger" % level)
##       # later prompts edit the existing UI (edit-merge) and keep its state:
##       ui.generate("Add a sell button")
##       # or without any model: ui.render_source(text) / ui.render_stream(transport)
##
## Theme: the surface never forces a theme. It inherits from its parents, so the generated
## UI looks like the rest of your game. Define the `OUI*` type variations in your Theme
## (see OUITheme.make() for the list) to restyle cards, buttons and labels; `use_default_theme`
## applies OUITheme.make() only when no ancestor has a theme.
##
## Tools are the only way generated UI touches your game: a `Query("get_inventory")` calls
## the Callable you registered, nothing else. The API key is never saved into a scene.
class_name OpenUISurface
extends Control

## A tool call is about to run: `tool_called(name, args, risk)`. Use it to log, or to gate.
signal tool_called(tool_name: String, args: Dictionary, risk: int)
## A host event from the generated UI: `{type, humanFriendlyMessage, params, formState}`.
signal host_event(event: Dictionary)
signal generation_started(prompt: String)
## The stream ended and the UI is complete. `source` is the full program text.
signal generation_finished(source: String)
signal generation_failed(message: String)

enum { RISK_READ, RISK_LOW, RISK_MEDIUM, RISK_HIGH }

const DEFAULT_LIBRARY := "res://addons/openui/libraries/openui-godot.library.json"

## LibrarySpec JSON file. Empty means the bundled Godot library.
@export_file("*.json") var library_path: String = ""
## Provider preset (see OUIProviders): endpoint, model, max_tokens and request options.
@export_enum("nebius_flash", "nebius_pro", "openai", "custom") var provider: String = "nebius_flash"
## Base URL of an OpenAI-compatible API (".../v1"). Used when `provider` is "custom".
@export var base_url: String = "https://api.openai.com/v1"
## Model name. Used when `provider` is "custom".
@export var model: String = "gpt-4o-mini"
## Recorded stream (`[{"t": ms, "text": "..."}]`) played when no API key is available.
@export_file("*.json") var offline_stream: String = ""
## Playback speed of the offline stream (1.0 = recorded timing).
@export var offline_speed: float = 1.0
## Apply OUITheme.make() when no ancestor Control provides a theme.
@export var use_default_theme: bool = true
## Move focus to the first button/field when a stream ends (keyboard and gamepad).
@export var auto_focus: bool = true
## Extra rules appended to the system prompt, e.g. "The player has 300 gold."
@export_multiline var extra_rules: String = ""

## Keep the live stream in `last_recording` (replayable: `[{"t": ms, "text": ...}]`).
var record_stream := false
## Recording of the last live generation (empty unless `record_stream` was set).
var last_recording: Array = []

## LibrarySpec as a Dictionary (alternative to `library_path`, set before first use).
var library: Dictionary = {}
## Optional `func(messages: Array) -> OUITransport` replacing the built-in OpenAI-compatible
## client (another provider, a local server, a test double). Takes precedence over the key.
var transport_factory: Callable = Callable()
## Runtime-only key; plain `var` so it is never written into a scene. Falls back to OPENUI_API_KEY.
var api_key: String = ""

var runtime: OUIRuntime
var reconciler: OUIReconciler
## Program text currently shown.
var source: String = ""

var _scroll: ScrollContainer
var _content: VBoxContainer
var _lib: OUILibrary
var _tools := {}          # name -> Callable(args)
var _tool_specs := {}     # name -> {name, description, inputSchema, outputSchema}
var _tool_risk := {}      # name -> RISK_*
var _tool_impl := {}      # name -> the game's Callable
var _action_handlers := {}  # custom action name -> Callable(event)
var _action_specs := {}   # name -> {signature, description, params}
var _transport: OUITransport
var _turns: Array = []    # chat history for follow-ups
var _prompt := ""
var _editing := false     # the running stream is an edit patch to merge at the end
var _patch := ""
var _focus_pending := false


func _ready() -> void:
	if use_default_theme and not _has_inherited_theme():
		theme = OUITheme.make()
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content)
	reconciler = OUIReconciler.new()
	reconciler.reconciled.connect(_on_reconciled)
	add_child(reconciler)
	set_process(false)


func _exit_tree() -> void:
	stop()
	if runtime != null:
		runtime.dispose()


func _process(_delta: float) -> void:
	if _transport != null and _transport.is_active():
		_transport.poll()
	else:
		set_process(false)


# ── Registration ────────────────────────────────────────────────────────────

## Expose a game function to generated UI as `Query("name", ...)` / `Mutation("name", ...)`.
## `callable(args: Dictionary)` returns a value, an `OUIRuntime.ToolError`, or an
## `OUIRuntime.Pending` to settle later. `schema` is optional documentation for the model:
## `{description, inputSchema, outputSchema}` (JSON Schema). `risk` is metadata for
## `tool_called` listeners.
func register_tool(tool_name: String, callable: Callable, schema: Dictionary = {}, risk: int = RISK_READ) -> void:
	_tools[tool_name] = _call_tool.bind(tool_name)
	_tool_risk[tool_name] = risk
	var spec := schema.duplicate()
	spec["name"] = tool_name
	_tool_specs[tool_name] = spec
	_tool_impl[tool_name] = callable
	if runtime != null:
		runtime.tools = _tools


## Define a custom `@Name(...)` action. `callable(event: Dictionary)` receives the host event
## (`event.params` holds the call arguments by name). `schema` is `{description, params}`
## where params is a JSON Schema object; it is added to the library and the system prompt.
func register_action(action_name: String, callable: Callable, schema: Dictionary = {}) -> void:
	_action_handlers[action_name] = callable
	var params: Dictionary = schema.get("params", {"type": "object", "properties": {}})
	var names: Array = (params.get("properties", {}) as Dictionary).keys()
	_action_specs[action_name] = {
		"signature": "%s(%s)" % [action_name, ", ".join(names)],
		"description": String(schema.get("description", "")),
		"params": params,
	}
	_lib = null  # rebuilt with the new action on next use


func _call_tool(args: Variant, tool_name: String) -> Variant:
	var a: Dictionary = args if typeof(args) == TYPE_DICTIONARY else {}
	tool_called.emit(tool_name, a, _tool_risk.get(tool_name, RISK_READ))
	return _tool_impl[tool_name].call(a)


# ── Rendering entry points ──────────────────────────────────────────────────

## Show a complete program immediately (no network). Replaces the current UI and its state.
func render_source(text: String) -> void:
	stop()
	_begin_runtime()
	source = text
	runtime.set_source(text, false)
	_focus_pending = auto_focus


## Show whatever `transport` streams (OUILLMClient, OUIReplayClient or your own OUITransport
## subclass). The surface connects its signals, calls `transport.start(messages)` and polls it.
## Replaces the current UI.
func render_stream(transport: OUITransport, messages: Array = []) -> void:
	stop()
	_begin_runtime()
	_editing = false
	_attach(transport)
	transport.start(messages)
	set_process(true)


## Ask the model for UI. The first call builds a new UI; later calls edit the existing one
## (edit-merge: unchanged statements and their state are kept). Without an API key the
## `offline_stream` recording is replayed instead.
func generate(prompt: String) -> void:
	stop()
	var key := OUIProviders.resolve_api_key(api_key, provider)
	var custom := transport_factory.is_valid()
	var offline := not custom and key == "" and offline_stream != ""
	if not custom and not offline and key == "":
		generation_failed.emit("No API key (set OPENUI_API_KEY, the provider's variable or OpenUISurface.api_key) and no offline_stream")
		return
	_prompt = prompt
	_editing = not offline and source != "" and runtime != null
	_patch = ""
	var transport: OUITransport
	var messages: Array = []
	if offline:
		var replay := OUIReplayClient.new()
		replay.speed = offline_speed
		if not replay.load_path(offline_stream):
			generation_failed.emit("Cannot read offline stream: " + offline_stream)
			return
		transport = replay
	else:
		var turns := _turns.duplicate()
		turns.append({"role": "user", "content": prompt})
		messages = OUIMessages.build(system_prompt(_editing), turns)
		if custom:
			transport = transport_factory.call(messages)
		else:
			var llm := OUIProviders.make_client(provider, base_url, model, key)
			llm.record = record_stream
			transport = llm
	if not _editing:
		_begin_runtime()
		source = ""
	_attach(transport)
	generation_started.emit(prompt)
	transport.start(messages)
	set_process(true)


## The system prompt this surface sends (library + registered tools and actions).
func system_prompt(edit_mode := false) -> String:
	var tool_list: Array = []
	for n in _tool_specs:
		tool_list.append(_tool_specs[n])
	var rules: Array = OUIPromptBuilder.TOOL_USE_RULES.duplicate() if not tool_list.is_empty() else []
	if extra_rules != "":
		rules.append(extra_rules)
	var options := {"tools": tool_list, "editMode": edit_mode}
	if not rules.is_empty():
		options["additionalRules"] = rules
	return OUIPromptBuilder.generate(_library().spec, options)


## Abort a running stream. The UI keeps what has arrived so far.
func stop() -> void:
	if _transport != null:
		_transport.cancel()
		_detach()
	set_process(false)
	if runtime != null and runtime.streaming:
		runtime.push_chunk("", true)


## Remove the UI, its state and the conversation history.
func clear() -> void:
	stop()
	if reconciler != null:
		reconciler.unbind()
	if runtime != null:
		runtime.dispose()
		runtime = null
	source = ""
	_turns.clear()


## True while a stream is running.
func is_generating() -> bool:
	return _transport != null and _transport.is_active()


## Errors of the current program (parser, runtime, failed tools).
func get_errors() -> Array:
	if runtime == null:
		return []
	return runtime.get_errors(reconciler.last_errors if reconciler != null else [])


# ── Internals ───────────────────────────────────────────────────────────────

func _has_inherited_theme() -> bool:
	var p := get_parent()
	while p != null:
		if p is Control and (p as Control).theme != null:
			return true
		if p is Window and (p as Window).theme != null:
			return true
		p = p.get_parent()
	return false


func _library() -> OUILibrary:
	if _lib == null:
		var spec: Dictionary = library
		if spec.is_empty():
			var path := library_path if library_path != "" else DEFAULT_LIBRARY
			var f := FileAccess.open(path, FileAccess.READ)
			var parsed: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
			spec = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
		spec = spec.duplicate(true)
		if not _action_specs.is_empty():
			var schema: Dictionary = spec.get("schema", {})
			var schema_actions: Dictionary = schema.get("actions", {})
			var top_actions: Dictionary = spec.get("actions", {})
			for n in _action_specs:
				schema_actions[n] = {"description": _action_specs[n]["description"], "params": _action_specs[n]["params"]}
				top_actions[n] = {"signature": _action_specs[n]["signature"], "description": _action_specs[n]["description"]}
			schema["actions"] = schema_actions
			spec["schema"] = schema
			spec["actions"] = top_actions
		_lib = OUILibrary.from_spec(spec)
	return _lib


func _begin_runtime() -> void:
	if reconciler != null:
		reconciler.unbind()
	if runtime != null:
		runtime.dispose()
	runtime = OUIRuntime.new(_library())
	runtime.tools = _tools
	runtime.host_event.connect(_on_runtime_event)
	reconciler.bind(runtime, _content)


func _on_runtime_event(event: Dictionary) -> void:
	var h: Variant = _action_handlers.get(event.get("type", ""))
	if h != null and h.is_valid():
		h.call(event)
	host_event.emit(event)


func _attach(transport: OUITransport) -> void:
	_detach()
	_transport = transport
	transport.delta.connect(_on_delta)
	transport.finished.connect(_on_finished)
	transport.failed.connect(_on_failed)


func _detach() -> void:
	if _transport == null:
		return
	if _transport.delta.is_connected(_on_delta):
		_transport.delta.disconnect(_on_delta)
		_transport.finished.disconnect(_on_finished)
		_transport.failed.disconnect(_on_failed)
	_transport = null


func _on_delta(text: String) -> void:
	if _editing:
		_patch += text  # an edit patch is merged once complete, so half statements never show
		return
	source += text
	runtime.push_chunk(text, false)


func _on_finished(full_text: String) -> void:
	if _transport is OUILLMClient:
		last_recording = (_transport as OUILLMClient).recording
	_detach()
	set_process(false)
	if _editing:
		source = OUIMerge.merge(source, OUISource.strip_fences(_patch))
		runtime.set_source(source, false)
	else:
		source = full_text if source == "" else source
		runtime.push_chunk("", true)
	if _prompt != "":
		_turns.append({"role": "user", "content": _prompt})
		_turns.append({"role": "assistant", "content": OUIMessages.wrap_stored(source)})
		_prompt = ""
	_focus_pending = auto_focus
	generation_finished.emit(source)


func _on_failed(message: String) -> void:
	_detach()
	set_process(false)
	if runtime != null and runtime.streaming:
		runtime.push_chunk("", true)
	_prompt = ""
	generation_failed.emit(message)


func _on_reconciled(_errors: Array) -> void:
	if _focus_pending and runtime != null and not runtime.streaming:
		_focus_pending = false
		focus_first()


## Give keyboard/gamepad focus to the first enabled interactive control of the UI.
func focus_first() -> void:
	var c := _find_focusable(_content)
	if c != null and is_inside_tree():
		c.grab_focus()


func _find_focusable(node: Node) -> Control:
	for child in node.get_children():
		if child is Control:
			var c := child as Control
			if not c.is_visible_in_tree():
				continue
			var disabled: bool = (c is BaseButton and (c as BaseButton).disabled) or (c is LineEdit and not (c as LineEdit).editable)
			if c.focus_mode == Control.FOCUS_ALL and not disabled:
				return c
		var found := _find_focusable(child)
		if found != null:
			return found
	return null
