@tool
## Host tools the model can call from generated OpenUI programs (Query / Mutation).
##
## Safety rules (docs/09-security.md): paths resolve relative to the edited scene root
## only, properties are limited to plain value types, new nodes come from a class
## whitelist, writes go through the editor's undo stack, and the first write of every
## generation needs the user's confirmation. There is no eval, no file access and no
## project-setting access here.
##
## The editor is reached through three injected Callables, so the logic runs headless:
##   root_provider      () -> Node         edited scene root (or null)
##   selection_provider () -> Array        selected nodes
##   confirm            (text: String) -> OUIRuntime.Pending resolving true/false
class_name OUIEditorTools
extends RefCounted

const ToolError := OUIRuntime.ToolError
const Pending := OUIRuntime.Pending

const ALLOWED_TYPES := [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_COLOR]
const BLOCKED_PROPERTIES := ["script", "owner", "name", "scene_file_path", "unique_name_in_owner", "process_mode"]
const ALLOWED_CLASSES := [
	"Node", "Node2D", "Node3D", "Control", "Label", "Button", "Panel", "ColorRect", "TextureRect",
	"Sprite2D", "Sprite3D", "Marker2D", "Marker3D", "Camera2D", "Camera3D", "Timer", "Area2D", "Area3D",
	"CollisionShape2D", "CollisionShape3D", "OmniLight3D", "SpotLight3D", "DirectionalLight3D",
	"MeshInstance3D", "VBoxContainer", "HBoxContainer", "MarginContainer", "CanvasLayer",
]
## Editable in the inspector, plus Godot's degrees helpers (listed without the editor usage flag).
const EXTRA_PROPERTIES := ["rotation_degrees"]
const MAX_PROPS := 40
const MAX_NODES := 100
const MAX_DEPTH := 4
const MAX_STRING := 1000

var root_provider := Callable()
var selection_provider := Callable()
var confirm := Callable()
## EditorUndoRedoManager (null in tests: changes are then applied directly).
var undo_redo: Object = null

var _approved := false


## Call when a new generation starts: the next write asks for confirmation again.
func begin_generation() -> void:
	_approved = false


## name -> Callable, ready to assign to OUIRuntime.tools.
func tool_map() -> Dictionary:
	return {
		"get_selection": get_selection,
		"get_node_props": get_node_props,
		"list_scene_nodes": list_scene_nodes,
		"set_node_property": set_node_property,
		"create_node": create_node,
	}


## Tool descriptions for OUIPromptBuilder (the `tools` option).
static func specs() -> Array:
	var path := {"type": "string", "description": "Node path relative to the edited scene root, e.g. \".\" or \"Player/Sprite2D\"."}
	var node_out := {"type": "object", "properties": {
		"name": {"type": "string"}, "class": {"type": "string"}, "path": {"type": "string"}, "props": {"type": "object"}}}
	return [
		{"name": "get_selection", "description": "Currently selected scene nodes with name, class, path and editable properties (numbers, bools, strings, Vector2/3 as arrays, Color as hex).",
			"inputSchema": {"type": "object", "properties": {}},
			"outputSchema": {"type": "object", "properties": {"count": {"type": "number"}, "nodes": {"type": "array", "items": node_out}}}},
		{"name": "get_node_props", "description": "Editable properties of one node.",
			"inputSchema": {"type": "object", "properties": {"path": path}, "required": ["path"]},
			"outputSchema": {"type": "object", "properties": {"path": {"type": "string"}, "class": {"type": "string"}, "props": {"type": "object"}}}},
		{"name": "list_scene_nodes", "description": "Tree of the edited scene (depth and size capped).",
			"inputSchema": {"type": "object", "properties": {"max_depth": {"type": "number"}}},
			"outputSchema": {"type": "object", "properties": {"truncated": {"type": "boolean"}, "nodes": {"type": "array", "items": {"type": "object", "properties": {"path": {"type": "string"}, "class": {"type": "string"}, "depth": {"type": "number"}}}}}}},
		{"name": "set_node_property", "description": "Set one property on a node (undoable with Ctrl+Z; the user confirms the first write). Value types: number, boolean, string, [x, y] / [x, y, z] arrays or a single number for vectors, \"#rrggbb\" for colors.",
			"inputSchema": {"type": "object", "properties": {"path": path, "property": {"type": "string"}, "value": {"type": "any"}}, "required": ["path", "property", "value"]}},
		{"name": "create_node", "description": "Add a new node of a safe class (%s) under a parent. Undoable; the user confirms." % ", ".join(ALLOWED_CLASSES.slice(0, 8)) + ", and similar.",
			"inputSchema": {"type": "object", "properties": {"parent": path, "class": {"type": "string"}, "name": {"type": "string"}}, "required": ["parent", "class", "name"]}},
	]


