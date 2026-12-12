@tool
## Modal form for the dock settings (endpoint, model, API key, offline mode).
class_name OUISettingsDialog
extends ConfirmationDialog

var _settings: OUIEditorSettings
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
	_key.placeholder_text = "empty = use OPENUI_API_KEY"
	_offline.text = "Offline mode (replay recorded samples, no key needed)"
	for row in [["Endpoint", _endpoint], ["Model", _model], ["API key", _key]]:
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
	_endpoint.text = String(_settings.get_value(OUIEditorSettings.KEY_ENDPOINT))
	_model.text = String(_settings.get_value(OUIEditorSettings.KEY_MODEL))
	_key.text = String(_settings.get_value(OUIEditorSettings.KEY_API_KEY))
	_offline.button_pressed = bool(_settings.get_value(OUIEditorSettings.KEY_OFFLINE))
	popup_centered()


func _save() -> void:
	_settings.set_value(OUIEditorSettings.KEY_ENDPOINT, _endpoint.text.strip_edges())
	_settings.set_value(OUIEditorSettings.KEY_MODEL, _model.text.strip_edges())
	_settings.set_value(OUIEditorSettings.KEY_API_KEY, _key.text.strip_edges())
	_settings.set_value(OUIEditorSettings.KEY_OFFLINE, _offline.button_pressed)
