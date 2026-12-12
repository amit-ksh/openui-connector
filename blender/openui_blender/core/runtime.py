"""Host-agnostic OpenUI runtime: one per message/surface. No Blender or UI classes,
so a renderer and headless tests drive it the same way.

Owns the parse result, the reactive store, form state, the query manager and
action dispatch. Port of lang-core runtime/renderer/{runtime,actions,state}.ts.

    rt = Runtime(lib)
    rt.tools = {"listTickets": lambda args: {...}}   # or None for no tools
    rt.host_event.connect(lambda e: print(e))
    rt.set_source(text, False)                        # or push_chunk() while streaming
    out = rt.evaluate_tree()                          # {"tree", "errors"}
    rt.trigger_action("Save", "form", button_props["action"])

Everything is synchronous. A tool may return a ``Pending`` to settle later;
``trigger_action(..., on_done=cb)`` then calls ``cb`` once the plan finishes.
"""
from __future__ import annotations

import json
import logging
from typing import Any, Callable

from . import ast as oast
from . import evaluator
from .library import Library
from .parser import Parser, Stream
from .query_manager import Pending, QueryManager, ToolError  # noqa: F401  (re-exported)
from .signals import Signal
from .store import Store

_log = logging.getLogger("openui")


def _jsonable(v: Any) -> Any:
    if isinstance(v, list):
        return [_jsonable(x) for x in v]
    if isinstance(v, dict):
        return {str(k): _jsonable(x) for k, x in v.items()}
    if isinstance(v, oast.Sentinel):
        return None
    return v


