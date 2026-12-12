## Streams a sample .oui program into the reconciler a few characters at a time, so
## you can watch native Controls appear. Press F5, pick a sample, press Replay.
extends Control

const LIBRARY := "res://addons/openui/libraries/openui-godot.library.json"
const SAMPLES := ["tuning_panel", "shop", "dashboard", "showcase"]
const CHUNK_CHARS := 12
const CHUNK_INTERVAL := 0.04

var _runtime: OUIRuntime
var _reconciler: OUIReconciler
var _lib: OUILibrary
var _source := ""
var _pos := 0
var _timer: Timer
var _status: Label
var _picker: OptionButton
var _host: VBoxContainer


func _ready() -> void:
	theme = OUITheme.make()
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)
	add_child(root)
	var bar := HBoxContainer.new()
	root.add_child(bar)
	_picker = OptionButton.new()
	for s in SAMPLES:
		_picker.add_item(s)
	bar.add_child(_picker)
	var replay := Button.new()
	replay.text = "Replay stream"
	replay.pressed.connect(_replay)
	bar.add_child(replay)
	var shop := Button.new()
	shop.text = "Open shop game demo"
	shop.pressed.connect(func() -> void: get_tree().change_scene_to_file("res://demo/shop/shop.tscn"))
	bar.add_child(shop)
	_status = Label.new()
	bar.add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_host = VBoxContainer.new()
	_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_host)
	_lib = OUILibrary.load_file(LIBRARY)
	_reconciler = OUIReconciler.new()
	add_child(_reconciler)
	_timer = Timer.new()
	_timer.wait_time = CHUNK_INTERVAL
	_timer.timeout.connect(_push_next)
	add_child(_timer)
	_replay()


func _replay() -> void:
	if _runtime != null:
		_reconciler.unbind()
		_runtime.dispose()
	_runtime = OUIRuntime.new(_lib)
	_runtime.host_event.connect(func(e: Dictionary) -> void: _status.text = "  event: %s %s" % [e["type"], e["humanFriendlyMessage"]])
	_reconciler.bind(_runtime, _host)
	_source = FileAccess.get_file_as_string("res://addons/openui/samples/%s.oui" % SAMPLES[_picker.selected])
	_pos = 0
	_status.text = "  streaming..."
	_timer.start()


func _push_next() -> void:
	var done := _pos + CHUNK_CHARS >= _source.length()
	_runtime.push_chunk(_source.substr(_pos, CHUNK_CHARS), done)
	_pos += CHUNK_CHARS
	if done:
		_timer.stop()
		_status.text = "  done (%d reconciles)" % _reconciler.reconcile_count
