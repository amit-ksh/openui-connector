## Host-agnostic OpenUI runtime: one per message/surface. No Node or Control classes,
## so the Control reconciler and headless tests drive it the same way.
##
## Owns the parse result, the reactive store, form state, the query manager and
## action dispatch. Port of lang-core runtime/renderer/{runtime,actions,state}.ts.
##
##   var rt := OUIRuntime.new(lib)
##   rt.tools = {"listTickets": func(args): return {...}}   # or null for no tools
##   rt.host_event.connect(func(e): print(e))
##   rt.set_source(text, false)                              # or push_chunk() while streaming
##   var out := rt.evaluate_tree()                           # {tree, errors}
##   await rt.trigger_action("Save", "form", button_props["action"])
class_name OUIRuntime
extends RefCounted

## The evaluated tree may have changed (source, store, query or mutation change).
signal tree_changed
## A host event `{type, humanFriendlyMessage, params, formName?, formState}` was produced.
signal host_event(event: Dictionary)
## The store changed through user input or an action (not through declared defaults).
signal state_changed(snapshot: Dictionary)

const ToolError := OUIQueryManager.ToolError
const Pending := OUIQueryManager.Pending

var lib: OUILibrary
var store := OUIStore.new()
var queries := OUIQueryManager.new()
## Last parse result (see OUIParser), or null before any source.
var result: Variant = null
## True while the source is still streaming; queries and mutations wait for the end.
var streaming := false
## Saved state to restore on mount: {"$name": value, "formName": {...}}.
var initial_state: Dictionary = {}

var _stream: OUIParser.Stream = null
var _ctx := OUIEval.Ctx.new()
var _extra_scope := {}
var _initializing := false
var _init_key := ""
var _disposed := false


func _init(library: OUILibrary) -> void:
	lib = library
	_ctx.lib = lib
	_ctx.get_state = _get_state
	_ctx.resolve_ref_fn = _resolve_ref
	store.changed.connect(_on_store_changed)
	queries.changed.connect(_on_queries_changed)


## Tools: name -> Callable(args: Dictionary) -> value | ToolError | Pending. null = no provider.
var tools: Variant:
	get:
		return queries.tools
	set(v):
		queries.tools = v


# ── Source ──────────────────────────────────────────────────────────────────

## Replace the whole program text. `streaming` true keeps queries idle.
func set_source(text: String, is_streaming := false) -> void:
	if _stream == null:
		_stream = OUIParser.new(lib).stream()
	streaming = is_streaming
	result = _stream.set_text(text, not is_streaming)
	_commit()


## Append a chunk. Pass `complete` on the last one to run queries.
func push_chunk(chunk: String, complete := false) -> void:
	if _stream == null:
		_stream = OUIParser.new(lib).stream()
	streaming = not complete
	result = _stream.push(chunk, complete)
	_commit()


## Declared state defaults, restored state, then queries and mutations (after stream end).
func _commit() -> void:
	if _disposed:
		return
	var decls: Dictionary = result.get("stateDeclarations", {})
	var key := JSON.stringify([_jsonable(decls), _jsonable(initial_state)])
	if key != _init_key:
		_init_key = key
		_initializing = true
		var bindings := {}
		for k in initial_state:
			if String(k).begins_with("$"):
				bindings[k] = initial_state[k]
			else:
				store.set_value(k, initial_state[k])  # form state, kept as {value, componentType}
		store.initialize(decls, bindings)
		_initializing = false
	if not streaming:
		_sync_queries()
		_sync_mutations()
	tree_changed.emit()


func _sync_queries() -> void:
	_refresh_ctx()
	queries.evaluate_statements(result.get("queryStatements", []), _ctx)


func _sync_mutations() -> void:
	_refresh_ctx()
	var nodes: Array = []
	for mn in result.get("mutationStatements", []):
		var t: Variant = OUIEval.evaluate(mn["toolAST"], _ctx) if mn.get("toolAST") != null else null
		nodes.append({"statementId": mn["statementId"], "toolName": "" if t == null else OUIEcma.to_js_string(t)})
	queries.register_mutations(nodes)


func _on_store_changed() -> void:
	if _initializing or _disposed:
		return
	if not streaming and result != null:
		_sync_queries()
	tree_changed.emit()


