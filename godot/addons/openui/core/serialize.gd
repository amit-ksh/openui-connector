## Element tree -> OpenUI Lang source (language.md §9.2).
class_name OUISerialize
extends RefCounted

const PRECEDENCE := {
	"||": 2, "&&": 3, "==": 4, "!=": 4, ">": 5, "<": 5, ">=": 5, "<=": 5,
	"+": 6, "-": 6, "*": 7, "/": 7, "%": 7,
}

static var _key_re: RegEx


static func ast_to_source(node: Dictionary, calls: Dictionary) -> String:
	if _key_re == null:
		_key_re = RegEx.create_from_string("^[A-Za-z_$][\\w$]*$")
	match node.get("k"):
		"Str":
			return JSON.stringify(node["v"])
		"Num":
			return OUIEcma.number_to_string(node["v"])
		"Bool":
			return "true" if node["v"] else "false"
		"Null":
			return "null"
		"Ph", "StateRef", "RuntimeRef", "Ref":
			return node["n"]
		"Arr":
			var parts := PackedStringArray()
			for e in node["els"]:
				parts.append(ast_to_source(e, calls))
			return "[" + ", ".join(parts) + "]"
		"Obj":
			var parts := PackedStringArray()
			for e in node["entries"]:
				var k: String = e[0]
				parts.append("%s: %s" % [k if _key_re.search(k) != null else JSON.stringify(k), ast_to_source(e[1], calls)])
			return "{" + ", ".join(parts) + "}"
		"BinOp":
			var prec: int = PRECEDENCE.get(node["op"], 0)
			return "%s %s %s" % [_operand(node["left"], prec, calls), node["op"], _operand(node["right"], prec + 1, calls)]
		"UnaryOp":
			return node["op"] + _operand(node["operand"], 8, calls)
		"Ternary":
			return "%s ? %s : %s" % [_operand(node["cond"], 2, calls), _operand(node["then"], 2, calls), _operand(node["else"], 2, calls)]
		"Member":
			return "%s.%s" % [_operand(node["obj"], 9, calls), node["field"]]
		"Index":
			return "%s[%s]" % [_operand(node["obj"], 9, calls), ast_to_source(node["index"], calls)]
		"Assign":
			return "%s = %s" % [node["target"], ast_to_source(node["value"], calls)]
		"Comp":
			var parts := PackedStringArray()
			for a in node["args"]:
				parts.append(ast_to_source(a, calls))
			var prefix := "@" if calls.has(node["name"]) and node["name"] != "Action" else ""
			return "%s%s(%s)" % [prefix, node["name"], ", ".join(parts)]
	return "null"


static func _operand(node: Dictionary, min_prec: int, calls: Dictionary) -> String:
	var inner := ast_to_source(node, calls)
	var prec := 10
	match node.get("k"):
		"Ternary": prec = 1
		"BinOp": prec = PRECEDENCE.get(node["op"], 0)
		"UnaryOp": prec = 8
	return "(%s)" % inner if prec < min_prec else inner


class _Collector:
	extends RefCounted
	var ids := {}
	var lines: Array = []


static func _value(v: Variant, lib: OUILibrary, col: _Collector) -> String:
	match typeof(v):
		TYPE_NIL:
			return "null"
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(String(v))
		TYPE_FLOAT, TYPE_INT:
			return OUIEcma.number_to_string(float(v))
		TYPE_BOOL:
			return "true" if v else "false"
	if OUIAst.is_element(v):
		if v.has("statementId") and v["statementId"] != null:
			var sid: String = v["statementId"]
			if not col.ids.has(sid):
				var expr := _element_expr(v, lib, col)
				if not col.ids.has(sid):
					col.ids[sid] = true
					col.lines.append([sid, "%s = %s" % [sid, expr]])
			return sid
		return _element_expr(v, lib, col)
	if OUIAst.is_ast(v):
		return ast_to_source(v, lib.call_defs)
	if typeof(v) == TYPE_ARRAY:
		var parts := PackedStringArray()
		for x in v:
			parts.append(_value(x, lib, col))
		return "[" + ", ".join(parts) + "]"
	if typeof(v) == TYPE_DICTIONARY:
		var parts := PackedStringArray()
		for k in v:
			parts.append("%s: %s" % [k, _value(v[k], lib, col)])
		return "{" + ", ".join(parts) + "}"
	return "null"


static func _element_expr(el: Dictionary, lib: OUILibrary, col: _Collector) -> String:
	var name: String = el["typeName"]
	var props: Dictionary = el["props"]
	if lib.has_component(name):
		var params: Array = lib.components[name]
		var args: Array = []
		for p in params:
			args.append(_value(props.get(p["name"]), lib, col))
		while args.size() > 0 and args[-1] == "null":
			var p: Dictionary = params[args.size() - 1]
			if p["required"]:
				break
			args.pop_back()
		return "%s(%s)" % [name, ", ".join(PackedStringArray(args))]
	var parts := PackedStringArray()
	for k in props:
		parts.append(_value(props[k], lib, col))
	return "%s(%s)" % [name, ", ".join(parts)]


static func tree_to_source(root: Dictionary, lib: OUILibrary, state_decls: Dictionary = {}) -> String:
	var col := _Collector.new()
	var root_expr := _element_expr(root, lib, col)
	var root_id: String = root.get("statementId") if root.get("statementId") != null else "root"
	var lines := PackedStringArray(["%s = %s" % [root_id, root_expr]])
	for entry in col.lines:
		if entry[0] != root_id:
			lines.append(entry[1])
	for name in state_decls:
		if state_decls[name] != null:
			lines.append("%s = %s" % [name, _value(state_decls[name], lib, col)])
	return "\n".join(lines)
