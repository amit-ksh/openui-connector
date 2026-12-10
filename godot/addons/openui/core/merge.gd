## Edit-mode merge (language.md §7): patch statements replace by name, new
## names append, `name = null` deletes, unreachable statements are removed.
class_name OUIMerge
extends RefCounted


static func _parse_statements(input: String) -> Array:
	var out: Array = []
	for s in OUISource.split(OUILexer.tokenize(input)):
		var end: int = s["end"] if s["end"] >= 0 else input.length()
		out.append({
			"id": s["id"],
			"ast": OUIExprParser.parse(s["tokens"]),
			"raw": input.substr(s["start"], end - s["start"]).rstrip(" \t\r\n"),
		})
	return out


static func _collect_refs(node: Dictionary, out: Dictionary) -> void:
	OUIAst.walk(node, func(cur: Dictionary) -> void:
		if cur.get("k") == "Ref" or cur.get("k") == "RuntimeRef":
			out[cur["n"]] = true)


static func merge(existing: String, patch: String, root_id := "root") -> String:
	var ex := _parse_statements(existing)
	var pa := _parse_statements(OUISource.strip_fences(patch))
	if ex.is_empty():
		var lines := PackedStringArray()
		for s in pa:
			lines.append(s["raw"])
		return "\n".join(lines)
	if pa.is_empty():
		return existing
	var merged := {}
	var asts := {}
	var order: Array = []
	for s in ex:
		if not merged.has(s["id"]):
			order.append(s["id"])
		merged[s["id"]] = s["raw"]
		asts[s["id"]] = s["ast"]
	for s in pa:
		if s["ast"].get("k") == "Null":
			merged.erase(s["id"])
			asts.erase(s["id"])
			order.erase(s["id"])
			continue
		if not merged.has(s["id"]):
			order.append(s["id"])
		merged[s["id"]] = s["raw"]
		asts[s["id"]] = s["ast"]
	if asts.has(root_id):
		var reachable := {root_id: true}
		var queue: Array = [root_id]
		while not queue.is_empty():
			var id: String = queue.pop_back()
			if not asts.has(id):
				continue
			var refs := {}
			_collect_refs(asts[id], refs)
			for r in refs:
				if not reachable.has(r) and asts.has(r):
					reachable[r] = true
					queue.append(r)
		for id in order:
			if String(id).begins_with("$"):
				reachable[id] = true
		for i in range(order.size() - 1, -1, -1):
			if not reachable.has(order[i]):
				merged.erase(order[i])
				order.remove_at(i)
	var out := PackedStringArray()
	for id in order:
		if merged.has(id):
			out.append(merged[id])
	return "\n".join(out)