func _on_queries_changed() -> void:
	if not _disposed:
		tree_changed.emit()


## Advance query auto-refresh timers. The host calls this per frame (optional).
func tick(delta: float) -> void:
	queries.tick(delta)


## Stop everything and break reference cycles. Call when the surface goes away.
func dispose() -> void:
	_disposed = true
	queries.dispose()
	_ctx.get_state = Callable()
	_ctx.resolve_ref_fn = Callable()
	_ctx.functions = {}


# ── Evaluation ──────────────────────────────────────────────────────────────

func _refresh_ctx() -> void:
	var schema: Dictionary = lib.spec.get("schema", {})
	var fns := {}
	for fname in schema.get("functions", {}):
		var fdef: Dictionary = schema["functions"][fname].duplicate()
		fdef["fn"] = lib.functions.get(fname, Callable())
		fns[fname] = fdef
	_ctx.functions = fns
	_ctx.actions = schema.get("actions", {})


static func unwrap_field_value(v: Variant) -> Variant:
	if typeof(v) == TYPE_DICTIONARY and v.has("value"):
		return v["value"]
	return v


func _get_state(name: String) -> Variant:
	if _extra_scope.has(name):
		return _extra_scope[name]
	return unwrap_field_value(store.get_value(name))


func _resolve_ref(name: String) -> Variant:
	var m: Variant = queries.get_mutation_result(name)
	if m != null:
		return m
	return queries.get_result(name)


## The evaluation context (state, query results, library functions). Read-only for hosts.
func context() -> OUIEval.Ctx:
	_refresh_ctx()
	return _ctx


## Evaluate the tree against the current store and query results.
## Returns {tree: Dictionary|null, errors: Array of runtime OpenUIError}.
func evaluate_tree() -> Dictionary:
	var errors: Array = []
	var tree: Variant = null
	if result == null:
		return {"tree": null, "errors": errors}
	_refresh_ctx()
	if result.get("root") != null:
		tree = OUIEval.evaluate_element(result["root"], _ctx, errors)
	elif result.has("rootExpression"):
		var v: Variant = OUIEval.evaluate(result["rootExpression"], _ctx, true)
		if OUIAst.is_element(v):
			tree = OUIEval.evaluate_element(v, _ctx, errors)
		else:
			errors.append({"source": "runtime", "code": "no-root", "statementId": "root", "message": "root does not evaluate to a component"})
	return {"tree": tree, "errors": errors}


## Every error: parser, runtime (from `evaluate_tree`) and failed queries/mutations.
func get_errors(runtime_errors: Array = []) -> Array:
	var out: Array = []
	if result != null:
		for e in result["meta"]["errors"]:
			var o: Dictionary = e.duplicate()
			o["source"] = "parser"
			out.append(o)
	out.append_array(runtime_errors)
	out.append_array(queries.get_errors())
	return out


## Retry failed queries.
func retry() -> void:
	var ids: Array = []
	for e in queries.get_errors():
		if e.get("source") == "query":
			ids.append(e["statementId"])
	queries.invalidate(ids)


# ── Fields and bindings ─────────────────────────────────────────────────────

func get_field_value(form_name: String, name: String) -> Variant:
	if form_name == "":
		return unwrap_field_value(store.get_value(name))
	var data: Variant = store.get_value(form_name)
	if typeof(data) != TYPE_DICTIONARY:
		return null
	return unwrap_field_value(data.get(name))


## Write a form field as {value, componentType}; page-level when `form_name` is empty.
func set_field_value(form_name: String, component_type: String, name: String, value: Variant, notify_save := true) -> void:
	var wrapped := {"value": value, "componentType": component_type}
	if form_name == "":
		store.set_value(name, wrapped)
	else:
		var raw: Variant = store.get_value(form_name)
		var data: Dictionary = (raw as Dictionary).duplicate() if typeof(raw) == TYPE_DICTIONARY else {}
		data[name] = wrapped
		store.set_value(form_name, data)
	if notify_save:
		state_changed.emit(store.snapshot())


## Write a bindable prop: `binding` is the `{__reactive: "assign", target, expr}` an
## evaluated element carries; `$value` in `expr` is the new value.
func set_binding(binding: Dictionary, value: Variant) -> void:
	_extra_scope = {"$value": value}
	var next: Variant = OUIEval.evaluate(binding["expr"], _ctx)
	_extra_scope = {}
	store.set_value(binding["target"], next)
	state_changed.emit(store.snapshot())


