"""Reactive Query / Mutation manager (language.md 6.1, 6.2). Host-agnostic.

Port of lang-core runtime/queryManager.ts. Tools are callables
``fn(args: dict) -> value | ToolError | Pending`` held in ``tools`` (name ->
callable). A tool may return a plain value, a ``ToolError`` (or raise), or a
``Pending`` that the host settles later (async, any time, on the main
thread). ``tools is None`` means "no provider": nothing is fetched.

There is no asyncio: continuations run synchronously when the tool answers
synchronously, otherwise when the ``Pending`` settles.
"""
from __future__ import annotations

import json
from typing import Any, Callable

from . import ast as oast
from . import ecma, evaluator
from .signals import Signal


class ToolError:
    """A failed tool call. Return one from a tool callable (or raise any exception)."""

    def __init__(self, message: str = "", code: str = "tool-error") -> None:
        self.message = message
        self.code = code  # "tool-error" or "mcp-error"


class Pending:
    """A tool result the host settles later: ``resolve(value)`` or ``reject(message)``."""

    def __init__(self) -> None:
        self.done = False
        self.value: Any = None
        self._callbacks: list[Callable[[], None]] = []

    def add_done_callback(self, cb: Callable[[], None]) -> None:
        if self.done:
            cb()
        else:
            self._callbacks.append(cb)

    def _settle(self) -> None:
        cbs, self._callbacks = self._callbacks, []
        for cb in cbs:
            cb()

    def resolve(self, v: Any = None) -> None:
        if self.done:
            return
        self.done = True
        self.value = v
        self._settle()

    def reject(self, message: str) -> None:
        if self.done:
            return
        self.done = True
        self.value = ToolError(message)
        self._settle()


def _jstr(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)


