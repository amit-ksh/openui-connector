"""Schema validation of materialized props and call args (language.md 8).

Mirrors the reference lang-core validator: report every violation, then at
each edge use the schema default, drop an optional value, or invalidate.
"""
from __future__ import annotations

import json
from typing import Any

from . import ast as oast
from . import ecma
from .library import Library

SCALAR_TYPEOFS = ("string", "number", "boolean")


class Ctx:
    """Materialization context."""

    def __init__(self) -> None:
        self.syms: dict[str, dict] = {}          # name -> AST
        self.lib: Library | None = None
        self.errors: list[dict] = []
        self.unres: list[str] = []
        self.visited: dict[str, bool] = {}
        self.partial: bool = False
        self.current_statement_id: Any = None
        self.unreached: dict[str, bool] | None = None  # dict used as an ordered set, or None
        self.memo: dict[str, Any] = {}


def js_typeof(v: Any) -> str:
    if isinstance(v, str):
        return "string"
    if isinstance(v, bool):
        return "boolean"
    if isinstance(v, (int, float)):
        return "number"
    return "object"


def js_type(v: Any) -> str:
    return "array" if isinstance(v, list) else js_typeof(v)


def _json(v: Any) -> str:
    if ecma.is_number(v):
        return ecma.number_to_string(float(v))
    return json.dumps(v, ensure_ascii=False, separators=(",", ":"))


def ref_name(s: dict) -> str | None:
    r = s.get("$ref")
    if isinstance(r, str):
        return r.split("/")[-1]
    return None


def is_composite(s: dict) -> bool:
    return "$ref" in s or "anyOf" in s or "oneOf" in s or "allOf" in s


def scalar_info(s: dict) -> dict:
    """{expected type?, enum values?}"""
    if isinstance(s.get("enum"), list):
        return {"enum": s["enum"]}
    if "const" in s:
        return {"enum": [s["const"]]}
    t = s.get("type")
    if t == "string":
        return {"type": "string"}
    if t in ("number", "integer"):
        return {"type": "number"}
    if t == "boolean":
        return {"type": "boolean"}
    return {}


def type_from_schema(prop: Any) -> str | None:
    if not isinstance(prop, dict):
        return None
    r = ref_name(prop)
    if r is not None:
        return r
    leaf = scalar_info(prop)
    if "enum" in leaf:
        return "|".join(_json(v) for v in leaf["enum"])
    if "type" in leaf:
        return leaf["type"]
    return prop["type"] if isinstance(prop.get("type"), str) else None


def params_signature(component: str, params: list) -> str:
    parts = []
    for p in params:
        t = type_from_schema(p.get("schema"))
        marked = (p["name"] + "*") if p["required"] else p["name"]
        parts.append(marked + ": " + t if t is not None else marked)
    return "%s(%s)" % (component, ", ".join(parts))


def _fmt_num(x: Any) -> str:
    return str(int(x)) if not isinstance(x, str) else x


def message_for(component: str, path: str, issue: dict) -> str:
    code = issue["code"]
    sig = (" — signature: " + issue["signature"]) if "signature" in issue else ""
    if code == "type-mismatch":
        return 'field "%s" expects %s but got %s' % (path, issue.get("expected", ""), issue.get("actual", ""))
    if code == "missing-required":
        return 'missing required field "%s"%s' % (path, sig)
    if code == "null-required":
        return 'required field "%s" cannot be null%s' % (path, sig)
    if code == "unknown-component":
        avail = issue.get("available", [])
        return 'Unknown component "%s" — not found in catalog or builtins%s' % (
            component, (". Available components: " + ", ".join(avail)) if avail else "")
    if code == "inline-reserved":
        return "%s() must be declared as a top-level statement, not used inline as a value" % component
    if code == "excess-args":
        return "%s takes %d arg(s), got %d (%d excess dropped)" % (
            component, issue["declared"], issue["got"], issue["got"] - issue["declared"])
    if code == "unknown-function":
        return 'Unknown function "@%s": not a built-in or action step. The call evaluates to null' % component
    if code == "query-cycle":
        return "Queries %s read each other's results, so none of them can run first. They do not run" % ", ".join(issue["cycle"])
    if code == "no-root":
        if issue["reason"] == "not-component":
            return "root does not evaluate to a component"
        if issue["reason"] == "fallback":
            return "No root statement. Rendering the first statement that calls the root component %s" % component
        return ("No root statement, and no statement calls the root component %s" % component) if component != "" else "No root statement"
    return code


def push_issue(ctx: Ctx, component: str, path: str, issue: dict) -> None:
    e = {
        "code": issue["code"],
        "component": component,
        "path": path,
        "message": message_for(component, path, issue),
        "statementId": ctx.current_statement_id,
    }
    if "signature" in issue:
        e["hint"] = "Signature: " + issue["signature"]
    if issue["code"] == "no-root" and issue.get("reason") == "fallback":
        e["severity"] = "warning"
    ctx.errors.append(e)


def resolve_invalid(required: bool, has_default: bool, default_value: Any) -> Any:
    """Default on invalid: schema default, else INVALID when required, else UNDEFINED (omit)."""
    if has_default:
        return default_value
    return oast.INVALID if required else oast.UNDEFINED


def _schema_default(prop: Any) -> tuple[bool, Any]:
    if isinstance(prop, dict) and "default" in prop:
        return (True, prop["default"])
    return (False, None)