## Current value for a bound prop (the store value of its target).
func get_binding_value(binding: Dictionary) -> Variant:
	return _get_state(binding["target"])


## What an action event carries: the named form, or the whole store.
func get_form_payload(form_name: String) -> Dictionary:
	if form_name != "":
		var raw: Variant = store.get_value(form_name)
		if typeof(raw) == TYPE_DICTIONARY:
			return {form_name: raw}
	return store.snapshot()


## A component's default value is stored once streaming ends, unless the user set one.
func apply_default(form_name: String, component_type: String, name: String, existing: Variant, default_value: Variant) -> void:
	if not streaming and existing == null and default_value != null:
		set_field_value(form_name, component_type, name, default_value, false)


# ── Actions ─────────────────────────────────────────────────────────────────

func _emit_event(type: String, message: String, params: Dictionary, form_name: String) -> void:
	var e := {"type": type, "params": params, "humanFriendlyMessage": message, "formState": get_form_payload(form_name)}
	if form_name != "":
		e["formName"] = form_name
	host_event.emit(e)


## Run a Button's action. `action` is an action plan `{steps}`, a legacy `{type, params}`
## dictionary, or null (sends `label` as continue_conversation). Plans run in order; a
## failed `@Run` of a mutation stops the rest. Coroutine-safe: `await` it when tools may
## be async. Form state is read per step, so an earlier @Set is visible to a later event.
func trigger_action(label: String, form_name: String = "", action: Variant = null) -> void:
	if typeof(action) == TYPE_DICTIONARY and not action.has("steps"):
		var type: String = action.get("type", "continue_conversation")
		if _ctx.actions.has(type):
			return  # a legacy object cannot pose as a custom action
		var params: Dictionary = (action.get("params", {}) as Dictionary).duplicate()
		for k in ["url", "context"]:
			if action.get(k) != null and action.get(k) != "":
				params[k] = action[k]
		_emit_event(type, label, params, form_name)
		return
	if OUIAst.is_action_plan(action):
		for step in action["steps"]:
			var go: bool = await _run_step(step, form_name)
			if not go:
				return
		return
	_emit_event("continue_conversation", label, {}, form_name)


## Returns false to halt the plan.
func _run_step(step: Dictionary, form_name: String) -> bool:
	match step.get("type"):
		"run":
			if step.get("refType") == "mutation":
				var args: Dictionary = {}
				for mn in result.get("mutationStatements", []):
					if mn["statementId"] == step["statementId"]:
						if mn.get("argsAST") != null:
							var a: Variant = OUIEval.evaluate(mn["argsAST"], _ctx)
							if typeof(a) == TYPE_DICTIONARY:
								args = a
						break
				var ok: bool = await queries.fire_mutation(step["statementId"], args)
				return ok
			queries.invalidate([step["statementId"]])
		"continue_conversation":
			var params := {}
			if step.has("context"):
				params["context"] = step["context"]
			_emit_event("continue_conversation", step.get("message", ""), params, form_name)
		"open_url":
			_emit_event("open_url", "", {"url": step.get("url")}, form_name)
		"custom_action":
			_emit_event(step["name"], "", step.get("params", {}), form_name)
		"set":
			if step.get("valueAST") == null:
				push_warning("[openui] Set action for %s has no value, skipping" % step.get("target"))
			else:
				store.set_value(step["target"], OUIEval.evaluate(step["valueAST"], _ctx))
				state_changed.emit(store.snapshot())
		"reset":
			var decls: Dictionary = result.get("stateDeclarations", {}) if result != null else {}
			for target in step["targets"]:
				store.set_value(target, decls.get(target), true)
			state_changed.emit(store.snapshot())
	return true


static func _jsonable(v: Variant) -> Variant:
	match typeof(v):
		TYPE_ARRAY:
			var out: Array = []
			for x in v:
				out.append(_jsonable(x))
			return out
		TYPE_DICTIONARY:
			var o := {}
			for k in v:
				o[k] = _jsonable(v[k])
			return o
		TYPE_OBJECT:
			return null
	return v