class Runtime:
    def __init__(self, library: Library) -> None:
        # The evaluated tree may have changed (source, store, query or mutation change).
        self.tree_changed = Signal()
        # A host event {type, humanFriendlyMessage, params, formName?, formState} was produced.
        self.host_event = Signal()
        # The store changed through user input or an action (not through declared defaults). Arg: snapshot dict.
        self.state_changed = Signal()

        self.lib = library
        self.store = Store()
        self.queries = QueryManager()
        # Last parse result (see Parser), or None before any source.
        self.result: dict | None = None
        # True while the source is still streaming; queries and mutations wait for the end.
        self.streaming = False
        # Saved state to restore on mount: {"$name": value, "formName": {...}}.
        self.initial_state: dict = {}

        self._stream: Stream | None = None
        self._ctx = evaluator.Ctx()
        self._extra_scope: dict = {}
        self._initializing = False
        self._init_key = ""
        self._disposed = False
        self._ctx.lib = library
        self._ctx.get_state = self._get_state
        self._ctx.resolve_ref_fn = self._resolve_ref
        self.store.changed.connect(self._on_store_changed)
        self.queries.changed.connect(self._on_queries_changed)

    @property
    def tools(self) -> dict[str, Callable[[dict], Any]] | None:
        """name -> callable(args: dict) -> value | ToolError | Pending. None = no provider."""
        return self.queries.tools

    @tools.setter
    def tools(self, v: dict[str, Callable[[dict], Any]] | None) -> None:
        self.queries.tools = v

    # Source

    def set_source(self, text: str, is_streaming: bool = False) -> None:
        """Replace the whole program text. `is_streaming` True keeps queries idle."""
        if self._stream is None:
            self._stream = Parser(self.lib).stream()
        self.streaming = is_streaming
        self.result = self._stream.set_text(text, not is_streaming)
        self._commit()

    def push_chunk(self, chunk: str, complete: bool = False) -> None:
        """Append a chunk. Pass `complete` on the last one to run queries."""
        if self._stream is None:
            self._stream = Parser(self.lib).stream()
        self.streaming = not complete
        self.result = self._stream.push(chunk, complete)
        self._commit()

    def _commit(self) -> None:
        """Declared state defaults, restored state, then queries and mutations (after stream end)."""
        if self._disposed:
            return
        decls = self.result.get("stateDeclarations", {})
        key = json.dumps([_jsonable(decls), _jsonable(self.initial_state)])
        if key != self._init_key:
            self._init_key = key
            self._initializing = True
            bindings: dict = {}
            for k, v in self.initial_state.items():
                if str(k).startswith("$"):
                    bindings[k] = v
                else:
                    self.store.set_value(k, v)  # form state, kept as {value, componentType}
            self.store.initialize(decls, bindings)
            self._initializing = False
        if not self.streaming:
            self._sync_queries()
            self._sync_mutations()
        self.tree_changed.emit()

    def _sync_queries(self) -> None:
        self._refresh_ctx()
        self.queries.evaluate_statements(self.result.get("queryStatements", []), self._ctx)

    def _sync_mutations(self) -> None:
        self._refresh_ctx()
        nodes: list = []
        for mn in self.result.get("mutationStatements", []):
            t = evaluator.evaluate(mn["toolAST"], self._ctx) if mn.get("toolAST") is not None else None
            from . import ecma
            nodes.append({"statementId": mn["statementId"], "toolName": "" if t is None else ecma.to_js_string(t)})
        self.queries.register_mutations(nodes)

    def _on_store_changed(self) -> None:
        if self._initializing or self._disposed:
            return
        if not self.streaming and self.result is not None:
            self._sync_queries()
        self.tree_changed.emit()

    def _on_queries_changed(self) -> None:
        if not self._disposed:
            self.tree_changed.emit()

    def tick(self, delta: float) -> None:
        """Advance query auto-refresh timers (seconds). The host calls this periodically (optional)."""
        self.queries.tick(delta)

    def dispose(self) -> None:
        """Stop everything and break reference cycles. Call when the surface goes away."""
        self._disposed = True
        self.queries.dispose()
        self._ctx.get_state = None
        self._ctx.resolve_ref_fn = None
        self._ctx.functions = {}

    # Evaluation

    def _refresh_ctx(self) -> None:
        schema = self.lib.spec.get("schema", {})
        fns: dict = {}
        for fname, fd in schema.get("functions", {}).items():
            fdef = dict(fd)
            fdef["fn"] = self.lib.functions.get(fname)
            fns[fname] = fdef
        self._ctx.functions = fns
        self._ctx.actions = schema.get("actions", {})

    @staticmethod
    def unwrap_field_value(v: Any) -> Any:
        if isinstance(v, dict) and "value" in v:
            return v["value"]
        return v

    def _get_state(self, name: str) -> Any:
        if name in self._extra_scope:
            return self._extra_scope[name]
        return self.unwrap_field_value(self.store.get_value(name))

    def _resolve_ref(self, name: str) -> Any:
        m = self.queries.get_mutation_result(name)
        if m is not None:
            return m
        return self.queries.get_result(name)

    def context(self) -> evaluator.Ctx:
        """The evaluation context (state, query results, library functions). Read-only for hosts."""
        self._refresh_ctx()
        return self._ctx

    def evaluate_tree(self) -> dict:
        """Evaluate the tree against the current store and query results.
        Returns {"tree": dict | None, "errors": [runtime OpenUIError]}."""
        errors: list = []
        tree = None
        if self.result is None:
            return {"tree": None, "errors": errors}
        self._refresh_ctx()
        if self.result.get("root") is not None:
            tree = evaluator.evaluate_element(self.result["root"], self._ctx, errors)
        elif "rootExpression" in self.result:
            v = evaluator.evaluate(self.result["rootExpression"], self._ctx, True)
            if oast.is_element(v):
                tree = evaluator.evaluate_element(v, self._ctx, errors)
            else:
                errors.append({"source": "runtime", "code": "no-root", "statementId": "root",
                               "message": "root does not evaluate to a component"})
        return {"tree": tree, "errors": errors}

    def get_errors(self, runtime_errors: list | None = None) -> list:
        """Every error: parser, runtime (from `evaluate_tree`) and failed queries/mutations."""
        out: list = []
        if self.result is not None:
            for e in self.result["meta"]["errors"]:
                o = dict(e)
                o["source"] = "parser"
                out.append(o)
        out.extend(runtime_errors or [])
        out.extend(self.queries.get_errors())
        return out

    def retry(self) -> None:
        """Retry failed queries."""
        ids = [e["statementId"] for e in self.queries.get_errors() if e.get("source") == "query"]
        self.queries.invalidate(ids)

    # Fields and bindings

    def get_field_value(self, form_name: str, name: str) -> Any:
        if form_name == "":
            return self.unwrap_field_value(self.store.get_value(name))
        data = self.store.get_value(form_name)
        if not isinstance(data, dict):
            return None
        return self.unwrap_field_value(data.get(name))

    def set_field_value(self, form_name: str, component_type: str, name: str, value: Any,
                        notify_save: bool = True) -> None:
        """Write a form field as {value, componentType}; page-level when `form_name` is empty."""
        wrapped = {"value": value, "componentType": component_type}
        if form_name == "":
            self.store.set_value(name, wrapped)
        else:
            raw = self.store.get_value(form_name)
            data = dict(raw) if isinstance(raw, dict) else {}
            data[name] = wrapped
            self.store.set_value(form_name, data)
        if notify_save:
            self.state_changed.emit(self.store.snapshot())

    def set_binding(self, binding: dict, value: Any) -> None:
        """Write a bindable prop: `binding` is the {__reactive: "assign", target, expr} an
        evaluated element carries; `$value` in `expr` is the new value."""
        self._extra_scope = {"$value": value}
        nxt = evaluator.evaluate(binding["expr"], self._ctx)
        self._extra_scope = {}
        self.store.set_value(binding["target"], nxt)
        self.state_changed.emit(self.store.snapshot())

    def get_binding_value(self, binding: dict) -> Any:
        """Current value for a bound prop (the store value of its target)."""
        return self._get_state(binding["target"])

    def get_form_payload(self, form_name: str) -> dict:
        """What an action event carries: the named form, or the whole store."""
        if form_name != "":
            raw = self.store.get_value(form_name)
            if isinstance(raw, dict):
                return {form_name: raw}
        return self.store.snapshot()

    def apply_default(self, form_name: str, component_type: str, name: str, existing: Any, default_value: Any) -> None:
        """A component's default value is stored once streaming ends, unless the user set one."""
        if not self.streaming and existing is None and default_value is not None:
            self.set_field_value(form_name, component_type, name, default_value, False)

    # Actions

    def _emit_event(self, etype: str, message: str, params: dict, form_name: str) -> None:
        e = {"type": etype, "params": params, "humanFriendlyMessage": message,
             "formState": self.get_form_payload(form_name)}
        if form_name != "":
            e["formName"] = form_name
        self.host_event.emit(e)

    def trigger_action(self, label: str, form_name: str = "", action: Any = None,
                       on_done: Callable[[], None] | None = None) -> None:
        """Run a Button's action. `action` is an action plan `{steps}`, a legacy
        `{type, params}` dict, or None (sends `label` as continue_conversation). Plans
        run in order; a failed `@Run` of a mutation stops the rest. `on_done` runs when
        the plan finishes (immediately when every tool answers synchronously). Form
        state is read per step, so an earlier @Set is visible to a later event."""
        def finish() -> None:
            if on_done is not None:
                on_done()
        if isinstance(action, dict) and "steps" not in action:
            etype = action.get("type", "continue_conversation")
            if etype in self._ctx.actions:
                return finish()  # a legacy object cannot pose as a custom action
            params = dict(action.get("params", {}))
            for k in ("url", "context"):
                if action.get(k) is not None and action.get(k) != "":
                    params[k] = action[k]
            self._emit_event(etype, label, params, form_name)
            return finish()
        if oast.is_action_plan(action):
            steps = list(action["steps"])

            def run_from(i: int) -> None:
                while i < len(steps):
                    state = {"sync": True, "result": None, "fired": False}

                    def cont(go: bool, idx: int = i, st: dict = state) -> None:
                        if st["sync"]:
                            st["result"] = go
                            st["fired"] = True
                        elif go:
                            run_from(idx + 1)
                        else:
                            finish()
                    self._run_step(steps[i], form_name, cont)
                    state["sync"] = False
                    if not state["fired"]:
                        return  # settles later; cont() resumes the plan
                    if not state["result"]:
                        return finish()
                    i += 1
                finish()
            return run_from(0)
        self._emit_event("continue_conversation", label, {}, form_name)
        finish()

    def _run_step(self, step: dict, form_name: str, cont: Callable[[bool], None]) -> None:
        """Calls cont(False) to halt the plan, cont(True) to go on."""
        stype = step.get("type")
        if stype == "run":
            if step.get("refType") == "mutation":
                args: dict = {}
                for mn in self.result.get("mutationStatements", []):
                    if mn["statementId"] == step["statementId"]:
                        if mn.get("argsAST") is not None:
                            a = evaluator.evaluate(mn["argsAST"], self._ctx)
                            if isinstance(a, dict):
                                args = a
                        break
                self.queries.fire_mutation(step["statementId"], args, None, cont)
                return
            self.queries.invalidate([step["statementId"]])
        elif stype == "continue_conversation":
            params: dict = {}
            if "context" in step:
                params["context"] = step["context"]
            self._emit_event("continue_conversation", step.get("message", ""), params, form_name)
        elif stype == "open_url":
            self._emit_event("open_url", "", {"url": step.get("url")}, form_name)
        elif stype == "custom_action":
            self._emit_event(step["name"], "", step.get("params", {}), form_name)
        elif stype == "set":
            if step.get("valueAST") is None:
                _log.warning("[openui] Set action for %s has no value, skipping", step.get("target"))
            else:
                self.store.set_value(step["target"], evaluator.evaluate(step["valueAST"], self._ctx))
                self.state_changed.emit(self.store.snapshot())
        elif stype == "reset":
            decls = self.result.get("stateDeclarations", {}) if self.result is not None else {}
            for target in step["targets"]:
                self.store.set_value(target, decls.get(target), True)
            self.state_changed.emit(self.store.snapshot())
        cont(True)
