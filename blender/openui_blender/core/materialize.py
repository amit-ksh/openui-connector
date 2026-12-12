"""Schema-aware lowering of statement ASTs (references resolved, positional
args mapped to named props, props validated). Literal values become plain
data, components become element nodes, runtime expressions stay as AST."""
from __future__ import annotations

from typing import Any

from . import ast as oast
from . import builtins, validation
from .validation import Ctx


def contains_dynamic(v: Any) -> bool:
    if not isinstance(v, (dict, list)):
        return False
    if oast.is_ast(v):
        return True
    if isinstance(v, list):
        return any(contains_dynamic(x) for x in v)
    if oast.is_element(v):
        if "hasDynamicProps" in v:
            return v["hasDynamicProps"]
        return any(contains_dynamic(x) for x in v["props"].values())
    if isinstance(v.get("steps"), list):
        return True
    return any(contains_dynamic(x) for x in v.values())


def with_statement_id(el: dict, ident: str) -> dict:
    if "statementId" not in el or el["statementId"] == ident:
        el["statementId"] = ident
        return el
    copy = dict(el)
    copy["statementId"] = ident
    return copy


def resolve_ref(name: str, ctx: Ctx, mode: str) -> Any:
    if name in ctx.visited or name not in ctx.syms:
        ctx.unres.append(name)
        return {"k": "Ph", "n": name} if mode == "expr" else None
    target = ctx.syms[name]
    if ctx.unreached is not None:
        ctx.unreached.pop(name, None)
    if target.get("k") == "Comp" and builtins.is_reserved(target["name"]):
        return {"k": "RuntimeRef", "n": name, "refType": "mutation" if target["name"] == "Mutation" else "query"}
    key = mode + ":" + name
    if key in ctx.memo:
        return ctx.memo[key]
    ctx.visited[name] = True
    prev = ctx.current_statement_id
    ctx.current_statement_id = name
    before = len(ctx.unres)
    if mode == "value":
        value = materialize_value(target, ctx)
        if oast.is_element(value):
            value = with_statement_id(value, name)
    else:
        value = materialize_expr(target, ctx)
    if len(ctx.unres) == before:
        ctx.memo[key] = value
    ctx.current_statement_id = prev
    ctx.visited.pop(name, None)
    return value


def is_runtime_call(name: str, ctx: Ctx) -> bool:
    return name in _call_defs(ctx) or builtins.is_reserved(name)


def _call_defs(ctx: Ctx) -> dict:
    if ctx.lib is not None:
        return ctx.lib.call_defs
    return builtins.builtin_call_defs()


def name_args(args: list, params: list) -> dict:
    named: dict = {}
    for i in range(min(len(params), len(args))):
        named[params[i]["name"]] = args[i]
    return named


def map_call_args(name: str, args: list, cdef: dict, ctx: Ctx) -> dict | None:
    """Check a library call's literal args. Returns the named args or None when invalid."""
    params = cdef["params"]
    if len(args) > len(params):
        validation.push_issue(ctx, name, "", {"code": "excess-args", "declared": len(params), "got": len(args)})
    mapped = name_args(args, params)
    invalid = False
    errors_before = len(ctx.errors)
    for p in params:
        has_arg = p["name"] in mapped
        lit = oast.literal_value(mapped[p["name"]]) if has_arg else [None]
        if lit is None:
            continue
        if lit[0] is None:
            if not p["required"] or p["has_default"]:
                continue
            validation.push_issue(ctx, name, "/" + p["name"], {
                "code": "null-required" if has_arg else "missing-required",
                "signature": validation.params_signature(name, params),
            })
            invalid = True
            continue
        nxt = validation.validate_value(lit[0], p["schema"], name, "/" + p["name"], ctx)
        if oast.is_invalid(nxt):
            nxt = validation.resolve_invalid(p["required"], p["has_default"], p["default"])
        if oast.is_invalid(nxt):
            invalid = True
        elif oast.is_undefined(nxt):
            mapped.pop(p["name"], None)
        elif not oast.same(nxt, lit[0]):
            mapped[p["name"]] = oast.to_literal_ast(nxt)
    if cdef["kind"] == "action" and len(ctx.errors) > errors_before:
        invalid = True
    return None if invalid else mapped


def _materialize_call(node: dict, ctx: Ctx, scoped: dict) -> dict:
    args = [_expr(a, ctx, scoped) for a in node["args"]]
    cdef = _call_defs(ctx).get(node["name"])
    copy = dict(node)
    copy["args"] = args
    if cdef is None or cdef["lazy"]:
        return copy
    mapped = name_args(args, cdef["params"]) if cdef["builtin"] else map_call_args(node["name"], args, cdef, ctx)
    if mapped is not None:
        copy["mappedProps"] = mapped
        return copy
    if cdef["kind"] == "action":
        return {"k": "Comp", "name": "Action", "args": [{"k": "Arr", "els": []}]}
    return {"k": "Null"}


def _materialize_lazy(node: dict, ctx: Ctx, scoped: dict) -> dict | None:
    cdef = _call_defs(ctx).get(node["name"])
    if cdef is None or cdef["kind"] != "function" or not cdef["lazy"] or len(node["args"]) < 3:
        return None
    var_arg = node["args"][1]
    var_name = None
    if var_arg.get("k") == "Ref":
        var_name = var_arg["n"]
    elif var_arg.get("k") == "Str":
        var_name = var_arg["v"]
    if var_name is None or var_name == "":
        return None
    nxt = dict(scoped)
    nxt[var_name] = True
    args = []
    for i, a in enumerate(node["args"]):
        args.append(a if i == 1 else _expr(a, ctx, nxt))
    copy = dict(node)
    copy["args"] = args
    return copy


