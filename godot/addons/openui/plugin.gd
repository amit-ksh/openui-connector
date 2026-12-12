@tool
extends EditorPlugin
## Adds the OpenUI dock to the editor and removes it again when the plugin is disabled.

var _dock: OUIDock


func _enter_tree() -> void:
	var editor := EditorInterface
	var tools := OUIEditorTools.new()
	tools.root_provider = func() -> Node: return editor.get_edited_scene_root()
	tools.selection_provider = func() -> Array: return editor.get_selection().get_selected_nodes()
	tools.undo_redo = get_undo_redo()
	_dock = OUIDock.new(OUIEditorSettings.new(editor.get_editor_settings()), tools)
	editor.get_selection().selection_changed.connect(_dock.refresh_context)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock == null:
		return
	var selection := EditorInterface.get_selection()
	if selection.selection_changed.is_connected(_dock.refresh_context):
		selection.selection_changed.disconnect(_dock.refresh_context)
	remove_control_from_docks(_dock)
	_dock.queue_free()
	_dock = null
