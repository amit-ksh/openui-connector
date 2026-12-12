"""Built-in functions, action steps and reserved call names (language.md 3.4, 6.3)."""
from __future__ import annotations

import math
from functools import cmp_to_key
from typing import Any, Callable

from . import ecma

# name -> (kind, param names, lazy)
CALLS: dict[str, tuple[str, tuple[str, ...], bool]] = {
    "Count": ("function", ("array",), False),
    "First": ("function", ("array",), False),
    "Last": ("function", ("array",), False),
    "Sum": ("function", ("numbers",), False),
    "Avg": ("function", ("numbers",), False),
    "Min": ("function", ("numbers",), False),
    "Max": ("function", ("numbers",), False),
    "Sort": ("function", ("array", "field", "direction"), False),
    "Filter": ("function", ("array", "field", "operator", "value"), False),
    "Round": ("function", ("number", "decimals"), False),
    "Abs": ("function", ("number",), False),
    "Floor": ("function", ("number",), False),
    "Ceil": ("function", ("number",), False),
    "Each": ("function", ("array", "varName", "template"), True),
    "Run": ("action", ("ref",), True),
    "ToAssistant": ("action", ("message", "context"), False),
    "OpenUrl": ("action", ("url",), False),
    "Set": ("action", ("variable", "value"), True),
    "Reset": ("action", ("variable",), True),
    "Action": ("action", ("steps",), True),
}

RESERVED = ("Query", "Mutation")

# Parser-level step names -> runtime step types.
STEP_TYPES = {
    "Run": "run", "ToAssistant": "continue_conversation", "OpenUrl": "open_url",
    "Set": "set", "Reset": "reset",
}

# Action $defs every library has (used to classify `$ref`s as data, not components).
ACTION_DEF_NAMES = ("ActionExpression", "OpenUrl", "ToAssistant")


def is_builtin(name: str) -> bool:
    return name in CALLS


def is_reserved(name: str) -> bool:
    return name in RESERVED


def is_builtin_function(name: str) -> bool:
    return name in CALLS and CALLS[name][0] == "function"


def is_step(name: str) -> bool:
    return name in CALLS and CALLS[name][0] == "action"


def builtin_call_defs() -> dict:
    """CallDef: {kind, params: [ParamDef], builtin, lazy}"""
    out: dict = {}
    for name, spec in CALLS.items():
        params = [{"name": p, "required": name == "Action"} for p in spec[1]]
        out[name] = {"kind": spec[0], "params": params, "builtin": True, "lazy": spec[2]}
    return out


def _resolve_field(obj: Any, path: str) -> Any:
    from . import evaluator
    if path == "" or obj is None:
        return None
    cur = obj
    for p in path.split("."):
        if cur is None:
            return None
        cur = evaluator.member_of(cur, p)
    return cur


def _is_numeric_value(v: Any) -> bool:
    if ecma.is_number(v):
        return True
    return isinstance(v, str) and v != "" and not math.isnan(ecma.string_to_number(v))


def _elementwise(value: Any, fn: Callable[[float], float]) -> Any:
    if isinstance(value, list):
        return [_elementwise(i, fn) for i in value]
    return fn(ecma.to_number(value))


def _sum(arr: list) -> float:
    s = 0.0
    for v in arr:
        s += ecma.to_number(v)
    return s


def _floor(x: float) -> float:
    return x if (math.isinf(x) or math.isnan(x)) else float(math.floor(x))


def _ceil(x: float) -> float:
    return x if (math.isinf(x) or math.isnan(x)) else float(math.ceil(x))


def _pow10(d: float) -> float:
    try:
        return 10.0 ** d
    except OverflowError:
        return math.inf
    except ZeroDivisionError:
        return math.inf


def _div(a: float, b: float) -> float:
    if b == 0.0:
        if a == 0.0 or math.isnan(a):
            return math.nan
        return math.inf if a > 0 else -math.inf
    return a / b


def call_function(name: str, args: dict) -> Any:
    """Runs a non-lazy built-in function on named, evaluated args."""
    if name == "Count":
        a = args.get("array")
        return float(len(a)) if isinstance(a, list) else 0.0
    if name == "First":
        a = args.get("array")
        return a[0] if isinstance(a, list) and len(a) > 0 else None
    if name == "Last":
        a = args.get("array")
        return a[-1] if isinstance(a, list) and len(a) > 0 else None
    if name == "Sum":
        a = args.get("numbers")
        return _sum(a) if isinstance(a, list) else 0.0
    if name == "Avg":
        a = args.get("numbers")
        return _sum(a) / len(a) if isinstance(a, list) and len(a) > 0 else 0.0
    if name in ("Min", "Max"):
        a = args.get("numbers")
        if not isinstance(a, list) or len(a) == 0:
            return 0.0
        acc = ecma.to_number(a[0])
        for v in a:
            x = ecma.to_number(v)
            acc = min(acc, x) if name == "Min" else max(acc, x)
        return acc
    if name == "Sort":
        return _sort(args)
    if name == "Filter":
        return _filter(args)
    if name == "Round":
        dv = args.get("decimals")
        d = ecma.to_number(dv) if dv is not None else 0.0
        factor = _pow10(d)
        return _elementwise(args.get("number"), lambda x: _div(ecma.math_round(x * factor), factor))
    if name == "Abs":
        return _elementwise(args.get("number"), lambda x: abs(x))
    if name == "Floor":
        return _elementwise(args.get("number"), _floor)
    if name == "Ceil":
        return _elementwise(args.get("number"), _ceil)
    return None


def _sort(args: dict) -> Any:
    arr = args.get("array")
    if not isinstance(arr, list):
        return arr
    f = "" if args.get("field") is None else ecma.to_js_string(args.get("field"))
    d = args.get("direction")
    desc = (ecma.to_js_string(d) if d is not None else "asc") == "desc"

    def cmp(x: Any, y: Any) -> int:
        av = _resolve_field(x, f) if f != "" else x
        bv = _resolve_field(y, f) if f != "" else y
        if _is_numeric_value(av) and _is_numeric_value(bv):
            c = ecma.to_number(av) - ecma.to_number(bv)
        else:
            sa = "" if av is None else ecma.to_js_string(av)
            sb = "" if bv is None else ecma.to_js_string(bv)
            c = float(ecma.locale_compare(sa, sb))
        if desc:
            c = -c
        return -1 if c < 0 else (1 if c > 0 else 0)

    return sorted(arr, key=cmp_to_key(cmp))  # sorted() is stable, like Array.prototype.sort


def _filter(args: dict) -> Any:
    arr = args.get("array")
    if not isinstance(arr, list):
        return []
    f = "" if args.get("field") is None else ecma.to_js_string(args.get("field"))
    o = "==" if args.get("operator") is None else ecma.to_js_string(args.get("operator"))
    value = args.get("value")
    out: list = []
    for item in arr:
        v = _resolve_field(item, f) if f != "" else item
        keep = False
        if o == "==":
            keep = ecma.loose_equals(v, value)
        elif o == "!=":
            keep = not ecma.loose_equals(v, value)
        elif o == ">":
            keep = ecma.to_number(v) > ecma.to_number(value)
        elif o == "<":
            keep = ecma.to_number(v) < ecma.to_number(value)
        elif o == ">=":
            keep = ecma.to_number(v) >= ecma.to_number(value)
        elif o == "<=":
            keep = ecma.to_number(v) <= ecma.to_number(value)
        elif o == "contains":
            sv = "" if v is None else ecma.to_js_string(v)
            sq = "" if value is None else ecma.to_js_string(value)
            keep = sq in sv
        if keep:
            out.append(item)
    return out
