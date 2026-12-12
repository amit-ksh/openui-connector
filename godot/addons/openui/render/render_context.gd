## Services shared by the component renderers: keyed child reconciliation, field
## access through the runtime, and prop helpers that tolerate streaming gaps.
##
## Every managed Control carries meta: oui_key (stable identity inside its parent),
## oui_type, oui_shape, oui_node (the latest evaluated element) and oui_form (the
## enclosing Form name, "" at page level).
class_name OUIRenderCtx
extends RefCounted

const KEY := &"oui_key"
const TYPE := &"oui_type"
const SHAPE := &"oui_shape"
const NODE := &"oui_node"
const FORM := &"oui_form"

var runtime: OUIRuntime
## OpenUI component name -> OUIComponent
var components: Dictionary = {}
## Optional Callable(src: String) -> Texture2D (or null). Default: `res://` paths only.
var image_resolver: Callable = Callable()

var _text_leaf := OUILeafComponents.TextLeaf.new()
var _unknown := OUILeafComponents.Unknown.new()


func register(component_name: String, component: OUIComponent) -> void:
	components[component_name] = component


# ── Keyed reconciliation ────────────────────────────────────────────────────

## Reconcile `items` (elements, strings, numbers or nested arrays) as the managed
## children of `parent`: reuse Controls by key, create new ones, free the rest and
## order them with move_child. `slot` names a group inside the parent; `form` is the
## Form scope handed down. Children without a key meta (static decoration such as a
## title Label) stay in front.
func sync_children(parent: Node, items: Variant, slot: String, form: String = "") -> void:
	var specs: Array = []
	_collect_specs(items, specs)
	sync_specs(parent, specs, slot, form)


## Lower level: specs are `{key, comp: OUIComponent, node: Dictionary}`.
func sync_specs(parent: Node, specs: Array, slot: String, form: String = "") -> void:
	var existing := {}
	var pos := 0
	for c in parent.get_children():
		if c.has_meta(KEY) and String(c.get_meta(KEY)).begins_with(slot + "|"):
			existing[c.get_meta(KEY)] = c
		else:
			pos += 1
	var used := {}
	for spec in specs:
		var key: String = slot + "|" + String(spec["key"])
		while used.has(key):
			key += "'"
		used[key] = true
		var comp: OUIComponent = spec["comp"]
		var node: Dictionary = spec["node"]
		var type_name := String(node.get("typeName", "_text"))
		var shape := comp.shape(node)
		var c: Control = existing.get(key)
		if c != null and (c.get_meta(TYPE) != type_name or c.get_meta(SHAPE) != shape or c.get_meta("oui_comp") != comp):
			_drop(parent, c)
			c = null
		if c == null:
			c = comp.create(self, node)
			c.set_meta(KEY, key)
			c.set_meta(TYPE, type_name)
			c.set_meta(SHAPE, shape)
			c.set_meta("oui_comp", comp)
			parent.add_child(c)
		if c.get_index() != pos:
			parent.move_child(c, pos)
		pos += 1
		c.set_meta(NODE, node)
		c.set_meta(FORM, form)
		comp.update(c, node, self)
	for key in existing:
		if not used.has(key):
			_drop(parent, existing[key])


func _drop(parent: Node, c: Node) -> void:
	parent.remove_child(c)
	c.queue_free()


func _collect_specs(items: Variant, out: Array) -> void:
	if typeof(items) == TYPE_ARRAY:
		for item in items:
			_collect_specs(item, out)
		return
	var i := out.size()
	if OUIAst.is_element(items):
		var comp: OUIComponent = components.get(items["typeName"], _unknown)
		var id: String = String(items.get("componentId", items.get("statementId", "#%d" % i)))
		out.append({"key": "%s:%s" % [items["typeName"], id], "comp": comp, "node": items})
	elif typeof(items) in [TYPE_STRING, TYPE_FLOAT, TYPE_INT, TYPE_BOOL]:
		out.append(text_spec("#%d" % i, text(items)))


## A spec for a plain text Label (used for strings in child lists and table cells).
func text_spec(key: String, s: String, variation: String = "", align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Dictionary:
	return {"key": "t:" + key, "comp": _text_leaf, "node": {"text": s, "variation": variation, "align": align}}


# ── Node and form access ────────────────────────────────────────────────────

func node_of(control: Control) -> Dictionary:
	return control.get_meta(NODE, {"props": {}})


func props_of(control: Control) -> Dictionary:
	return node_of(control).get("props", {})


func form_of(control: Control) -> String:
	return String(control.get_meta(FORM, ""))


## True while the source is still streaming: fields and buttons stay disabled.
func streaming() -> bool:
	return runtime != null and runtime.streaming


## Current value of a field, from its `$binding` when it has one, else the form state.
func read_field(control: Control) -> Variant:
	var props := props_of(control)
	var bound: Variant = props.get("value")
	if OUIAst.is_reactive_assign(bound):
		return runtime.get_binding_value(bound)
	return runtime.get_field_value(form_of(control), text(props.get("name")))


## Store a user edit: through the `$binding` when present, else as a form field
## `{value, componentType}`.
func write_field(control: Control, component_type: String, value: Variant) -> void:
	var props := props_of(control)
	var bound: Variant = props.get("value")
	if OUIAst.is_reactive_assign(bound):
		runtime.set_binding(bound, value)
	else:
		runtime.set_field_value(form_of(control), component_type, text(props.get("name")), value)


## Store a declared default once streaming ends, unless the user already set a value.
func apply_default(control: Control, component_type: String, default_value: Variant) -> void:
	var props := props_of(control)
	if OUIAst.is_reactive_assign(props.get("value")):
		return
	var name := text(props.get("name"))
	var form := form_of(control)
	runtime.apply_default(form, component_type, name, runtime.get_field_value(form, name), default_value)


## Run a Button's action plan (or send its label as a conversation turn).
func press(label: String, control: Control, action: Variant) -> void:
	await runtime.trigger_action(label, form_of(control), action)


# ── Prop helpers ────────────────────────────────────────────────────────────

## Display text of any prop value; null (not streamed yet) is "". Never uses str() on numbers.
static func text(v: Variant) -> String:
	if v == null or OUIAst.is_invalid(v) or OUIAst.is_undefined(v):
		return ""
	if typeof(v) == TYPE_DICTIONARY or typeof(v) == TYPE_ARRAY:
		return ""
	return OUIEcma.to_js_string(v)


static func num(v: Variant, fallback: float = 0.0) -> float:
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return float(v)
	return fallback


static func list(v: Variant) -> Array:
	return v if typeof(v) == TYPE_ARRAY else []


## Set `control.theme_type_variation` (the theme decides how it looks).
static func vary(control: Control, variation: String) -> void:
	if control.theme_type_variation != variation:
		control.theme_type_variation = variation


static func set_text(label: Control, s: String) -> void:
	if label.text != s:
		label.text = s


## Grow or shrink `parent`'s children to `n` (index-keyed pools: radio rows, tags...).
## `make` is a Callable() -> Control. Returns the children in order.
static func ensure_count(parent: Node, n: int, make: Callable) -> Array:
	while parent.get_child_count() > n:
		var last := parent.get_child(parent.get_child_count() - 1)
		parent.remove_child(last)
		last.queue_free()
	while parent.get_child_count() < n:
		parent.add_child(make.call())
	return parent.get_children()
