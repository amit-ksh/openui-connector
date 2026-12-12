## Reactive Query / Mutation manager (language.md §6.1, §6.2). Host-agnostic.
##
## Port of lang-core runtime/queryManager.ts. Tools are Callables
## `func(args: Dictionary) -> Variant` held in `tools` (name -> Callable). A tool may
## return a plain value, an `OUIQueryManager.ToolError`, or a `Pending` that the host
## resolves later (async). `tools == null` means "no provider": nothing is fetched.
class_name OUIQueryManager
extends RefCounted

## Emitted whenever a query result, loading flag, mutation result or error changes.
signal changed


## A failed tool call. Return one from a tool Callable (GDScript has no exceptions).
class ToolError:
	extends RefCounted
	var message: String
	## "tool-error" or "mcp-error"
	var code: String
	func _init(msg := "", c := "tool-error") -> void:
		message = msg
		code = c


## A tool result the host settles later: `resolve(value)` or `reject(message)`.
class Pending:
	extends RefCounted
	signal settled
	var done := false
	var value: Variant = null
	func resolve(v: Variant = null) -> void:
		if done:
			return
		done = true
		value = v
		settled.emit()
	func reject(message: String) -> void:
		if done:
			return
		done = true
		value = ToolError.new(message)
		settled.emit()


## name -> Callable(args: Dictionary) -> Variant, or null for no provider.
var tools: Variant = null

var _queries := {}      # statementId -> entry Dictionary
var _mutations := {}    # statementId -> {toolName, result, error}
var _cache := {}        # cacheKey -> {data, inFlight, failed}
var _disposed := false
var _generation := 0
var _statements: Array = []
var _ctx: OUIEval.Ctx = null
var _extra_deps: Callable = Callable()
var _nodes := {}
var _seen := {}         # reader statementId -> {waitedId: data}


# ── Cache key ───────────────────────────────────────────────────────────────

static func _stable(v: Variant) -> String:
	if OUIAst.is_undefined(v):
		return "\"__undefined__\""
	match typeof(v):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if v else "false"
		TYPE_INT, TYPE_FLOAT:
			return OUIEcma.number_to_string(float(v))
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(String(v))
		TYPE_ARRAY:
			var parts: Array = []
			for x in v:
				parts.append(_stable(x))
			return "[" + ",".join(parts) + "]"
		TYPE_DICTIONARY:
			var keys: Array = v.keys()
			keys.sort()
			var parts: Array = []
			for k in keys:
				parts.append(JSON.stringify(String(k)) + ":" + _stable(v[k]))
			return "{" + ",".join(parts) + "}"
	return "null"


static func build_cache_key(tool_name: String, args: Variant, deps: Variant) -> String:
	var deps_key := "::" + _stable(deps) if deps != null else ""
	return tool_name + "::" + _stable(args) + deps_key


# ── Query nodes ─────────────────────────────────────────────────────────────

func _to_node(st: Dictionary) -> Dictionary:
	var tool_name := ""
	if st.get("toolAST") != null:
		var t: Variant = OUIEval.evaluate(st["toolAST"], _ctx)
		tool_name = "" if t == null else OUIEcma.to_js_string(t)
	var deps := {}
	for ref in st.get("deps", []):
		deps[ref] = _ctx.state(ref)
	if _extra_deps.is_valid():
		var extra: Variant = _extra_deps.call(tool_name)
		if typeof(extra) == TYPE_DICTIONARY:
			for k in extra:
				deps[k] = extra[k]
	var refresh: Variant = OUIEval.evaluate(st["refreshAST"], _ctx) if st.get("refreshAST") != null else null
	return {
		"statementId": st["statementId"],
		"toolName": tool_name,
		"args": OUIEval.evaluate(st["argsAST"], _ctx) if st.get("argsAST") != null else null,
		"defaults": OUIEval.evaluate(st["defaultsAST"], _ctx) if st.get("defaultsAST") != null else null,
		"refreshInterval": float(refresh) if OUIEcma.is_number(refresh) else 0.0,
		"deps": deps if not deps.is_empty() else null,
		"complete": st.get("complete", true),
		"waitFor": st.get("waitFor", []),
	}