# ── Pure helpers (unit tested) ──────────────────────────────────────────────

static func is_allowed_type(type: int) -> bool:
	return ALLOWED_TYPES.has(type)


static func is_blocked_property(prop: String) -> bool:
	return BLOCKED_PROPERTIES.has(prop) or prop.contains("/") or prop.contains(":")


static func is_allowed_class(cls: String) -> bool:
	return ALLOWED_CLASSES.has(cls)


## Node under `root` for a scene-relative path; null for absolute paths, "..", or sub-properties.
static func resolve_node(root: Node, path: String) -> Node:
	if root == null:
		return null
	if path == "" or path == ".":
		return root
	if path.begins_with("/") or path.contains(":") or ".." in path.split("/"):
		return null
	return root.get_node_or_null(NodePath(path))


static func _number(v: Variant) -> Variant:
	if (v is float or v is int) and is_finite(float(v)):
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return null


static func _numbers(v: Variant, n: int) -> Variant:
	var src: Array = []
	if v is Array:
		src = v
	elif v is Dictionary:
		for k in ["x", "y", "z"].slice(0, n):
			src.append(v.get(k))
	else:
		var one: Variant = _number(v)
		if one == null:
			return null
		src = [one, one, one].slice(0, n)  # a single number means uniform
	if src.size() != n:
		return null
	var out: Array = []
	for item in src:
		var f: Variant = _number(item)
		if f == null:
			return null
		out.append(f)
	return out


## Convert a model-supplied value to a property of Variant `type`.
## Returns {"ok": true, "value": v} or {"ok": false, "error": "..."}.
static func coerce_value(value: Variant, type: int) -> Dictionary:
	var v: Variant = null
	match type:
		TYPE_BOOL:
			if value is bool:
				v = value
			elif value is String and value in ["true", "false"]:
				v = value == "true"
			elif _number(value) != null and not value is String:
				v = _number(value) != 0.0
		TYPE_INT:
			var n: Variant = _number(value)
			if n != null and not value is bool:
				v = int(round(n))
		TYPE_FLOAT:
			if not value is bool:
				v = _number(value)
		TYPE_STRING:
			if value is String:
				v = (value as String).left(MAX_STRING)
			elif value is float or value is int or value is bool:
				v = str(value)
		TYPE_VECTOR2, TYPE_VECTOR3:
			var n := 2 if type == TYPE_VECTOR2 else 3
			var a: Variant = _numbers(value, n)
			if a != null:
				v = Vector2(a[0], a[1]) if n == 2 else Vector3(a[0], a[1], a[2])
		TYPE_COLOR:
			if value is String:
				var s: String = value
				if s.is_valid_html_color():
					v = Color.html(s)
				else:
					var c := Color.from_string(s, Color(-1, -1, -1, -1))
					if c.r >= 0.0:
						v = c
			elif value is Array and value.size() in [3, 4]:
				var a: Variant = _numbers(value, value.size())
				if a != null:
					v = Color(a[0], a[1], a[2], a[3] if a.size() == 4 else 1.0)
		_:
			return {"ok": false, "error": "Property type is not allowed"}
	if v == null:
		return {"ok": false, "error": "Value does not fit the property type"}
	return {"ok": true, "value": v}