def _slot_ref_names(s: dict) -> list:
    opts = s.get("anyOf", s.get("oneOf", [s]))
    return [ref_name(o) if isinstance(o, dict) else None for o in opts]


def _only_component_slot(s: dict, ctx: Ctx) -> bool:
    names = _slot_ref_names(s)
    if not names:
        return False
    for n in names:
        if n is None or ctx.lib is None or not ctx.lib.has_component(n):
            return False
    return True


def _validate_element_position(el: dict, s: dict, component: str, path: str, ctx: Ctx) -> bool:
    if is_composite(s):
        return False
    if isinstance(s.get("type"), str) or isinstance(s.get("enum"), list) or "const" in s:
        push_issue(ctx, component, path, {
            "code": "type-mismatch",
            "expected": s["type"] if isinstance(s.get("type"), str) else "a literal value",
            "actual": 'component "%s"' % el["typeName"],
        })
        return True
    return False


def _validate_object(value: Any, s: dict, component: str, path: str, ctx: Ctx) -> Any:
    if not isinstance(value, dict):
        push_issue(ctx, component, path, {"code": "type-mismatch", "expected": "object", "actual": js_type(value)})
        return oast.INVALID
    obj = value
    out: dict | None = None
    props = s["properties"] if isinstance(s.get("properties"), dict) else {}
    required = s["required"] if isinstance(s.get("required"), list) else []
    invalid = False
    if not ctx.partial:
        for key in required:
            present = key in obj
            if not present or obj[key] is None:
                has_fb, fb = _schema_default(props.get(key))
                if has_fb:
                    if out is None:
                        out = dict(obj)
                    out[key] = fb
                    continue
                push_issue(ctx, component, "%s/%s" % (path, key),
                           {"code": "null-required" if present else "missing-required"})
                invalid = True
    for key, sub in props.items():
        if key not in obj:
            continue
        nxt = validate_value(obj[key], sub, component, "%s/%s" % (path, key), ctx)
        if oast.is_invalid(nxt):
            has_d, d = _schema_default(sub)
            nxt = resolve_invalid(key in required, has_d, d)
            if oast.is_invalid(nxt):
                invalid = True
                continue
        if oast.same(nxt, obj[key]):
            continue
        if out is None:
            out = dict(obj)
        if oast.is_undefined(nxt):
            out.pop(key, None)
        else:
            out[key] = nxt
    if invalid:
        return oast.INVALID
    return out if out is not None else obj


def _validate_array(value: Any, s: dict, component: str, path: str, ctx: Ctx) -> Any:
    if not isinstance(value, list):
        push_issue(ctx, component, path, {"code": "type-mismatch", "expected": "array", "actual": js_type(value)})
        return oast.INVALID
    items = s.get("items")
    if not isinstance(items, dict):
        return value
    arr = value
    out: list | None = None
    for i in range(len(arr)):
        nxt = validate_value(arr[i], items, component, "%s/%d" % (path, i), ctx)
        if out is None and not oast.same(nxt, arr[i]):
            out = arr[:i]
        if out is not None and not oast.is_invalid(nxt):
            out.append(nxt)
    return out if out is not None else value


def _check_mismatch(value: Any, info: dict) -> dict | None:
    actual = js_typeof(value)
    if "enum" in info:
        if actual not in SCALAR_TYPEOFS:
            return None
        for ev in info["enum"]:
            if ecma.strict_equals(ev, value):
                return None
        return {"expected": "one of [%s]" % ", ".join(_json(ev) for ev in info["enum"]), "actual": _json(value)}
    if "type" in info and info["type"] != actual:
        return {"expected": info["type"], "actual": js_type(value)}
    return None


def _validate_leaf(value: Any, s: dict, component: str, path: str, ctx: Ctx) -> bool:
    leaf = scalar_info(s)
    if not leaf:
        return False
    if "enum" in leaf and ctx.partial:
        return False
    mm = _check_mismatch(value, leaf)
    if mm is not None:
        push_issue(ctx, component, path, {"code": "type-mismatch", "expected": mm["expected"], "actual": mm["actual"]})
        return True
    return False


def validate_value(value: Any, schema: Any, component: str, path: str, ctx: Ctx) -> Any:
    """Validate a value against a JSON Schema fragment. Returns the value, a
    cleaned copy, or INVALID. Never mutates its input."""
    if not isinstance(schema, dict):
        return value
    s = schema
    if value is None or isinstance(value, oast.Sentinel):
        return value
    if oast.is_ast(value):
        return value
    if oast.is_element(value):
        return oast.INVALID if _validate_element_position(value, s, component, path, ctx) else value
    if is_composite(s):
        if not _only_component_slot(s, ctx):
            return value
        names = ["undefined" if n is None else n for n in _slot_ref_names(s)]
        actual = "array" if isinstance(value, list) else ("plain object" if isinstance(value, dict) else js_typeof(value))
        push_issue(ctx, component, path, {"code": "type-mismatch", "expected": " | ".join(names), "actual": actual})
        return oast.INVALID
    t = s.get("type")
    if isinstance(t, list):
        rest = [x for x in t if x != "null"]
        t = rest[0] if len(rest) == 1 else None
    elif not isinstance(t, str):
        t = None
    if t == "object":
        return _validate_object(value, s, component, path, ctx)
    if t == "array":
        return _validate_array(value, s, component, path, ctx)
    return oast.INVALID if _validate_leaf(value, s, component, path, ctx) else value
