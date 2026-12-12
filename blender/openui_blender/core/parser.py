"""OpenUI Lang parser: batch (`Parser.parse`) and streaming (`Parser.stream()`).

A ParseResult is a dict:
  root: element node or None
  rootExpression: AST (only when the entry is a runtime expression like a ternary)
  meta: {incomplete, unresolved, orphaned, statementCount, errors}
  stateDeclarations: {"$name": default}
  queryStatements: [{statementId, toolAST, argsAST, defaultsAST, refreshAST, deps, waitFor}]
  mutationStatements: [{statementId, toolAST, argsAST}]
  statements: {name: AST} (as parsed, for tooling)
"""
from __future__ import annotations

import re
from typing import Any

from . import ast as oast
from . import builtins, evaluator, expr_parser, lexer, materialize, source, validation
from .lexer import T
from .library import Library
from .validation import Ctx

_TAIL_RE = re.compile(r"\$\w+$", re.ASCII)


def empty_result(incomplete: bool = True) -> dict:
    return {
        "root": None,
        "meta": {"incomplete": incomplete, "unresolved": [], "orphaned": [], "statementCount": 0, "errors": []},
        "stateDeclarations": {},
        "queryStatements": [],
        "mutationStatements": [],
        "statements": {},
    }


def collect_state_refs(node: Any) -> list:
    if not oast.is_ast(node):
        return []
    refs: dict = {}

    def visit(cur: dict) -> None:
        if cur.get("k") == "StateRef":
            refs[cur["n"]] = True
    oast.walk(node, visit)
    return list(refs.keys())


def _collect_query_reads(nodes: list) -> list:
    reads: dict = {}

    def visit(cur: dict) -> None:
        if cur.get("k") == "RuntimeRef" and cur.get("refType") == "query":
            reads[cur["n"]] = True
    for node in nodes:
        if not oast.is_ast(node):
            continue
        oast.walk(node, visit)
    return list(reads.keys())


def _find_query_cycles(queries: list) -> list:
    order: dict = {}
    reads: dict = {}
    for i, q in enumerate(queries):
        order[q["statementId"]] = i
        reads[q["statementId"]] = q.get("waitFor", [])
    done: dict = {}
    path: list = []
    cycles: list = []

    def visit(ident: str) -> None:
        path.append(ident)
        for dep in reads[ident]:
            if dep in path:
                at = path.index(dep)
                cyc = path[at:]
                cyc.sort(key=lambda a: order[a])
                cycles.append(cyc)
            elif dep in reads and dep not in done:
                visit(dep)
        path.pop()
        done[ident] = True
    for q in queries:
        if q["statementId"] not in done:
            visit(q["statementId"])
    return cycles


def _only_builtin_functions(node: dict) -> bool:
    ok = [True]

    def visit(cur: dict) -> None:
        if cur.get("k") == "Comp" and not builtins.is_builtin_function(cur["name"]):
            ok[0] = False
    oast.walk(node, visit)
    return ok[0]


def _state_default(value: Any, declared: dict) -> Any:
    if oast.is_ast(value):
        if not _only_builtin_functions(value):
            return None
        ectx = evaluator.Ctx()
        ectx.get_state = lambda name: declared.get(name)
        ectx.resolve_ref_fn = lambda _name: None
        return evaluator.evaluate(value, ectx)
    if isinstance(value, list):
        return [_state_default(i, declared) for i in value]
    if isinstance(value, dict) and not oast.is_element(value):
        return {k: _state_default(v, declared) for k, v in value.items()}
    return value


def classify(raw: dict, expr: dict) -> dict:
    """Classify a raw statement: {kind, id, expr}."""
    if expr.get("k") == "Comp" and expr["name"] == "Query":
        return {"kind": "query", "id": raw["id"], "expr": expr}
    if expr.get("k") == "Comp" and expr["name"] == "Mutation":
        return {"kind": "mutation", "id": raw["id"], "expr": expr}
    if raw["id_t"] == T.STATEVAR:
        return {"kind": "state", "id": raw["id"], "expr": expr}
    return {"kind": "value", "id": raw["id"], "expr": expr}


def _is_component_call(node: Any) -> bool:
    return (isinstance(node, dict) and node.get("k") == "Comp" and not node.get("fn", False)
            and not builtins.is_builtin(node["name"]) and not builtins.is_reserved(node["name"]))