func _build_node(st: Dictionary) -> Dictionary:
	var reads := {}
	for id in st.get("waitFor", []):
		reads[id] = _get_data(id)
	var node := _to_node(st)
	_seen[st["statementId"]] = reads
	_nodes[st["statementId"]] = node
	return node


## Run the program's query statements. `context` is read live on each evaluation.
func evaluate_statements(statements: Array, context: OUIEval.Ctx, extra_deps := Callable()) -> void:
	if _disposed:
		return
	_statements = statements
	_ctx = context
	_extra_deps = extra_deps
	_nodes.clear()
	_seen.clear()
	var nodes: Array = []
	for st in statements:
		nodes.append(_build_node(st))
	_apply_nodes(nodes)
	_reevaluate_readers()


## Re-evaluate readers whose waited-on result changed. Bounded so cycles end.
func _reevaluate_readers() -> void:
	for round in _statements.size() + 1:
		if _disposed or _ctx == null:
			return
		var stale := {}
		for st in _statements:
			for id in st.get("waitFor", []):
				var seen: Dictionary = _seen.get(st["statementId"], {})
				if not seen.has(id) or not OUIAst.same(_get_data(id), seen[id]):
					stale[st["statementId"]] = true
					break
		if stale.is_empty():
			return
		var nodes: Array = []
		for st in _statements:
			nodes.append(_build_node(st) if stale.has(st["statementId"]) else _nodes[st["statementId"]])
		_apply_nodes(nodes)


func _apply_nodes(nodes: Array) -> void:
	if _disposed:
		return
	var active := {}
	for n in nodes:
		active[n["statementId"]] = true
	for sid in _queries.keys():
		if not active.has(sid):
			var q: Dictionary = _queries[sid]
			_queries.erase(sid)
			_cleanup_cache(q["cacheKey"])
			if q["prevCacheKey"] != "":
				_cleanup_cache(q["prevCacheKey"])
	for node in nodes:
		if not node["complete"]:
			continue
		var cache_key := build_cache_key(node["toolName"], node["args"], node["deps"])
		var sid: String = node["statementId"]
		if _queries.has(sid):
			var ex: Dictionary = _queries[sid]
			if ex["cacheKey"] != cache_key:
				ex["prevCacheKey"] = ex["cacheKey"]
			ex["toolName"] = node["toolName"]
			ex["args"] = node["args"]
			ex["defaults"] = node["defaults"]
			ex["cacheKey"] = cache_key
		else:
			_queries[sid] = {
				"toolName": node["toolName"], "args": node["args"], "defaults": node["defaults"],
				"cacheKey": cache_key, "prevCacheKey": "", "loading": false, "everFetched": false,
				"refreshInterval": 0.0, "elapsed": 0.0, "needsRefetch": false,
				"waiting": false, "waitFor": [], "error": null,
			}
		var q: Dictionary = _queries[sid]
		q["waitFor"] = node["waitFor"]
		q["waiting"] = false
		for dep in node["waitFor"]:
			if OUIAst.is_undefined(_get_data(dep)):
				q["waiting"] = true
				break
		if q["waiting"]:
			continue
		var entry: Variant = _cache.get(cache_key)
		var settled: bool = entry != null and (not OUIAst.is_undefined(entry["data"]) or entry["failed"])
		if tools != null and not settled and not (entry != null and entry["inFlight"]):
			_execute_fetch(cache_key, sid)
		q["refreshInterval"] = node["refreshInterval"]
	changed.emit()


# ── Fetching ────────────────────────────────────────────────────────────────

## Calls a tool; returns {ok, data} or {ok:false, code, message, available}.
func _call_tool(tool_name: String, args: Dictionary) -> Dictionary:
	var map: Dictionary = tools if typeof(tools) == TYPE_DICTIONARY else {}
	if not map.has(tool_name) or not (map[tool_name] is Callable) or not (map[tool_name] as Callable).is_valid():
		var names: Array = map.keys()
		return {"ok": false, "code": "tool-not-found", "message": "", "available": names}
	var r: Variant = (map[tool_name] as Callable).call(args)
	if r is Pending:
		if not r.done:
			await r.settled
		r = r.value
	if r is ToolError:
		return {"ok": false, "code": r.code, "message": r.message, "available": []}
	return {"ok": true, "data": r}


