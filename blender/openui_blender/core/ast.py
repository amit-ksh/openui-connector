"""AST and element-node helpers shared by the parser, evaluator and runtime."""
from __future__ import annotations

from typing import Any, Callable


class Sentinel:
    __slots__ = ("label",)

    def __init__(self, label: str) -> None:
        self.label = label

    def __repr__(self) -> str:  # pragma: no cover
        return f"<{self.label}>"


# Returned by validators for a value that cannot be used.
INVALID = Sentinel("invalid")
# Stands for JavaScript `undefined` (an absent value) where null is not the same.
UNDEFINED = Sentinel("undefined")
# Marks action steps created by real custom-action calls (data cannot pose as one).
OWN_STEP = Sentinel("own-step")

KINDS = frozenset({
    "Comp", "Ref", "StateRef", "RuntimeRef", "BinOp", "UnaryOp", "Ternary", "Member", "Index",
    "Assign", "Str", "Num", "Bool", "Null", "Arr", "Obj", "Ph",
})
RUNTIME_KINDS = frozenset({
    "StateRef", "RuntimeRef", "BinOp", "UnaryOp", "Ternary", "Member", "Index", "Assign",
})


def is_invalid(v: Any) -> bool:
    return v is INVALID


def is_undefined(v: Any) -> bool:
    return v is UNDEFINED


def is_ast(v: Any) -> bool:
    return isinstance(v, dict) and v.get("k") in KINDS


def is_runtime_expr(n: dict) -> bool:
    return n.get("k") in RUNTIME_KINDS


def is_element(v: Any) -> bool:
    if not isinstance(v, dict):
        return False
    return (v.get("type") == "element" and isinstance(v.get("typeName"), str)
            and isinstance(v.get("props"), dict) and isinstance(v.get("partial"), bool))


def is_action_plan(v: Any) -> bool:
    return isinstance(v, dict) and isinstance(v.get("steps"), list)


def is_reactive_assign(v: Any) -> bool:
    return isinstance(v, dict) and v.get("__reactive") == "assign"


def make_element(type_name: str, props: dict, partial: bool, dynamic: bool) -> dict:
    return {"type": "element", "typeName": type_name, "props": props,
            "partial": partial, "hasDynamicProps": dynamic}


def walk(node: dict, visit: Callable[[dict], Any]) -> None:
    """Visit every node (pre-order)."""
    visit(node)
    k = node.get("k")
    if k == "Comp":
        for a in node["args"]:
            walk(a, visit)
        if "mappedProps" in node:
            for v in list(node["mappedProps"].values()):
                walk(v, visit)
    elif k == "Arr":
        for e in node["els"]:
            walk(e, visit)
    elif k == "Obj":
        for e in node["entries"]:
            walk(e[1], visit)
    elif k == "BinOp":
        walk(node["left"], visit)
        walk(node["right"], visit)
    elif k == "UnaryOp":
        walk(node["operand"], visit)
    elif k == "Ternary":
        walk(node["cond"], visit)
        walk(node["then"], visit)
        walk(node["else"], visit)
    elif k == "Member":
        walk(node["obj"], visit)
    elif k == "Index":
        walk(node["obj"], visit)
        walk(node["index"], visit)
    elif k == "Assign":
        walk(node["value"], visit)


def to_literal_ast(value: Any) -> dict:
    if value is None:
        return {"k": "Null"}
    if isinstance(value, str):
        return {"k": "Str", "v": value}
    if isinstance(value, bool):
        return {"k": "Bool", "v": value}
    if isinstance(value, (int, float)):
        return {"k": "Num", "v": float(value)}
    if isinstance(value, list):
        return {"k": "Arr", "els": [to_literal_ast(v) for v in value]}
    if isinstance(value, dict):
        return {"k": "Obj", "entries": [[str(k), to_literal_ast(v)] for k, v in value.items()]}
    return {"k": "Null"}


def literal_value(node: dict) -> list | None:
    """Literal value of a literal-only AST, wrapped as [value]; None when not literal."""
    k = node.get("k")
    if k in ("Str", "Num", "Bool"):
        return [node["v"]]
    if k == "Null":
        return [None]
    if k == "Arr":
        out: list = []
        for e in node["els"]:
            lit = literal_value(e)
            if lit is None:
                return None
            out.append(lit[0])
        return [out]
    if k == "Obj":
        o: dict = {}
        for e in node["entries"]:
            lit = literal_value(e[1])
            if lit is None:
                return None
            o[e[0]] = lit[0]
        return [o]
    return None


def same(a: Any, b: Any) -> bool:
    """JavaScript === with identity for containers and sentinels."""
    from . import ecma
    return ecma.strict_equals(a, b)
