"""Element tree -> OpenUI Lang source (language.md 9.2)."""
from __future__ import annotations

import json
import re
from typing import Any

from . import ast as oast
from . import ecma
from .library import Library

PRECEDENCE = {
    "||": 2, "&&": 3, "==": 4, "!=": 4, ">": 5, "<": 5, ">=": 5, "<=": 5,
    "+": 6, "-": 6, "*": 7, "/": 7, "%": 7,
}
_KEY_RE = re.compile(r"^[A-Za-z_$][\w$]*$", re.ASCII)


def _jstr(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)


def ast_to_source(node: dict, calls: dict) -> str:
    k = node.get("k")
    if k == "Str":
        return _jstr(node["v"])
    if k == "Num":
        return ecma.number_to_string(node["v"])
    if k == "Bool":
        return "true" if node["v"] else "false"
    if k == "Null":
        return "null"
    if k in ("Ph", "StateRef", "RuntimeRef", "Ref"):
        return node["n"]
    if k == "Arr":
        return "[" + ", ".join(ast_to_source(e, calls) for e in node["els"]) + "]"
    if k == "Obj":
        parts = []
        for e in node["entries"]:
            key = e[0]
            parts.append("%s: %s" % (key if _KEY_RE.search(key) else _jstr(key), ast_to_source(e[1], calls)))
        return "{" + ", ".join(parts) + "}"
    if k == "BinOp":
        prec = PRECEDENCE.get(node["op"], 0)
        return "%s %s %s" % (_operand(node["left"], prec, calls), node["op"], _operand(node["right"], prec + 1, calls))
    if k == "UnaryOp":
        return node["op"] + _operand(node["operand"], 8, calls)
    if k == "Ternary":
        return "%s ? %s : %s" % (_operand(node["cond"], 2, calls), _operand(node["then"], 2, calls),
                                 _operand(node["else"], 2, calls))
    if k == "Member":
        return "%s.%s" % (_operand(node["obj"], 9, calls), node["field"])
    if k == "Index":
        return "%s[%s]" % (_operand(node["obj"], 9, calls), ast_to_source(node["index"], calls))
    if k == "Assign":
        return "%s = %s" % (node["target"], ast_to_source(node["value"], calls))
    if k == "Comp":
        parts = [ast_to_source(a, calls) for a in node["args"]]
        prefix = "@" if node["name"] in calls and node["name"] != "Action" else ""
        return "%s%s(%s)" % (prefix, node["name"], ", ".join(parts))
    return "null"


def _operand(node: dict, min_prec: int, calls: dict) -> str:
    inner = ast_to_source(node, calls)
    prec = 10
    k = node.get("k")
    if k == "Ternary":
        prec = 1
    elif k == "BinOp":
        prec = PRECEDENCE.get(node["op"], 0)
    elif k == "UnaryOp":
        prec = 8
    return "(%s)" % inner if prec < min_prec else inner


class _Collector:
    def __init__(self) -> None:
        self.ids: dict[str, bool] = {}
        self.lines: list[list[str]] = []


def _value(v: Any, lib: Library, col: _Collector) -> str:
    if v is None:
        return "null"
    if isinstance(v, str):
        return _jstr(v)
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return ecma.number_to_string(float(v))
    if oast.is_element(v):
        if v.get("statementId") is not None:
            sid = v["statementId"]
            if sid not in col.ids:
                expr = _element_expr(v, lib, col)
                if sid not in col.ids:
                    col.ids[sid] = True
                    col.lines.append([sid, "%s = %s" % (sid, expr)])
            return sid
        return _element_expr(v, lib, col)
    if oast.is_ast(v):
        return ast_to_source(v, lib.call_defs)
    if isinstance(v, list):
        return "[" + ", ".join(_value(x, lib, col) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ", ".join("%s: %s" % (k, _value(x, lib, col)) for k, x in v.items()) + "}"
    return "null"


def _element_expr(el: dict, lib: Library, col: _Collector) -> str:
    name = el["typeName"]
    props = el["props"]
    if lib.has_component(name):
        params = lib.components[name]
        args = [_value(props.get(p["name"]), lib, col) for p in params]
        while args and args[-1] == "null":
            if params[len(args) - 1]["required"]:
                break
            args.pop()
        return "%s(%s)" % (name, ", ".join(args))
    return "%s(%s)" % (name, ", ".join(_value(v, lib, col) for v in props.values()))


def tree_to_source(root: dict, lib: Library, state_decls: dict | None = None) -> str:
    state_decls = state_decls or {}
    col = _Collector()
    root_expr = _element_expr(root, lib, col)
    root_id = root.get("statementId") if root.get("statementId") is not None else "root"
    lines = ["%s = %s" % (root_id, root_expr)]
    for entry in col.lines:
        if entry[0] != root_id:
            lines.append(entry[1])
    for name, val in state_decls.items():
        if val is not None:
            lines.append("%s = %s" % (name, _value(val, lib, col)))
    return "\n".join(lines)
