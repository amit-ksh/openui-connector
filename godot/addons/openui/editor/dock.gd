@tool
## The OpenUI dock: prompt box, live native preview, source, diagnostics and history.
##
## Flow: Send -> OUIConversation builds the messages -> a transport (live LLM or offline
## replay) streams text -> deltas go into one OUIRuntime -> OUIReconciler keeps real
## Controls in sync. The dock polls the transport in _process; no threads.
class_name OUIDock
extends VBoxContainer

const LIBRARY_PATH := "res://addons/openui/libraries/openui-godot.library.json"
const SAMPLES_DIR := "res://addons/openui/samples/"
const AUTO_SAMPLE := "Auto (match prompt)"
const OFFLINE_SAMPLES := ["node_tuning", "shop", "dashboard", "showcase"]
const OK_COLOR := Color(0.45, 0.8, 0.5)
const BUSY_COLOR := Color(0.95, 0.75, 0.3)
const ERR_COLOR := Color(0.95, 0.4, 0.4)

var settings: OUIEditorSettings
var tools: OUIEditorTools

var _conv: OUIConversation
var _runtime: OUIRuntime
var _reconciler := OUIReconciler.new()
var _transport: OUITransport
var _output := ""
var _source_dirty := false
var _error_ids: Array = []
var _last_diag := ""
var _confirm_answer: OUIRuntime.Pending

var _status := Label.new()
var _prompt := LineEdit.new()
var _send := Button.new()
var _stop := Button.new()
var _sample := OptionButton.new()
var _context := Label.new()
var _share := CheckBox.new()
var _tabs := TabContainer.new()
var _ui_host := VBoxContainer.new()
var _source := CodeEdit.new()
var _diag := Tree.new()
var _fix := Button.new()
var _history := ItemList.new()
var _confirm_dialog := ConfirmationDialog.new()
var _settings_dialog: OUISettingsDialog


func _init(editor_settings: OUIEditorSettings, editor_tools: OUIEditorTools) -> void:
	settings = editor_settings
	tools = editor_tools
	tools.confirm = _ask_confirm
	name = "OpenUI"


func _ready() -> void:
	_conv = OUIConversation.new(OUILibrary.load_file(LIBRARY_PATH), OUIEditorTools.specs())
	_build_ui()
	add_child(_reconciler)
	_reconciler.reconciled.connect(_on_reconciled)
	_new_runtime()
	refresh_context()
	_show_idle()


func _exit_tree() -> void:
	if _transport != null:
		_transport.cancel()
	_reconciler.unbind()
	if _runtime != null:
		_runtime.dispose()


func _process(_delta: float) -> void:
	if _transport != null:
		_transport.poll()
	if _source_dirty:
		_source_dirty = false
		_refresh_source(_conv.program_for(_output, false) if _transport != null else _conv.source)


# ── UI construction ─────────────────────────────────────────────────────────

func _build_ui() -> void:
	custom_minimum_size = Vector2(340, 420)
	var top := HBoxContainer.new()
	add_child(top)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	top.add_child(_status)
	var gear := Button.new()
	gear.text = "Settings"
	gear.pressed.connect(func() -> void: _settings_dialog.open())
	top.add_child(gear)

	var row := HBoxContainer.new()
	add_child(row)
	_prompt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prompt.placeholder_text = "Describe the UI, e.g. a tuning panel for this node"
	_prompt.text_submitted.connect(func(_t: String) -> void: _on_send())
	row.add_child(_prompt)
	_send.text = "Send"
	_send.pressed.connect(_on_send)
	row.add_child(_send)
	_stop.text = "Stop"
	_stop.pressed.connect(_on_stop)
	row.add_child(_stop)

	_sample.tooltip_text = "Offline mode: which recorded stream to replay"
	_sample.add_item(AUTO_SAMPLE)
	for s in OFFLINE_SAMPLES:
		_sample.add_item(s)
	add_child(_sample)

	var strip := HBoxContainer.new()
	add_child(strip)
	_context.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_context.clip_text = true
	strip.add_child(_context)
	_share.text = "share"
	_share.tooltip_text = "Send the selected node's name, class and properties with your prompt"
	_share.button_pressed = bool(settings.get_value(OUIEditorSettings.KEY_SHARE))
	_share.toggled.connect(func(on: bool) -> void: settings.set_value(OUIEditorSettings.KEY_SHARE, on))
	strip.add_child(_share)

	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tabs)
	var scroll := ScrollContainer.new()
	scroll.name = "UI"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.theme = OUITheme.make()
	_ui_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_ui_host)
	_tabs.add_child(scroll)

	_source.name = "Source"
	_source.editable = false
	_source.gutters_draw_line_numbers = true
	_tabs.add_child(_source)

	var diag_box := VBoxContainer.new()
	diag_box.name = "Diagnostics"
	_diag.columns = 3
	_diag.hide_root = true
	_diag.column_titles_visible = true
	for i in 3:
		_diag.set_column_title(i, ["Code", "Statement", "Message"][i])
		_diag.set_column_expand(i, i == 2)
	_diag.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diag_box.add_child(_diag)
	_fix.text = "Send fixes to model"
	_fix.pressed.connect(_on_send_fixes)
	diag_box.add_child(_fix)
	_tabs.add_child(diag_box)

	_history.name = "History"
	_history.item_selected.connect(_on_history_selected)
	_tabs.add_child(_history)

	add_child(_confirm_dialog)
	_confirm_dialog.title = "OpenUI wants to change the scene"
	_confirm_dialog.confirmed.connect(func() -> void: _answer_confirm(true))
	_confirm_dialog.canceled.connect(func() -> void: _answer_confirm(false))
	_settings_dialog = OUISettingsDialog.new(settings)
	_settings_dialog.confirmed.connect(_show_idle)
	add_child(_settings_dialog)