def _stable(v: Any) -> str:
    if oast.is_undefined(v):
        return '"__undefined__"'
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return ecma.number_to_string(float(v))
    if isinstance(v, str):
        return _jstr(v)
    if isinstance(v, list):
        return "[" + ",".join(_stable(x) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ",".join(_jstr(str(k)) + ":" + _stable(v[k]) for k in sorted(v.keys())) + "}"
    return "null"


def build_cache_key(tool_name: str, args: Any, deps: Any) -> str:
    deps_key = "::" + _stable(deps) if deps is not None else ""
    return tool_name + "::" + _stable(args) + deps_key


class QueryManager:
    def __init__(self) -> None:
        # Emitted whenever a query result, loading flag, mutation result or error changes.
        self.changed = Signal()
        # name -> callable(args: dict) -> value | ToolError | Pending, or None for no provider.
        self.tools: dict[str, Callable[[dict], Any]] | None = None
        self._queries: dict[str, dict] = {}    # statementId -> entry
        self._mutations: dict[str, dict] = {}  # statementId -> {toolName, result, error}
        self._cache: dict[str, dict] = {}      # cacheKey -> {data, inFlight, failed}
        self._disposed = False
        self._generation = 0
        self._statements: list = []
        self._ctx: evaluator.Ctx | None = None
        self._extra_deps: Callable[[str], Any] | None = None
        self._nodes: dict[str, dict] = {}
        self._seen: dict[str, dict] = {}       # reader statementId -> {waitedId: data}

    # Query nodes

    def _to_node(self, st: dict) -> dict:
        ctx = self._ctx
        tool_name = ""
        if st.get("toolAST") is not None:
            t = evaluator.evaluate(st["toolAST"], ctx)
            tool_name = "" if t is None else ecma.to_js_string(t)
        deps: dict = {}
        for ref in st.get("deps", []):
            deps[ref] = ctx.state(ref)
        if self._extra_deps is not None:
            extra = self._extra_deps(tool_name)
            if isinstance(extra, dict):
                for k, v in extra.items():
                    deps[k] = v
        refresh = evaluator.evaluate(st["refreshAST"], ctx) if st.get("refreshAST") is not None else None
        return {
            "statementId": st["statementId"],
            "toolName": tool_name,
            "args": evaluator.evaluate(st["argsAST"], ctx) if st.get("argsAST") is not None else None,
            "defaults": evaluator.evaluate(st["defaultsAST"], ctx) if st.get("defaultsAST") is not None else None,
            "refreshInterval": float(refresh) if ecma.is_number(refresh) else 0.0,
            "deps": deps if deps else None,
            "complete": st.get("complete", True),
            "waitFor": st.get("waitFor", []),
        }

    def _build_node(self, st: dict) -> dict:
        reads = {ident: self._get_data(ident) for ident in st.get("waitFor", [])}
        node = self._to_node(st)
        self._seen[st["statementId"]] = reads
        self._nodes[st["statementId"]] = node
        return node

    def evaluate_statements(self, statements: list, context: evaluator.Ctx,
                            extra_deps: Callable[[str], Any] | None = None) -> None:
        """Run the program's query statements. `context` is read live on each evaluation."""
        if self._disposed:
            return
        self._statements = statements
        self._ctx = context
        self._extra_deps = extra_deps
        self._nodes.clear()
        self._seen.clear()
        nodes = [self._build_node(st) for st in statements]
        self._apply_nodes(nodes)
        self._reevaluate_readers()

    def _reevaluate_readers(self) -> None:
        """Re-evaluate readers whose waited-on result changed. Bounded so cycles end."""
        for _round in range(len(self._statements) + 1):
            if self._disposed or self._ctx is None:
                return
            stale: dict = {}
            for st in self._statements:
                for ident in st.get("waitFor", []):
                    seen = self._seen.get(st["statementId"], {})
                    if ident not in seen or not oast.same(self._get_data(ident), seen[ident]):
                        stale[st["statementId"]] = True
                        break
            if not stale:
                return
            nodes = [self._build_node(st) if st["statementId"] in stale else self._nodes[st["statementId"]]
                     for st in self._statements]
            self._apply_nodes(nodes)

    def _apply_nodes(self, nodes: list) -> None:
        if self._disposed:
            return
        active = {n["statementId"]: True for n in nodes}
        for sid in list(self._queries.keys()):
            if sid not in active:
                q = self._queries.pop(sid)
                self._cleanup_cache(q["cacheKey"])
                if q["prevCacheKey"] != "":
                    self._cleanup_cache(q["prevCacheKey"])
        for node in nodes:
            if not node["complete"]:
                continue
            cache_key = build_cache_key(node["toolName"], node["args"], node["deps"])
            sid = node["statementId"]
            if sid in self._queries:
                ex = self._queries[sid]
                if ex["cacheKey"] != cache_key:
                    ex["prevCacheKey"] = ex["cacheKey"]
                ex["toolName"] = node["toolName"]
                ex["args"] = node["args"]
                ex["defaults"] = node["defaults"]
                ex["cacheKey"] = cache_key
            else:
                self._queries[sid] = {
                    "toolName": node["toolName"], "args": node["args"], "defaults": node["defaults"],
                    "cacheKey": cache_key, "prevCacheKey": "", "loading": False, "everFetched": False,
                    "refreshInterval": 0.0, "elapsed": 0.0, "needsRefetch": False,
                    "waiting": False, "waitFor": [], "error": None,
                }
            q = self._queries[sid]
            q["waitFor"] = node["waitFor"]
            q["waiting"] = False
            for dep in node["waitFor"]:
                if oast.is_undefined(self._get_data(dep)):
                    q["waiting"] = True
                    break
            if q["waiting"]:
                continue
            entry = self._cache.get(cache_key)
            settled = entry is not None and (not oast.is_undefined(entry["data"]) or entry["failed"])
            if self.tools is not None and not settled and not (entry is not None and entry["inFlight"]):
                self._execute_fetch(cache_key, sid)
            q["refreshInterval"] = node["refreshInterval"]
        self.changed.emit()

    # Fetching

    def _call_tool(self, tool_name: str, args: dict, on_done: Callable[[dict], None]) -> None:
        """Calls a tool; reports {ok, data} or {ok: False, code, message, available}."""
        tmap = self.tools if isinstance(self.tools, dict) else {}
        fn = tmap.get(tool_name)
        if fn is None or not callable(fn):
            on_done({"ok": False, "code": "tool-not-found", "message": "", "available": list(tmap.keys())})
            return
        try:
            r = fn(args)
        except Exception as exc:  # a raising tool is a failed tool
            r = ToolError(str(exc))

        def finish() -> None:
            res = r.value if isinstance(r, Pending) else r
            if isinstance(res, ToolError):
                on_done({"ok": False, "code": res.code, "message": res.message, "available": []})
            else:
                on_done({"ok": True, "data": res})
        if isinstance(r, Pending):
            r.add_done_callback(finish)
        else:
            finish()

    def _execute_fetch(self, cache_key: str, sid: str) -> None:
        if self.tools is None:
            return
        q = self._queries.get(sid)
        if q is None:
            return
        tool_name = q["toolName"]
        args = q["args"]
        if cache_key in self._cache:
            entry = self._cache[cache_key]
            entry["inFlight"] = True
        else:
            entry = {"data": oast.UNDEFINED, "inFlight": True, "failed": False}
            self._cache[cache_key] = entry
        q["loading"] = True
        self.changed.emit()

        def landed(out: dict) -> None:
            if not self._disposed:
                current = self._queries.get(sid)
                if current is None or current["cacheKey"] != cache_key:
                    pass  # stale: the query was removed or its key changed; drop the result
                elif out["ok"]:
                    entry["data"] = out["data"]
                    entry["failed"] = False
                    current["everFetched"] = True
                    for other in self._queries.values():
                        if other["cacheKey"] == cache_key:
                            other["error"] = None
                    if current["prevCacheKey"] != "" and current["prevCacheKey"] != cache_key:
                        prev = current["prevCacheKey"]
                        current["prevCacheKey"] = ""
                        self._cleanup_cache(prev)
                else:
                    failure = self._failure("Query", tool_name, out)
                    for other_id, other in self._queries.items():
                        if other["cacheKey"] != cache_key:
                            continue
                        err = dict(failure)
                        err["source"] = "query"
                        err["statementId"] = other_id
                        other["error"] = err
                        entry["failed"] = True
            # finally
            entry["inFlight"] = False
            cur = self._queries.get(sid)
            if cur is not None and cur["cacheKey"] == cache_key:
                cur["loading"] = False
                self.changed.emit()
                if cur["needsRefetch"]:
                    cur["needsRefetch"] = False
                    self._execute_fetch(cur["cacheKey"], sid)
            else:
                self.changed.emit()
            self._reevaluate_readers()

        self._call_tool(tool_name, args if isinstance(args, dict) else {}, landed)

    def _failure(self, kind: str, tool_name: str, out: dict) -> dict:
        code = out["code"]
        e = {"component": kind, "toolName": tool_name, "code": code}
        if code == "tool-not-found":
            e["message"] = '%s tool "%s" not found' % (kind, tool_name)
            if out["available"]:
                e["hint"] = "Available tools: " + ", ".join(out["available"])
        elif code == "mcp-error":
            e["message"] = '%s "%s" returned an error: %s' % (kind, tool_name, out["message"])
        else:
            e["message"] = '%s "%s" failed: %s' % (kind, tool_name, out["message"])
        return e

    def _cleanup_cache(self, cache_key: str) -> None:
        for q in self._queries.values():
            if q["cacheKey"] == cache_key or q["prevCacheKey"] == cache_key:
                return
        self._cache.pop(cache_key, None)

    # Accessors

    def _get_data(self, sid: str) -> Any:
        """Fetched result, or the previous one while refetching; UNDEFINED before the first."""
        q = self._queries.get(sid)
        if q is None:
            return oast.UNDEFINED
        e = self._cache.get(q["cacheKey"])
        data = e["data"] if e is not None else oast.UNDEFINED
        if not oast.is_undefined(data) or q["prevCacheKey"] == "":
            return data
        pe = self._cache.get(q["prevCacheKey"])
        return pe["data"] if pe is not None else oast.UNDEFINED

    def has_query(self, sid: str) -> bool:
        return sid in self._queries

    def get_result(self, sid: str) -> Any:
        """The query result, or its defaults before the first fetch; None for unknown ids."""
        if sid not in self._queries:
            return None
        data = self._get_data(sid)
        return self._queries[sid]["defaults"] if oast.is_undefined(data) else data

    def get_call(self, sid: str) -> dict | None:
        """{toolName, args} the query was last evaluated with, or None."""
        q = self._queries.get(sid)
        return None if q is None else {"toolName": q["toolName"], "args": q["args"]}

    def is_loading(self, sid: str) -> bool:
        return self._is_pending(sid, {})

    def is_any_loading(self) -> bool:
        return any(q["loading"] for q in self._queries.values())

    def _is_pending(self, sid: str, seen: dict) -> bool:
        q = self._queries.get(sid)
        if q is None or sid in seen:
            return False
        seen[sid] = True
        if q["loading"]:
            return True
        if q["waiting"]:
            for dep in q["waitFor"]:
                if self._is_pending(dep, seen):
                    return True
        return False

    def get_errors(self) -> list:
        """Errors of every failed query and mutation, in OpenUIError shape."""
        out: list = []
        for q in self._queries.values():
            if q["error"] is not None:
                out.append(q["error"])
        for m in self._mutations.values():
            if m["error"] is not None:
                out.append(m["error"])
        return out

    def invalidate(self, ids: list | None = None) -> None:
        """Refetch the given queries (all when empty). A query in flight refetches after it lands."""
        if self._disposed or self.tools is None:
            return
        ids = ids or []
        targets = list(self._queries.keys()) if not ids else [i for i in ids if i in self._queries]
        for sid in targets:
            q = self._queries.get(sid)
            if q is None or q["waiting"]:
                continue
            entry = self._cache.get(q["cacheKey"])
            if entry is not None and entry["inFlight"]:
                q["needsRefetch"] = True
            else:
                self._execute_fetch(q["cacheKey"], sid)

    def tick(self, delta: float) -> None:
        """Advance auto-refresh timers (`refreshInterval` seconds). The host calls this periodically."""
        if self._disposed or self.tools is None:
            return
        for sid in list(self._queries.keys()):
            q = self._queries.get(sid)
            if q is None or q["refreshInterval"] <= 0.0 or q["waiting"]:
                continue
            q["elapsed"] += delta
            if q["elapsed"] >= q["refreshInterval"]:
                q["elapsed"] = 0.0
                entry = self._cache.get(q["cacheKey"])
                if entry is None or not entry["inFlight"]:
                    self._execute_fetch(q["cacheKey"], sid)

    # Mutations

    def register_mutations(self, nodes: list) -> None:
        """nodes: [{statementId, toolName}]"""
        active = {n["statementId"]: True for n in nodes}
        for sid in list(self._mutations.keys()):
            if sid not in active:
                del self._mutations[sid]
        for n in nodes:
            sid = n["statementId"]
            if sid in self._mutations:
                m = self._mutations[sid]
                if m["toolName"] != n["toolName"]:
                    m["toolName"] = n["toolName"]
                    m["result"] = _result("idle")
                    m["error"] = None
            else:
                self._mutations[sid] = {"toolName": n["toolName"], "result": _result("idle"), "error": None}
        self.changed.emit()

    def fire_mutation(self, sid: str, args: dict, refresh_ids: list | None = None,
                      on_done: Callable[[bool], None] | None = None) -> None:
        """Fire a mutation. `on_done(success)` runs when it settles (synchronously for
        synchronous tools); it receives False when the mutation could not run."""
        def done(ok: bool) -> None:
            if on_done is not None:
                on_done(ok)
        if self._disposed or self.tools is None:
            return done(False)
        m = self._mutations.get(sid)
        if m is None:
            return done(False)
        if m["result"]["status"] == "loading":
            return done(False)  # no double submit
        gen = self._generation
        m["result"] = _result("loading")
        self.changed.emit()

        def landed(out: dict) -> None:
            if self._disposed or gen != self._generation:
                return done(False)
            success = out["ok"]
            if success:
                m["result"] = _result("success", out["data"])
                m["error"] = None
            else:
                text = out["message"] if out["code"] != "tool-not-found" else '[openui] No handler for tool "%s"' % m["toolName"]
                m["result"] = _result("error", None, text)
                err = self._failure("Mutation", m["toolName"], out)
                err["source"] = "mutation"
                err["statementId"] = sid
                m["error"] = err
            self.changed.emit()
            if success and refresh_ids:
                self.invalidate(refresh_ids)
            done(success)

        self._call_tool(m["toolName"], args, landed)

    def get_mutation_result(self, sid: str) -> dict | None:
        m = self._mutations.get(sid)
        return None if m is None else m["result"]

    # Lifecycle

    def activate(self) -> None:
        self._disposed = False

    def dispose(self) -> None:
        self._disposed = True
        self._generation += 1
        for q in self._queries.values():
            q["refreshInterval"] = 0.0
            q["loading"] = False
            q["needsRefetch"] = False
        self._mutations.clear()
        self._ctx = None
        self._extra_deps = None


def _result(status: str, data: Any = None, error: Any = None) -> dict:
    return {"status": status, "data": data, "error": error}
