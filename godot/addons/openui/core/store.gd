## Reactive state store (language.md §5.1). Defaults never overwrite values
## the user produced; keys are never deleted by a re-parse.
class_name OUIStore
extends RefCounted

signal changed

var _state := {}
var _pristine := {}


func get_value(name: String) -> Variant:
	return _state.get(name)


func has(name: String) -> bool:
	return _state.has(name)


func set_value(name: String, value: Variant, pristine := false) -> void:
	if pristine:
		_pristine[name] = true
	else:
		_pristine.erase(name)
	if _state.has(name) and _shallow_same(_state[name], value):
		return
	_state[name] = value
	changed.emit()


func snapshot() -> Dictionary:
	return _state.duplicate()


func initialize(defaults: Dictionary, persisted: Dictionary = {}) -> void:
	var did := false
	for key in persisted:
		_pristine.erase(key)
		if not _state.has(key) or not OUIAst.same(_state[key], persisted[key]):
			_state[key] = persisted[key]
			did = true
	for key in defaults:
		if not _state.has(key):
			_state[key] = defaults[key]
			_pristine[key] = true
			did = true
		elif _pristine.has(key) and not OUIAst.same(_state[key], defaults[key]):
			_state[key] = defaults[key]
			did = true
	if did:
		changed.emit()


func clear() -> void:
	_state.clear()
	_pristine.clear()


static func _shallow_same(a: Variant, b: Variant) -> bool:
	if OUIAst.same(a, b):
		return true
	if typeof(a) == TYPE_DICTIONARY and typeof(b) == TYPE_DICTIONARY:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not OUIAst.same(a[k], b[k]):
				return false
		return true
	return false