func _execute_fetch(cache_key: String, sid: String) -> void:
	if tools == null:
		return
	var q: Variant = _queries.get(sid)
	if q == null:
		return
	var tool_name: String = q["toolName"]
	var args: Variant = q["args"]
	var entry: Dictionary
	if _cache.has(cache_key):
		entry = _cache[cache_key]
		entry["inFlight"] = true
	else:
		entry = {"data": OUIAst.UNDEFINED, "inFlight": true, "failed": false}
		_cache[cache_key] = entry
	q["loading"] = true
	changed.emit()

	var out := await _call_tool(tool_name, args if typeof(args) == TYPE_DICTIONARY else {})
	if not _disposed:
		var current: Variant = _queries.get(sid)
		if current == null or current["cacheKey"] != cache_key:
			pass  # stale: the query was removed or its key changed; drop the result
		elif out["ok"]:
			entry["data"] = out["data"]
			entry["failed"] = false
			current["everFetched"] = true
			for other in _queries.values():
				if other["cacheKey"] == cache_key:
					other["error"] = null
			if current["prevCacheKey"] != "" and current["prevCacheKey"] != cache_key:
				var prev: String = current["prevCacheKey"]
				current["prevCacheKey"] = ""
				_cleanup_cache(prev)
		else:
			var failure := _failure("Query", tool_name, out)
			for other_id in _queries:
				var other: Dictionary = _queries[other_id]
				if other["cacheKey"] != cache_key:
					continue
				var err := failure.duplicate()
				err["source"] = "query"
				err["statementId"] = other_id
				other["error"] = err
				entry["failed"] = true
	# finally
	entry["inFlight"] = false
	var cur: Variant = _queries.get(sid)
	if cur != null and cur["cacheKey"] == cache_key:
		cur["loading"] = false
		changed.emit()
		if cur["needsRefetch"]:
			cur["needsRefetch"] = false
			_execute_fetch(cur["cacheKey"], sid)
	else:
		changed.emit()
	_reevaluate_readers()


func _failure(kind: String, tool_name: String, out: Dictionary) -> Dictionary:
	var code: String = out["code"]
	var e := {"component": kind, "toolName": tool_name, "code": code}
	match code:
		"tool-not-found":
			e["message"] = "%s tool \"%s\" not found" % [kind, tool_name]
			if not out["available"].is_empty():
				e["hint"] = "Available tools: " + ", ".join(out["available"])
		"mcp-error":
			e["message"] = "%s \"%s\" returned an error: %s" % [kind, tool_name, out["message"]]
		_:
			e["message"] = "%s \"%s\" failed: %s" % [kind, tool_name, out["message"]]
	return e


func _cleanup_cache(cache_key: String) -> void:
	for q in _queries.values():
		if q["cacheKey"] == cache_key or q["prevCacheKey"] == cache_key:
			return
	_cache.erase(cache_key)


# ── Accessors ───────────────────────────────────────────────────────────────

## Fetched result, or the previous one while refetching; UNDEFINED before the first.
func _get_data(sid: String) -> Variant:
	var q: Variant = _queries.get(sid)
	if q == null:
		return OUIAst.UNDEFINED
	var e: Variant = _cache.get(q["cacheKey"])
	var data: Variant = e["data"] if e != null else OUIAst.UNDEFINED
	if not OUIAst.is_undefined(data) or q["prevCacheKey"] == "":
		return data
	var pe: Variant = _cache.get(q["prevCacheKey"])
	return pe["data"] if pe != null else OUIAst.UNDEFINED


func has_query(sid: String) -> bool:
	return _queries.has(sid)


## The query result, or its defaults before the first fetch; null for unknown ids.
func get_result(sid: String) -> Variant:
	if not _queries.has(sid):
		return null
	var data: Variant = _get_data(sid)
	return _queries[sid]["defaults"] if OUIAst.is_undefined(data) else data


## {toolName, args} the query was last evaluated with, or null.
func get_call(sid: String) -> Variant:
	var q: Variant = _queries.get(sid)
	return null if q == null else {"toolName": q["toolName"], "args": q["args"]}


func is_loading(sid: String) -> bool:
	return _is_pending(sid, {})


func is_any_loading() -> bool:
	for q in _queries.values():
		if q["loading"]:
			return true
	return false