## JSON-friendly form of an allowed property value.
static func to_json_value(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR2: return [v.x, v.y]
		TYPE_VECTOR3: return [v.x, v.y, v.z]
		TYPE_COLOR: return "#" + (v as Color).to_html(v.a < 1.0)
		_: return v


## Editable, whitelisted properties of a node as {name: json value}.
static func readable_props(node: Node) -> Dictionary:
	var out := {}
	for p in node.get_property_list():
		if out.size() >= MAX_PROPS:
			break
		var pname: String = p["name"]
		if _exposed(p) and is_allowed_type(p["type"]) and not is_blocked_property(pname):
			out[pname] = to_json_value(node.get(pname))
	return out


static func summarize(root: Node, node: Node) -> Dictionary:
	return {"name": String(node.name), "class": node.get_class(), "path": str(root.get_path_to(node)), "props": readable_props(node)}


## Property type of a writable property, or -1 when it does not exist or is not allowed.
static func writable_type(node: Node, prop: String) -> int:
	if is_blocked_property(prop):
		return -1
	for p in node.get_property_list():
		if p["name"] == prop and _exposed(p) and is_allowed_type(p["type"]):
			return p["type"]
	return -1


# ── Queries ─────────────────────────────────────────────────────────────────

func _root() -> Node:
	return root_provider.call() if root_provider.is_valid() else null


func get_selection(_args: Dictionary = {}) -> Variant:
	var root := _root()
	if root == null:
		return ToolError.new("No scene is open")
	var nodes: Array = []
	for n in (selection_provider.call() if selection_provider.is_valid() else []):
		if nodes.size() < 5 and (n == root or root.is_ancestor_of(n)):
			nodes.append(summarize(root, n))
	return {"count": nodes.size(), "nodes": nodes}


func get_node_props(args: Dictionary) -> Variant:
	var root := _root()
	var node := resolve_node(root, str(args.get("path", "")))
	if node == null:
		return ToolError.new("Node not found: %s" % args.get("path", ""))
	var s := summarize(root, node)
	s.erase("name")
	return s


func list_scene_nodes(args: Dictionary = {}) -> Variant:
	var root := _root()
	if root == null:
		return ToolError.new("No scene is open")
	var depth := clampi(int(args.get("max_depth", MAX_DEPTH)), 0, MAX_DEPTH)
	var out: Array = []
	_collect(root, root, 0, depth, out)
	return {"truncated": out.size() >= MAX_NODES, "nodes": out}


func _collect(root: Node, node: Node, level: int, max_depth: int, out: Array) -> void:
	if out.size() >= MAX_NODES:
		return
	out.append({"path": str(root.get_path_to(node)), "class": node.get_class(), "depth": level})
	if level < max_depth:
		for c in node.get_children():
			_collect(root, c, level + 1, max_depth, out)


# ── Mutations ───────────────────────────────────────────────────────────────

func set_node_property(args: Dictionary) -> Variant:
	var root := _root()
	var node := resolve_node(root, str(args.get("path", "")))
	if node == null:
		return ToolError.new("Node not found: %s" % args.get("path", ""))
	var prop := str(args.get("property", ""))
	var type := writable_type(node, prop)
	if type < 0:
		return ToolError.new("Property not writable: %s" % prop)
	var c := coerce_value(args.get("value"), type)
	if not c["ok"]:
		return ToolError.new("%s: %s" % [prop, c["error"]])
	var value: Variant = c["value"]
	var text := "Set %s.%s = %s" % [node.name, prop, str(value)]
	return _after_confirm(text, func() -> Variant:
		var old: Variant = node.get(prop)
		if undo_redo != null:
			undo_redo.create_action("OpenUI: " + text, UndoRedo.MERGE_DISABLE, node)
			undo_redo.add_do_property(node, prop, value)
			undo_redo.add_undo_property(node, prop, old)
			undo_redo.commit_action()
		else:
			node.set(prop, value)
		return {"ok": true, "path": str(root.get_path_to(node)), "property": prop, "value": to_json_value(value)})


func create_node(args: Dictionary) -> Variant:
	var root := _root()
	var parent := resolve_node(root, str(args.get("parent", "")))
	if parent == null:
		return ToolError.new("Parent not found: %s" % args.get("parent", ""))
	var cls := str(args.get("class", ""))
	if not is_allowed_class(cls) or not ClassDB.can_instantiate(cls):
		return ToolError.new("Class not allowed: %s" % cls)
	var node_name := str(args.get("name", ""))
	if node_name == "" or node_name.length() > 64 or node_name.validate_node_name() != node_name:
		return ToolError.new("Invalid node name")
	if parent.has_node(NodePath(node_name)):
		return ToolError.new("A node named %s already exists" % node_name)
	var text := "Create %s \"%s\" under %s" % [cls, node_name, parent.name]
	return _after_confirm(text, func() -> Variant:
		var node: Node = ClassDB.instantiate(cls)
		node.name = node_name
		if undo_redo != null:
			undo_redo.create_action("OpenUI: " + text, UndoRedo.MERGE_DISABLE, root)
			undo_redo.add_do_method(parent, "add_child", node, true)
			undo_redo.add_do_method(node, "set_owner", root)
			undo_redo.add_do_reference(node)
			undo_redo.add_undo_method(parent, "remove_child", node)
			undo_redo.commit_action()
		else:
			parent.add_child(node, true)
			node.owner = root
		return {"ok": true, "path": str(root.get_path_to(node)), "class": cls})


## Run `action` now if this generation was already approved, else after the user says yes.
## Returns the action's result, or a Pending that resolves with it (ToolError when declined).
func _after_confirm(text: String, action: Callable) -> Variant:
	if _approved:
		return action.call()
	if not confirm.is_valid():
		return ToolError.new("No confirmation available, write refused")
	var answer: Pending = confirm.call(text)
	var out := Pending.new()
	answer.settled.connect(func() -> void:
		if answer.value == true:
			_approved = true
			out.resolve(action.call())
		else:
			out.reject("The user declined this change"))
	if answer.done:
		answer.settled.emit()
	return out


static func _exposed(p: Dictionary) -> bool:
	return (p["usage"] & PROPERTY_USAGE_EDITOR) != 0 or EXTRA_PROPERTIES.has(p["name"])