# ── Sending and streaming ───────────────────────────────────────────────────

func is_busy() -> bool:
	return _transport != null


func _on_send() -> void:
	var text := _prompt.text.strip_edges()
	if text != "":
		generate(text)
		_prompt.clear()


## Start a generation for `prompt` (also usable from other editor code).
func generate(prompt: String) -> void:
	if is_busy():
		return
	var transport := _make_transport(prompt)
	if transport == null:
		return
	tools.begin_generation()
	var messages := _conv.begin(prompt, _selection_context())
	if not _conv.is_edit():
		_new_runtime()
	_output = ""
	_transport = transport
	transport.delta.connect(_on_delta)
	transport.finished.connect(_on_finished)
	transport.failed.connect(_on_failed)
	transport.start(messages)
	_set_status("streaming...", BUSY_COLOR)
	_update_buttons()


func _make_transport(prompt: String) -> OUITransport:
	if bool(settings.get_value(OUIEditorSettings.KEY_OFFLINE)):
		var name := ""
		if _sample.selected > 0:
			name = _sample.get_item_text(_sample.selected)
		else:
			name = OUIConversation.offline_sample(prompt, _conv.source)
			if name == "":
				name = OFFLINE_SAMPLES[0]
		var replay := OUIReplayClient.new()
		if not replay.load_path(SAMPLES_DIR + name + ".stream.json"):
			_set_status("missing sample " + name, ERR_COLOR)
			return null
		return replay
	var client := settings.make_llm_client()
	if client.api_key == "":
		_set_status("no API key: open Settings or enable Offline mode", ERR_COLOR)
		return null
	return client


func _selection_context() -> Variant:
	if not _share.button_pressed:
		return null
	var sel: Variant = tools.get_selection()
	return sel if sel is Dictionary and sel["count"] > 0 else null


func _on_delta(text: String) -> void:
	_output += text
	if _conv.is_edit():
		_runtime.set_source(_conv.program_for(_output, false), true)
	else:
		_runtime.push_chunk(text, false)
	_source_dirty = true


func _on_finished(_full: String) -> void:
	var program := _conv.finish(_output)
	if _conv.is_edit():
		_runtime.set_source(program, false)
	else:
		_runtime.push_chunk("", true)
	_end_stream()
	_history.add_item("%d. %s" % [_conv.history.size(), _conv.history.back()["prompt"]])
	_refresh_source(program)
	_show_idle()


func _on_failed(message: String) -> void:
	_end_stream()
	_set_status("error: " + message, ERR_COLOR)


func _on_stop() -> void:
	if _transport == null:
		return
	_transport.cancel()
	var program := _conv.program_for(_output, true)
	_runtime.set_source(program, false)  # show what arrived, finished
	_end_stream()
	_refresh_source(program)
	_set_status("stopped", BUSY_COLOR)


func _end_stream() -> void:
	_transport = null
	_update_buttons()


func _on_send_fixes() -> void:
	var errors: Array = []
	for e in _runtime.get_errors(_reconciler.last_errors):
		if e.get("severity") != "warning":
			errors.append({"code": e.get("code"), "statementId": e.get("statementId"), "message": e.get("message"), "hint": e.get("hint")})
	if errors.is_empty() or not _conv.has_program():
		return
	generate("Fix these errors in the program. Output only the corrected statements.\n" + JSON.stringify(errors))