func _is_pending(sid: String, seen: Dictionary) -> bool:
	var q: Variant = _queries.get(sid)
	if q == null or seen.has(sid):
		return false
	seen[sid] = true
	if q["loading"]:
		return true
	if q["waiting"]:
		for dep in q["waitFor"]:
			if _is_pending(dep, seen):
				return true
	return false


## Errors of every failed query and mutation, in OpenUIError shape.
func get_errors() -> Array:
	var out: Array = []
	for q in _queries.values():
		if q["error"] != null:
			out.append(q["error"])
	for m in _mutations.values():
		if m["error"] != null:
			out.append(m["error"])
	return out


## Refetch the given queries (all when empty). A query in flight refetches after it lands.
func invalidate(ids: Array = []) -> void:
	if _disposed or tools == null:
		return
	var targets: Array = []
	if ids.is_empty():
		targets = _queries.keys()
	else:
		for id in ids:
			if _queries.has(id):
				targets.append(id)
	for sid in targets:
		var q: Dictionary = _queries[sid]
		if q["waiting"]:
			continue
		var entry: Variant = _cache.get(q["cacheKey"])
		if entry != null and entry["inFlight"]:
			q["needsRefetch"] = true
		else:
			_execute_fetch(q["cacheKey"], sid)


## Advance auto-refresh timers (`refreshInterval` seconds). The host calls this per frame.
func tick(delta: float) -> void:
	if _disposed or tools == null:
		return
	for sid in _queries.keys():
		var q: Dictionary = _queries[sid]
		if q["refreshInterval"] <= 0.0 or q["waiting"]:
			continue
		q["elapsed"] += delta
		if q["elapsed"] >= q["refreshInterval"]:
			q["elapsed"] = 0.0
			var entry: Variant = _cache.get(q["cacheKey"])
			if entry == null or not entry["inFlight"]:
				_execute_fetch(q["cacheKey"], sid)


# ── Mutations ───────────────────────────────────────────────────────────────

## nodes: [{statementId, toolName}]
func register_mutations(nodes: Array) -> void:
	var active := {}
	for n in nodes:
		active[n["statementId"]] = true
	for sid in _mutations.keys():
		if not active.has(sid):
			_mutations.erase(sid)
	for n in nodes:
		var sid: String = n["statementId"]
		if _mutations.has(sid):
			var m: Dictionary = _mutations[sid]
			if m["toolName"] != n["toolName"]:
				m["toolName"] = n["toolName"]
				m["result"] = _result("idle")
				m["error"] = null
		else:
			_mutations[sid] = {"toolName": n["toolName"], "result": _result("idle"), "error": null}
	changed.emit()


static func _result(status: String, data: Variant = null, error: Variant = null) -> Dictionary:
	return {"status": status, "data": data, "error": error}


## Coroutine-capable: `var ok: bool = await qm.fire_mutation(...)`.
func fire_mutation(sid: String, args: Dictionary, refresh_ids: Array = []) -> bool:
	if _disposed or tools == null:
		return false
	var m: Variant = _mutations.get(sid)
	if m == null:
		return false
	if m["result"]["status"] == "loading":
		return false  # no double submit
	var gen := _generation
	m["result"] = _result("loading")
	changed.emit()
	var out := await _call_tool(m["toolName"], args)
	if _disposed or gen != _generation:
		return false
	var success: bool = out["ok"]
	if success:
		m["result"] = _result("success", out["data"])
		m["error"] = null
	else:
		var text: String = out["message"] if out["code"] != "tool-not-found" else "[openui] No handler for tool \"%s\"" % m["toolName"]
		m["result"] = _result("error", null, text)
		var err := _failure("Mutation", m["toolName"], out)
		err["source"] = "mutation"
		err["statementId"] = sid
		m["error"] = err
	changed.emit()
	if success and not refresh_ids.is_empty():
		invalidate(refresh_ids)
	return success


func get_mutation_result(sid: String) -> Variant:
	var m: Variant = _mutations.get(sid)
	return null if m == null else m["result"]


# ── Lifecycle ───────────────────────────────────────────────────────────────

func activate() -> void:
	_disposed = false


func dispose() -> void:
	_disposed = true
	_generation += 1
	for q in _queries.values():
		q["refreshInterval"] = 0.0
		q["loading"] = false
		q["needsRefetch"] = false
	_mutations.clear()
	_ctx = null
	_extra_deps = Callable()