class Parser:
    def __init__(self, library: Library | None = None) -> None:
        self.lib = library

    def _pick_entry(self, stmt_map: dict) -> dict | None:
        if "root" in stmt_map:
            return {"id": "root", "fallback": False}
        for ident, s in stmt_map.items():
            if (s["kind"] == "value" and _is_component_call(s["expr"]) and self.lib is not None
                    and s["expr"]["name"] == self.lib.root_name):
                return {"id": ident, "fallback": True}
        return None

    def _resolves_to_component_call(self, node: Any, syms: dict) -> bool:
        seen: dict = {}
        while isinstance(node, dict) and node.get("k") == "Ref" and node["n"] not in seen:
            seen[node["n"]] = True
            node = syms.get(node["n"])
        return _is_component_call(node)

    def _contains_component(self, node: dict) -> bool:
        found = [False]

        def visit(cur: dict) -> None:
            if _is_component_call(cur):
                found[0] = True
        oast.walk(node, visit)
        return found[0]

    def _extract_statements(self, stmts: list, ctx: Ctx, partial_ref: dict | None) -> dict:
        state_decls: dict = {}
        queries: list = []
        mutations: list = []
        for stmt in stmts:
            kind = stmt["kind"]
            if kind == "state":
                state_decls[stmt["id"]] = _state_default(materialize.materialize_value(stmt["expr"], ctx), state_decls)
            elif kind in ("query", "mutation"):
                prev = ctx.current_statement_id
                ctx.current_statement_id = stmt["id"]
                args = [materialize.materialize_expr(a, ctx) for a in stmt["expr"]["args"]]
                ctx.current_statement_id = prev
                a0 = args[0] if len(args) > 0 else None
                a1 = args[1] if len(args) > 1 else None
                if kind == "query":
                    q = {
                        "statementId": stmt["id"],
                        "toolAST": a0,
                        "argsAST": a1,
                        "defaultsAST": args[2] if len(args) > 2 else None,
                        "refreshAST": args[3] if len(args) > 3 else None,
                        "complete": True,
                    }
                    deps = collect_state_refs(a1)
                    if deps:
                        q["deps"] = deps
                    wait = _collect_query_reads([a0, a1])
                    if wait:
                        q["waitFor"] = wait
                    queries.append(q)
                else:
                    mutations.append({"statementId": stmt["id"], "toolAST": a0, "argsAST": a1})
        for cycle in _find_query_cycles(queries):
            prev = ctx.current_statement_id
            ctx.current_statement_id = cycle[0]
            validation.push_issue(ctx, "Query", "", {"code": "query-cycle", "cycle": cycle})
            ctx.current_statement_id = prev
        for stmt in stmts:
            nodes: list = []
            if stmt["kind"] in ("state", "value"):
                nodes = [stmt["expr"]]
            elif stmt["kind"] in ("query", "mutation"):
                nodes = stmt["expr"]["args"]
            for node in nodes:
                for dep in collect_state_refs(node):
                    if (partial_ref is not None and dep == partial_ref["name"]
                            and any(x is stmt for x in partial_ref["stmts"])):
                        continue
                    if dep not in state_decls:
                        state_decls[dep] = None
        return {"state": state_decls, "queries": queries, "mutations": mutations}

    def _stamp_component_ids(self, ident: str, expr: dict) -> None:
        if "__stamped" in expr:
            return
        expr["__stamped"] = True
        n = [0]

        def visit(node: dict) -> None:
            if _is_component_call(node):
                if node is expr:
                    node["componentId"] = ident
                else:
                    node["componentId"] = "%s.%d" % (ident, n[0])
                    n[0] += 1
        oast.walk(expr, visit)

    def build_result(self, stmt_map: dict, incomplete: bool, count: int, partial_ref: dict | None = None) -> dict:
        entry = self._pick_entry(stmt_map)
        syms: dict = {}
        for ident, st in stmt_map.items():
            expr = st["expr"]
            syms[ident] = expr
            self._stamp_component_ids(ident, expr)
        unreached: dict = {}
        for ident, st in stmt_map.items():
            if entry is not None and ident == entry["id"]:
                continue
            if st["kind"] in ("state", "query", "mutation"):
                continue
            unreached[ident] = True
        ctx = Ctx()
        ctx.syms = syms
        ctx.lib = self.lib
        ctx.partial = incomplete
        ctx.current_statement_id = entry["id"] if entry is not None else None
        ctx.unreached = unreached
        root = None
        root_expression = None
        if entry is not None:
            m = materialize.materialize_value(syms[entry["id"]], ctx)
            if oast.is_element(m):
                root = materialize.with_statement_id(m, entry["id"])
            elif oast.is_ast(m) and self._contains_component(m):
                root_expression = m
        ex = self._extract_statements(list(stmt_map.values()), ctx, partial_ref)
        ctx.current_statement_id = entry["id"] if entry is not None else None
        component = self.lib.root_name if self.lib is not None else ""
        if entry is None:
            validation.push_issue(ctx, component, "", {"code": "no-root", "reason": "missing"})
        elif root is None and root_expression is None and not self._resolves_to_component_call(syms[entry["id"]], syms):
            validation.push_issue(ctx, component, "", {"code": "no-root", "reason": "not-component"})
        elif entry["fallback"]:
            validation.push_issue(ctx, component, "", {"code": "no-root",
                                                       "reason": "fallback" if root is not None else "missing"})
        result = {
            "root": root,
            "meta": {
                "incomplete": incomplete,
                "unresolved": ctx.unres,
                "orphaned": list(unreached.keys()) if entry is not None else [],
                "statementCount": count,
                "errors": ctx.errors,
            },
            "stateDeclarations": ex["state"],
            "queryStatements": ex["queries"],
            "mutationStatements": ex["mutations"],
            "statements": syms,
        }
        if root_expression is not None:
            result["rootExpression"] = root_expression
        return result

    def parse(self, input_text: str) -> dict:
        """Parse a complete program."""
        trimmed = source.preprocess(input_text)
        if trimmed == "":
            return empty_result()
        closed = source.auto_close(trimmed)
        raws = source.split(lexer.tokenize(closed["text"]))
        if not raws:
            return empty_result(closed["incomplete"])
        stmt_map: dict = {}
        for r in raws:
            expr = expr_parser.parse(r["tokens"])
            stmt_map[r["id"]] = classify(r, expr)
        return self.build_result(stmt_map, closed["incomplete"], len(stmt_map))

    def stream(self) -> "Stream":
        return Stream(self)