def _expr(node: dict, ctx: Ctx, scoped: dict) -> dict:
    k = node.get("k")
    if k == "Ref":
        return node if node["n"] in scoped else resolve_ref(node["n"], ctx, "expr")
    if k == "Ph":
        return node
    if k == "Comp":
        name = node["name"]
        if node.get("fn", False) and not is_runtime_call(name, ctx):
            validation.push_issue(ctx, name, "", {"code": "unknown-function"})
            return {"k": "Null"}
        lazy = _materialize_lazy(node, ctx, scoped)
        if lazy is not None:
            return lazy
        if is_runtime_call(name, ctx):
            return _materialize_call(node, ctx, scoped)
        rec = [_expr(a, ctx, scoped) for a in node["args"]]
        copy = dict(node)
        copy["args"] = rec
        if ctx.lib is not None and ctx.lib.has_component(name):
            copy["mappedProps"] = name_args(rec, ctx.lib.components[name])
            return copy
        validation.push_issue(ctx, name, "", {"code": "unknown-component", "available": _available(ctx)})
        return copy
    if k == "Arr":
        return {"k": "Arr", "els": [_expr(e, ctx, scoped) for e in node["els"]]}
    if k == "Obj":
        return {"k": "Obj", "entries": [[e[0], _expr(e[1], ctx, scoped)] for e in node["entries"]]}
    if k == "BinOp":
        return {"k": "BinOp", "op": node["op"], "left": _expr(node["left"], ctx, scoped),
                "right": _expr(node["right"], ctx, scoped)}
    if k == "UnaryOp":
        return {"k": "UnaryOp", "op": node["op"], "operand": _expr(node["operand"], ctx, scoped)}
    if k == "Ternary":
        return {"k": "Ternary", "cond": _expr(node["cond"], ctx, scoped), "then": _expr(node["then"], ctx, scoped),
                "else": _expr(node["else"], ctx, scoped)}
    if k == "Member":
        return {"k": "Member", "obj": _expr(node["obj"], ctx, scoped), "field": node["field"]}
    if k == "Index":
        return {"k": "Index", "obj": _expr(node["obj"], ctx, scoped), "index": _expr(node["index"], ctx, scoped)}
    if k == "Assign":
        return {"k": "Assign", "target": node["target"], "value": _expr(node["value"], ctx, scoped)}
    return node


def _available(ctx: Ctx) -> list:
    return list(ctx.lib.components.keys()) if ctx.lib is not None else []


def materialize_expr(node: dict, ctx: Ctx) -> dict:
    return _expr(node, ctx, {})


def materialize_value(node: dict, ctx: Ctx) -> Any:
    k = node.get("k")
    if k == "Ref":
        return resolve_ref(node["n"], ctx, "value")
    if k in ("Str", "Num", "Bool"):
        return node["v"]
    if k in ("Null", "Ph"):
        return None
    if k == "Arr":
        items: list = []
        for e in node["els"]:
            if e.get("k") == "Ph":
                continue
            v = materialize_value(e, ctx)
            if v is None and e.get("k") in ("Comp", "Ref"):
                continue
            items.append(v)
        return items
    if k == "Obj":
        o: dict = {}
        for e in node["entries"]:
            o[e[0]] = materialize_value(e[1], ctx)
        return o
    if k == "Comp":
        return _materialize_component(node, ctx)
    if oast.is_runtime_expr(node):
        return materialize_expr(node, ctx)
    return node


def _materialize_component(node: dict, ctx: Ctx) -> Any:
    name = node["name"]
    args = node["args"]
    if node.get("fn", False) and not is_runtime_call(name, ctx):
        validation.push_issue(ctx, name, "", {"code": "unknown-function"})
        return None
    if builtins.is_reserved(name):
        validation.push_issue(ctx, name, "", {"code": "inline-reserved"})
        return None
    if is_runtime_call(name, ctx):
        lazy = _materialize_lazy(node, ctx, {})
        if lazy is not None:
            return lazy
        return _materialize_call(node, ctx, {})
    if ctx.lib is None or not ctx.lib.has_component(name):
        validation.push_issue(ctx, name, "", {"code": "unknown-component", "available": _available(ctx)})
        return None
    params = ctx.lib.components[name]
    props: dict = {}
    drop = False
    for i in range(min(len(params), len(args))):
        p = params[i]
        value = materialize_value(args[i], ctx)
        props[p["name"]] = value
        if p["schema"] is None:
            continue
        nxt = validation.validate_value(value, p["schema"], name, "/" + p["name"], ctx)
        if oast.is_invalid(nxt):
            nxt = validation.resolve_invalid(p["required"], p["has_default"], p["default"])
            if oast.is_invalid(nxt):
                drop = True
            elif oast.is_undefined(nxt):
                props.pop(p["name"], None)
        if not oast.is_invalid(nxt) and not oast.is_undefined(nxt):
            props[p["name"]] = nxt
    if len(args) > len(params):
        validation.push_issue(ctx, name, "", {"code": "excess-args", "declared": len(params), "got": len(args)})
    still_invalid = []
    for p in params:
        if p["required"] and (p["name"] not in props or props[p["name"]] is None):
            if p["has_default"]:
                props[p["name"]] = p["default"]
            else:
                still_invalid.append(p)
    if still_invalid:
        for p in still_invalid:
            validation.push_issue(ctx, name, "/" + p["name"], {
                "code": "null-required" if p["name"] in props else "missing-required",
                "signature": validation.params_signature(name, params),
            })
        return None
    if drop:
        return None
    dynamic = any(contains_dynamic(v) for v in props.values())
    el = oast.make_element(name, props, ctx.partial, dynamic)
    if "componentId" in node:
        el["componentId"] = node["componentId"]
    return el
