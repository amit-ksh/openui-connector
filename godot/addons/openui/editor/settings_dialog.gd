@tool
## Modal form for the dock settings (provider preset, endpoint, model, API key, offline mode).
## Endpoint and model are only editable for the Custom provider.
class_name OUISettingsDialog
extends ConfirmationDialog

var _settings: OUIEditorSettings
var _provider := OptionButton.new()
var _endpoint := LineEdit.new()
var _model := LineEdit.new()
var _key := LineEdit.new()
var _offline := CheckBox.new()


func _init(settings: OUIEditorSettings) -> void:
	_settings = settings
	title = "OpenUI settings"
	var grid := GridContainer.new()
	grid.columns = 2
	add_child(grid)
	_key.secret = true
	_key.placeholder_text = "empty = OPENUI_API_KEY or the provider's variable"
	for p in OUIProviders.PRESETS:
		_provider.add_item(p["label"])
	_provider.item_selected.connect(func(_i: int) -> void: _sync_fields())
	_offline.text = "Offline mode (replay recorded samples, no key needed)"
	for row in [["Provider", _provider], ["Endpoint", _endpoint], ["Model", _model], ["API key", _key]]:
		var label := Label.new()
		label.text = row[0]
		grid.add_child(label)
		row[1].custom_minimum_size.x = 280
		grid.add_child(row[1])
	grid.add_child(Control.new())
	grid.add_child(_offline)
	confirmed.connect(_save)


## Show the dialog with the stored values.
func open() -> void:
	_provider.select(maxi(0, OUIProviders.ids().find(String(_settings.get_value(OUIEditorSettings.KEY_PROVIDER)))))
	_key.text = String(_settings.get_value(OUIEditorSettings.KEY_API_KEY))
	_offline.button_pressed = bool(_settings.get_value(OUIEditorSettings.KEY_OFFLINE))
	_sync_fields()
	popup_centered()


## Presets fix endpoint and model; show them read-only, Custom edits them.
func _sync_fields() -> void:
	var p: Dictionary = OUIProviders.PRESETS[_provider.selected]
	var custom: bool = p["id"] == OUIProviders.CUSTOM_ID
	_endpoint.editable = custom
	_model.editable = custom
	if not custom:
		_endpoint.text = p["base_url"]
		_model.text = p["model"]
	else:
		_endpoint.text = String(_settings.get_value(OUIEditorSettings.KEY_ENDPOINT))
		_model.text = String(_settings.get_value(OUIEditorSettings.KEY_MODEL))


func _save() -> void:
	var p: Dictionary = OUIProviders.PRESETS[_provider.selected]
	_settings.set_value(OUIEditorSettings.KEY_PROVIDER, p["id"])
	if p["id"] == OUIProviders.CUSTOM_ID:  # presets never overwrite the custom endpoint
		_settings.set_value(OUIEditorSettings.KEY_ENDPOINT, _endpoint.text.strip_edges())
		_settings.set_value(OUIEditorSettings.KEY_MODEL, _model.text.strip_edges())
	_settings.set_value(OUIEditorSettings.KEY_API_KEY, _key.text.strip_edges())
	_settings.set_value(OUIEditorSettings.KEY_OFFLINE, _offline.button_pressed)