class Stream:
    """Streaming parser (language.md 4). push() returns a valid result after every chunk."""

    def __init__(self, p: Parser) -> None:
        self._p = p
        self._buf = ""
        self._cleaned = ""
        self._completed_end = 0
        self._completed: dict = {}  # id -> statement (ordered)
        self._completed_count = 0

    def push(self, chunk: str, complete: bool = False) -> dict:
        self._buf += chunk
        return self.result(complete)

    def set_text(self, full: str, complete: bool = False) -> dict:
        if len(full) < len(self._buf) or not full.startswith(self._buf):
            self.reset()
        delta = full[len(self._buf):]
        if delta != "":
            self._buf += delta
        return self.result(complete)

    def reset(self) -> None:
        self._buf = ""
        self._cleaned = ""
        self._completed_end = 0
        self._completed.clear()
        self._completed_count = 0

    def text(self) -> str:
        return self._buf

    def _add_stmt(self, text_in: str) -> None:
        t = source.js_trim(text_in)
        if t == "":
            return
        for r in source.split(lexer.tokenize(t)):
            expr = expr_parser.parse(r["tokens"])
            self._completed[r["id"]] = classify(r, expr)
            self._completed_count += 1

    def _refresh_cleaned(self) -> None:
        nxt = source.preprocess(self._buf)
        if not nxt.startswith(self._cleaned[:self._completed_end]):
            self._completed_end = 0
            self._completed.clear()
            self._completed_count = 0
        self._cleaned = nxt

    def _scan_new_completed(self) -> int:
        depth = 0
        ternary = 0
        in_str = ""
        esc = False
        cleaned = self._cleaned
        stmt_start = self._completed_end
        n = len(cleaned)
        i = self._completed_end
        while i < n:
            c = cleaned[i]
            if esc:
                esc = False
                i += 1
                continue
            if c == "\\" and in_str != "":
                esc = True
                i += 1
                continue
            if in_str != "":
                if c == in_str:
                    in_str = ""
                i += 1
                continue
            if c == '"' or c == "'":
                in_str = c
                i += 1
                continue
            if c in "([{":
                depth += 1
            elif c in ")]}":
                depth = max(0, depth - 1)
            elif c == "?" and depth == 0:
                ternary += 1
            elif c == ":" and depth == 0 and ternary > 0:
                ternary -= 1
            elif c == "\n" and depth <= 0 and ternary <= 0:
                peek = i + 1
                while peek < n and cleaned[peek] in " \t\r\n":
                    peek += 1
                if peek < n and (cleaned[peek] == "?" or (cleaned[peek] == ":" and ternary > 0)):
                    i += 1
                    continue
                t = source.js_trim(cleaned[stmt_start:i])
                if t != "":
                    self._add_stmt(t)
                stmt_start = i + 1
                self._completed_end = i + 1
            i += 1
        return stmt_start

    def result(self, complete: bool = False) -> dict:
        self._refresh_cleaned()
        pending_start = self._scan_new_completed()
        pending = source.js_trim(self._cleaned[pending_start:])
        if pending == "":
            if self._completed_count == 0:
                return empty_result()
            return self._p.build_result(dict(self._completed), False, self._completed_count)
        closed = source.auto_close(pending)
        raws = source.split(lexer.tokenize(closed["text"]))
        if not raws:
            if self._completed_count == 0:
                return empty_result(closed["incomplete"])
            return self._p.build_result(dict(self._completed), closed["incomplete"], self._completed_count)
        all_stmts = dict(self._completed)
        pending_stmts: list = []
        for r in raws:
            if r["id"] in self._completed and closed["incomplete"]:
                continue
            expr = expr_parser.parse(r["tokens"])
            stmt = classify(r, expr)
            all_stmts[r["id"]] = stmt
            pending_stmts.append(stmt)
        partial_ref = None
        if not complete:
            m = _TAIL_RE.search(self._buf)
            if m is not None:
                tail = m.group(0)
                if pending.endswith(tail):
                    before = pending[:len(pending) - len(tail)]
                    again = re.compile(re.escape(tail) + r"(?!\w)", re.ASCII)
                    if again.search(before) is None:
                        partial_ref = {"name": tail, "stmts": pending_stmts}
        return self._p.build_result(all_stmts, closed["incomplete"], self._completed_count + len(raws), partial_ref)