# ── Runtime wiring ──────────────────────────────────────────────────────────

func _new_runtime() -> void:
	_reconciler.unbind()
	if _runtime != null:
		_runtime.dispose()
	_runtime = OUIRuntime.new(_conv.lib)
	_runtime.tools = tools.tool_map()
	_runtime.host_event.connect(_on_host_event)
	_reconciler.bind(_runtime, _ui_host)


func _on_host_event(event: Dictionary) -> void:
	if event.get("type") == "continue_conversation":  # a ToAssistant button: let the user send it
		_prompt.text = String(event.get("humanFriendlyMessage", ""))
		_prompt.grab_focus()
	_set_status("event: %s" % event.get("type", ""), OK_COLOR)


func _ask_confirm(text: String) -> OUIRuntime.Pending:
	if _confirm_answer == null or _confirm_answer.done:
		_confirm_answer = OUIRuntime.Pending.new()
		_confirm_dialog.dialog_text = text + "\n\nThis is undoable with Ctrl+Z. Later changes in this generation are applied without asking."
		_confirm_dialog.popup_centered()
	return _confirm_answer


func _answer_confirm(yes: bool) -> void:
	if _confirm_answer != null:
		_confirm_answer.resolve(yes)


# ── Views ───────────────────────────────────────────────────────────────────

## Update the context strip; call when the editor selection changes.
func refresh_context() -> void:
	var sel: Variant = tools.get_selection()
	if sel is Dictionary and sel["count"] > 0:
		var n: Dictionary = sel["nodes"][0]
		_context.text = "Context: %s (%s) %s" % [n["name"], n["class"], n["path"]]
	else:
		_context.text = "Context: no node selected"


func _set_status(text: String, color: Color) -> void:
	_status.text = "● " + text
	_status.add_theme_color_override("font_color", color)


func _show_idle() -> void:
	if bool(settings.get_value(OUIEditorSettings.KEY_OFFLINE)):
		_set_status("offline (recorded samples)", OK_COLOR)
	else:
		_set_status("%s @ %s" % [settings.get_value(OUIEditorSettings.KEY_MODEL), settings.get_value(OUIEditorSettings.KEY_ENDPOINT)], OK_COLOR)
	_sample.visible = bool(settings.get_value(OUIEditorSettings.KEY_OFFLINE))


func _update_buttons() -> void:
	_send.disabled = is_busy()
	_stop.disabled = not is_busy()
	_history.mouse_filter = Control.MOUSE_FILTER_IGNORE if is_busy() else Control.MOUSE_FILTER_STOP


func _refresh_source(text: String) -> void:
	_source.text = text
	_source.set_caret_line(maxi(_source.get_line_count() - 1, 0))
	for i in _source.get_line_count():
		var line := _source.get_line(i)
		var bad := false
		for id in _error_ids:
			bad = bad or line.begins_with(id + " =")
		_source.set_line_background_color(i, Color(0.6, 0.15, 0.15, 0.35) if bad else Color(0, 0, 0, 0))


func _on_reconciled(runtime_errors: Array) -> void:
	var all := _runtime.get_errors(runtime_errors)
	var signature := JSON.stringify(all)
	if signature == _last_diag:
		return
	_last_diag = signature
	_diag.clear()
	var root := _diag.create_item()
	var count := 0
	_error_ids = []
	for e in all:
		var warning: bool = e.get("severity") == "warning"
		if not warning:
			count += 1
			_error_ids.append(_sid(e))
		var item := _diag.create_item(root)
		item.set_text(0, ("warn " if warning else "") + String(e.get("code", "")))
		item.set_text(1, _sid(e))
		var msg := String(e.get("message", ""))
		item.set_text(2, msg + ("  [" + String(e["hint"]) + "]" if e.get("hint") else ""))
	_tabs.set_tab_title(2, "Diagnostics (%d)" % count if count > 0 else "Diagnostics")
	_fix.disabled = count == 0 or is_busy()


func _on_history_selected(index: int) -> void:
	var entry: Dictionary = _conv.history[index]
	_new_runtime()
	_runtime.set_source(entry["source"], false)
	_refresh_source(entry["source"])
	_set_status("showing generation %d (follow-ups edit the latest one)" % (index + 1), BUSY_COLOR)


static func _sid(error: Dictionary) -> String:
	var id: Variant = error.get("statementId")
	return "" if id == null else str(id)
