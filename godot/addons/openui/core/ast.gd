## AST and element-node helpers shared by the parser, evaluator and runtime.
class_name OUIAst
extends RefCounted

class Sentinel:
	extends RefCounted
	var label: String
	func _init(l: String) -> void:
		label = l

## Returned by validators for a value that cannot be used.
static var INVALID := Sentinel.new("invalid")
## Stands for JavaScript `undefined` (an absent value) where null is not the same.
static var UNDEFINED := Sentinel.new("undefined")
## Marks action steps created by real custom-action calls (data cannot pose as one).
static var OWN_STEP := Sentinel.new("own-step")

const KINDS := {
	"Comp": true, "Ref": true, "StateRef": true, "RuntimeRef": true, "BinOp": true,
	"UnaryOp": true, "Ternary": true, "Member": true, "Index": true, "Assign": true,
	"Str": true, "Num": true, "Bool": true, "Null": true, "Arr": true, "Obj": true, "Ph": true,
}
const RUNTIME_KINDS := {
	"StateRef": true, "RuntimeRef": true, "BinOp": true, "UnaryOp": true,
	"Ternary": true, "Member": true, "Index": true, "Assign": true,
}


static func is_invalid(v: Variant) -> bool:
	return typeof(v) == TYPE_OBJECT and is_same(v, INVALID)


static func is_undefined(v: Variant) -> bool:
	return typeof(v) == TYPE_OBJECT and is_same(v, UNDEFINED)


static func is_ast(v: Variant) -> bool:
	return typeof(v) == TYPE_DICTIONARY and KINDS.has(v.get("k"))


static func is_runtime_expr(n: Dictionary) -> bool:
	return RUNTIME_KINDS.has(n.get("k"))


static func is_element(v: Variant) -> bool:
	if typeof(v) != TYPE_DICTIONARY:
		return false
	return v.get("type") == "element" and typeof(v.get("typeName")) == TYPE_STRING \
		and typeof(v.get("props")) == TYPE_DICTIONARY and typeof(v.get("partial")) == TYPE_BOOL


static func is_action_plan(v: Variant) -> bool:
	return typeof(v) == TYPE_DICTIONARY and typeof(v.get("steps")) == TYPE_ARRAY


static func is_reactive_assign(v: Variant) -> bool:
	return typeof(v) == TYPE_DICTIONARY and v.get("__reactive") == "assign"


static func make_element(type_name: String, props: Dictionary, partial: bool, dynamic: bool) -> Dictionary:
	return {"type": "element", "typeName": type_name, "props": props, "partial": partial, "hasDynamicProps": dynamic}


## Visit every node (pre-order).
static func walk(node: Dictionary, visit: Callable) -> void:
	visit.call(node)
	match node.get("k"):
		"Comp":
			for a in node["args"]:
				walk(a, visit)
			if node.has("mappedProps"):
				for v in node["mappedProps"].values():
					walk(v, visit)
		"Arr":
			for e in node["els"]:
				walk(e, visit)
		"Obj":
			for e in node["entries"]:
				walk(e[1], visit)
		"BinOp":
			walk(node["left"], visit)
			walk(node["right"], visit)
		"UnaryOp":
			walk(node["operand"], visit)
		"Ternary":
			walk(node["cond"], visit)
			walk(node["then"], visit)
			walk(node["else"], visit)
		"Member":
			walk(node["obj"], visit)
		"Index":
			walk(node["obj"], visit)
			walk(node["index"], visit)
		"Assign":
			walk(node["value"], visit)


static func to_literal_ast(value: Variant) -> Dictionary:
	match typeof(value):
		TYPE_NIL:
			return {"k": "Null"}
		TYPE_STRING, TYPE_STRING_NAME:
			return {"k": "Str", "v": String(value)}
		TYPE_FLOAT, TYPE_INT:
			return {"k": "Num", "v": float(value)}
		TYPE_BOOL:
			return {"k": "Bool", "v": value}
		TYPE_ARRAY:
			var els: Array = []
			for v in value:
				els.append(to_literal_ast(v))
			return {"k": "Arr", "els": els}
		TYPE_DICTIONARY:
			var entries: Array = []
			for k in value:
				entries.append([String(k), to_literal_ast(value[k])])
			return {"k": "Obj", "entries": entries}
	return {"k": "Null"}


## Literal value of a literal-only AST, wrapped as [value]; null when not literal.
static func literal_value(node: Dictionary) -> Variant:
	match node.get("k"):
		"Str", "Num", "Bool":
			return [node["v"]]
		"Null":
			return [null]
		"Arr":
			var out: Array = []
			for e in node["els"]:
				var lit: Variant = literal_value(e)
				if typeof(lit) == TYPE_NIL:
					return null
				out.append(lit[0])
			return [out]
		"Obj":
			var o := {}
			for e in node["entries"]:
				var lit: Variant = literal_value(e[1])
				if typeof(lit) == TYPE_NIL:
					return null
				o[e[0]] = lit[0]
			return [o]
	return null


## JavaScript `===` with identity for containers and sentinels.
static func same(a: Variant, b: Variant) -> bool:
	if typeof(a) == TYPE_OBJECT or typeof(b) == TYPE_OBJECT:
		return typeof(a) == typeof(b) and is_same(a, b)
	return OUIEcma.strict_equals(a, b)
