"""AST evaluator (language.md 3, 6.3). Host-agnostic."""
from __future__ import annotations

import math
import re
from typing import Any, Callable

from . import ast as oast
from . import builtins, ecma, materialize, validation

_INT_RE = re.compile(r"^[+-]?[0-9]+$")


class Ctx:
    """Evaluation context."""

    def __init__(self) -> None:
        # (name) -> value
        self.get_state: Callable[[str], Any] | None = None
        # (name) -> value  (statement and query/mutation references)
        self.resolve_ref_fn: Callable[[str], Any] | None = None
        # loop variables from @Each
        self.scope: dict[str, Any] = {}
        # custom functions: name -> {params: schema, returns?: schema, fn: callable(args)}
        self.functions: dict[str, dict] = {}
        # custom actions: name -> {params: schema}
        self.actions: dict[str, dict] = {}
        # (message) -> None, optional
        self.report_error: Callable[[str], None] | None = None
        # library, for bindable prop lookup (the "schema context")
        self.lib = None

    def state(self, name: str) -> Any:
        return self.get_state(name) if self.get_state is not None else None

    def resolve_ref(self, name: str) -> Any:
        if name in self.scope:
            return self.scope[name]
        return self.resolve_ref_fn(name) if self.resolve_ref_fn is not None else None

    def child(self, var_name: str, item: Any) -> "Ctx":
        c = Ctx()
        c.get_state = self.get_state
        c.resolve_ref_fn = self.resolve_ref_fn
        c.scope = dict(self.scope)
        c.scope[var_name] = item
        c.functions = self.functions
        c.actions = self.actions
        c.report_error = self.report_error
        c.lib = self.lib
        return c

    def with_reporter(self, r: Callable[[str], None]) -> "Ctx":
        c = Ctx()
        c.get_state = self.get_state
        c.resolve_ref_fn = self.resolve_ref_fn
        c.scope = self.scope
        c.functions = self.functions
        c.actions = self.actions
        c.report_error = r
        c.lib = self.lib
        return c

    def report(self, msg: str) -> None:
        if self.report_error is not None:
            self.report_error(msg)


def _index_of(field: str) -> int | None:
    if _INT_RE.match(field):
        i = int(field)
        if str(i) == field:
            return i
    return None


def member_of(obj: Any, field: str) -> Any:
    """obj.field for any value (None when absent)."""
    if isinstance(obj, dict):
        return obj.get(field)
    if isinstance(obj, list):
        if field == "length":
            return float(len(obj))
        i = _index_of(field)
        if i is not None and 0 <= i < len(obj):
            return obj[i]
        return None
    if isinstance(obj, str):
        if field == "length":
            return float(len(obj))
        i = _index_of(field)
        if i is not None and 0 <= i < len(obj):
            return obj[i]
        return None
    return None


def evaluate(node: dict, ctx: Ctx, schema: bool = False) -> Any:
    k = node.get("k")
    if k in ("Str", "Num", "Bool"):
        return node["v"]
    if k in ("Null", "Ph"):
        return None
    if k == "StateRef":
        return ctx.state(node["n"])
    if k in ("Ref", "RuntimeRef"):
        return ctx.resolve_ref(node["n"])
    if k == "Arr":
        return [evaluate(e, ctx) for e in node["els"]]
    if k == "Obj":
        o: dict = {}
        for e in node["entries"]:
            o[e[0]] = evaluate(e[1], ctx)
        return o
    if k == "Comp":
        return _eval_comp(node, ctx, schema)
    if k == "BinOp":
        return _eval_binop(node, ctx)
    if k == "UnaryOp":
        if node["op"] == "!":
            return not ecma.truthy(evaluate(node["operand"], ctx))
        if node["op"] == "-":
            return -ecma.to_number(evaluate(node["operand"], ctx))
        return None
    if k == "Ternary":
        if ecma.truthy(evaluate(node["cond"], ctx)):
            return evaluate(node["then"], ctx)
        return evaluate(node["else"], ctx)
    if k == "Member":
        obj = evaluate(node["obj"], ctx)
        if obj is None:
            return None
        field = node["field"]
        if isinstance(obj, list):
            if field == "length":
                return float(len(obj))
            return [member_of(item, field) for item in obj]
        return member_of(obj, field)
    if k == "Index":
        obj = evaluate(node["obj"], ctx)
        idx = evaluate(node["index"], ctx)
        if obj is None or idx is None:
            return None
        if isinstance(obj, list):
            f = ecma.to_number(idx)
            if not math.isfinite(f) or f != math.floor(f) or f < 0 or f >= len(obj):
                return None
            return obj[int(f)]
        return member_of(obj, ecma.to_js_string(idx))
    if k == "Assign":
        return {"__reactive": "assign", "target": node["target"], "expr": node["value"]}
    return None


def _fmod(a: float, b: float) -> float:
    try:
        return math.fmod(a, b)
    except ValueError:
        return math.nan


def _eval_binop(node: dict, ctx: Ctx) -> Any:
    op = node["op"]
    if op == "&&":
        l = evaluate(node["left"], ctx)
        return evaluate(node["right"], ctx) if ecma.truthy(l) else l
    if op == "||":
        l = evaluate(node["left"], ctx)
        return l if ecma.truthy(l) else evaluate(node["right"], ctx)
    left = evaluate(node["left"], ctx)
    right = evaluate(node["right"], ctx)
    if op == "+":
        if isinstance(left, str) or isinstance(right, str):
            ls = "" if left is None else ecma.to_js_string(left)
            rs = "" if right is None else ecma.to_js_string(right)
            return ls + rs
        return ecma.to_number(left) + ecma.to_number(right)
    if op == "-":
        return ecma.to_number(left) - ecma.to_number(right)
    if op == "*":
        return ecma.to_number(left) * ecma.to_number(right)
    if op == "/":
        d = ecma.to_number(right)
        return 0.0 if d == 0.0 else ecma.to_number(left) / d
    if op == "%":
        d = ecma.to_number(right)
        return 0.0 if d == 0.0 else _fmod(ecma.to_number(left), d)
    if op == "==":
        return ecma.loose_equals(left, right)
    if op == "!=":
        return not ecma.loose_equals(left, right)
    if op == ">":
        return ecma.to_number(left) > ecma.to_number(right)
    if op == "<":
        return ecma.to_number(left) < ecma.to_number(right)
    if op == ">=":
        return ecma.to_number(left) >= ecma.to_number(right)
    if op == "<=":
        return ecma.to_number(left) <= ecma.to_number(right)
    return None


def _eval_comp(node: dict, ctx: Ctx, schema: bool) -> Any:
    name = node["name"]
    if builtins.is_builtin_function(name):
        if name == "Each":
            return _eval_each(node["args"], ctx, schema)
        return builtins.call_function(name, _eval_args(node, ctx, _builtin_params(name)))
    if builtins.is_step(name):
        return _eval_action_call(node, ctx)
    if name in ctx.functions:
        return _call_library_function(name, ctx.functions[name], node, ctx)
    if name in ctx.actions:
        cdef = ctx.actions[name]
        params = cdef.get("params", {})
        args = _call_args(node, ctx, params)
        if _misses_required(args, params):
            return {"steps": []}
        checked = _check_value(args, params, name, "", ctx, True)
        if oast.is_invalid(checked):
            return {"steps": []}
        step = {"type": "custom_action", "name": name, "params": checked, "__own": oast.OWN_STEP}
        return {"steps": [step]}
    if "mappedProps" in node:
        props: dict = {}
        mp = node["mappedProps"]
        for key, val in mp.items():
            bindable = ctx.lib is not None and ctx.lib.is_bindable(name, key)
            if val.get("k") == "StateRef" and schema and bindable:
                props[key] = {"__reactive": "assign", "target": val["n"], "expr": {"k": "StateRef", "n": "$value"}}
            elif val.get("k") == "StateRef":
                props[key] = ctx.state(val["n"]) if schema else val
            else:
                props[key] = evaluate(val, ctx, schema)
        el = oast.make_element(name, props, False, True)
        if "componentId" in node:
            el["componentId"] = node["componentId"]
        if schema:
            for key in list(props.keys()):
                v = props[key]
                if oast.is_element(v):
                    props[key] = evaluate_element(v, ctx)
                elif isinstance(v, list):
                    props[key] = [evaluate_element(i, ctx) if oast.is_element(i) else i for i in v]
        return el
    return None


def _builtin_params(name: str) -> list:
    return [{"name": p} for p in builtins.CALLS[name][1]]


def _eval_args(node: dict, ctx: Ctx, params: list) -> dict:
    named = node["mappedProps"] if "mappedProps" in node else materialize.name_args(node["args"], params)
    return {key: evaluate(v, ctx) for key, v in named.items()}


def _call_args(node: dict, ctx: Ctx, params: dict) -> dict:
    names = list(params.get("properties", {}).keys())
    args = _eval_args(node, ctx, [{"name": n} for n in names])
    required = params.get("required", [])
    for key in list(args.keys()):
        if args[key] is None and key not in required:
            del args[key]
    return args


def _check_value(value: Any, schema: Any, name: str, path: str, ctx: Ctx, strict: bool = False) -> Any:
    vctx = validation.Ctx()
    checked = validation.validate_value(value, schema, name, path, vctx)
    for e in vctx.errors:
        ctx.report("@%s: %s" % (name, e["message"]))
    if strict and vctx.errors:
        return oast.INVALID
    return checked


def _misses_required(args: dict, params: dict) -> bool:
    props = params.get("properties", {})
    for key in params.get("required", []):
        if args.get(key) is None:
            p = props.get(key)
            if not (isinstance(p, dict) and "default" in p):
                return True
    return False


def _call_library_function(name: str, cdef: dict, node: dict, ctx: Ctx) -> Any:
    params = cdef.get("params", {})
    raw = _call_args(node, ctx, params)
    if _misses_required(raw, params):
        return None
    args = _check_value(raw, params, name, "", ctx)
    if oast.is_invalid(args):
        return None
    fn = cdef.get("fn")
    if fn is None:
        ctx.report("@%s has no implementation" % name)
        return None
    result = fn(args)
    if "returns" not in cdef:
        return result
    checked = _check_value(result, cdef["returns"], name, "/returns", ctx)
    return None if oast.is_invalid(checked) else checked


def _is_foreign_custom(s: Any) -> bool:
    return isinstance(s, dict) and s.get("type") == "custom_action" and s.get("__own") is not oast.OWN_STEP


def own_steps(plan: dict) -> dict:
    """Keep only custom steps that real calls made."""
    if not any(_is_foreign_custom(s) for s in plan["steps"]):
        return plan
    copy = dict(plan)
    copy["steps"] = [s for s in plan["steps"] if not _is_foreign_custom(s)]
    return copy


def _flatten_plans(values: list) -> dict:
    steps: list = []
    for v in values:
        if oast.is_action_plan(v):
            steps.extend(v["steps"])
        elif isinstance(v, dict) and "type" in v:
            steps.append(v)
    return own_steps({"steps": steps})


def _eval_action_call(node: dict, ctx: Ctx) -> dict:
    name = node["name"]
    args = node["args"]
    if name == "Action":
        lst = evaluate(args[0], ctx) if len(args) > 0 else []
        return _flatten_plans(lst if isinstance(lst, list) else [])
    step: dict | None = None
    if name == "ToAssistant":
        a = _eval_args(node, ctx, _builtin_params(name))
        step = {"type": "continue_conversation",
                "message": "" if a.get("message") is None else ecma.to_js_string(a["message"])}
        if a.get("context") is not None:
            step["context"] = a["context"]
    elif name == "OpenUrl":
        a = _eval_args(node, ctx, _builtin_params(name))
        step = {"type": "open_url", "url": "" if a.get("url") is None else ecma.to_js_string(a["url"])}
    elif name == "Run":
        if len(args) > 0 and args[0].get("k") == "RuntimeRef":
            step = {"type": "run", "statementId": args[0]["n"], "refType": args[0]["refType"]}
    elif name == "Set":
        if len(args) >= 2 and args[0].get("k") == "StateRef":
            step = {"type": "set", "target": args[0]["n"], "valueAST": args[1]}
    elif name == "Reset":
        targets = [a["n"] for a in args if a.get("k") == "StateRef"]
        if targets:
            step = {"type": "reset", "targets": targets}
    return {"steps": [step] if step is not None else []}


def substitute_ref(node: dict, var_name: str, value: Any) -> dict:
    k = node.get("k")
    if k == "Ref":
        return oast.to_literal_ast(value) if node["n"] == var_name else node
    if k == "Member":
        sub = substitute_ref(node["obj"], var_name, value)
        if sub.get("k") == "Obj":
            for e in sub["entries"]:
                if e[0] == node["field"]:
                    return e[1]
        return {"k": "Member", "obj": sub, "field": node["field"]}
    if k == "Index":
        return {"k": "Index", "obj": substitute_ref(node["obj"], var_name, value),
                "index": substitute_ref(node["index"], var_name, value)}
    if k == "BinOp":
        return {"k": "BinOp", "op": node["op"], "left": substitute_ref(node["left"], var_name, value),
                "right": substitute_ref(node["right"], var_name, value)}
    if k == "UnaryOp":
        return {"k": "UnaryOp", "op": node["op"], "operand": substitute_ref(node["operand"], var_name, value)}
    if k == "Ternary":
        return {"k": "Ternary", "cond": substitute_ref(node["cond"], var_name, value),
                "then": substitute_ref(node["then"], var_name, value),
                "else": substitute_ref(node["else"], var_name, value)}
    if k == "Arr":
        return {"k": "Arr", "els": [substitute_ref(e, var_name, value) for e in node["els"]]}
    if k == "Obj":
        return {"k": "Obj", "entries": [[e[0], substitute_ref(e[1], var_name, value)] for e in node["entries"]]}
    if k == "Comp":
        copy = dict(node)
        copy["args"] = [substitute_ref(a, var_name, value) for a in node["args"]]
        if "mappedProps" in node:
            copy["mappedProps"] = {kk: substitute_ref(v, var_name, value) for kk, v in node["mappedProps"].items()}
        return copy
    if k == "Assign":
        return {"k": "Assign", "target": node["target"], "value": substitute_ref(node["value"], var_name, value)}
    return node


def _eval_each(args: list, ctx: Ctx, schema: bool) -> Any:
    if len(args) < 3:
        return []
    arr = evaluate(args[0], ctx)
    if not isinstance(arr, list):
        return []
    var_name = None
    if args[1].get("k") == "Ref":
        var_name = args[1]["n"]
    elif args[1].get("k") == "Str":
        var_name = args[1]["v"]
    if var_name is None or var_name == "":
        return []
    out: list = []
    for item in arr:
        sub = substitute_ref(args[2], var_name, item)
        child = ctx.child(var_name, item)
        result = evaluate(sub, child, schema)
        if schema and oast.is_element(result):
            result = evaluate_element(result, child)
        out.append(result)
    return out


# Tree evaluation (evaluate-tree / evaluate-prop)

def evaluate_element(el: dict, ctx: Ctx, errors: list | None = None) -> dict:
    """Evaluate an element's props with bindings resolved. `errors` collects runtime errors."""
    if el.get("hasDynamicProps", True) is False:
        return el
    type_name = el["typeName"]
    evaluated: dict = {}
    state = {"key": ""}
    pctx = ctx
    if errors is not None:
        errs = errors

        def reporter(msg: str) -> None:
            errs.append({
                "source": "runtime", "code": "runtime-error", "component": type_name,
                "statementId": el.get("statementId"),
                "message": 'Evaluating prop "%s" on %s failed: %s' % (state["key"], type_name, msg),
                "hint": 'Check the expression used for prop "%s"' % state["key"],
            })
        pctx = ctx.with_reporter(reporter)
    for key, v in el["props"].items():
        state["key"] = key
        bindable = ctx.lib is not None and ctx.lib.is_bindable(type_name, key)
        evaluated[key] = eval_prop(v, pctx, bindable, errors)
    copy = dict(el)
    copy["props"] = evaluated
    return copy


def eval_prop(value: Any, ctx: Ctx, bindable: bool, errors: list | None = None) -> Any:
    r = _eval_prop(value, ctx, bindable, errors)
    return own_steps(r) if oast.is_action_plan(r) else r


def _eval_prop(value: Any, ctx: Ctx, bindable: bool, errors: list | None) -> Any:
    if not isinstance(value, (dict, list)):
        return value
    if oast.is_reactive_assign(value):
        return value if bindable else ctx.state(value["target"])
    if oast.is_ast(value):
        if value.get("k") == "StateRef" and bindable:
            return {"__reactive": "assign", "target": value["n"], "expr": {"k": "StateRef", "n": "$value"}}
        result = evaluate(value, ctx, True)
        if oast.is_element(result):
            return evaluate_element(result, ctx, errors)
        if isinstance(result, list):
            return [evaluate_element(i, ctx, errors) if oast.is_element(i) else i for i in result]
        if oast.is_reactive_assign(result) and not bindable:
            return ctx.state(result["target"])
        return result
    if isinstance(value, list):
        return [eval_prop(v, ctx, bindable, errors) for v in value]
    if oast.is_element(value):
        return evaluate_element(value, ctx, errors)
    if oast.is_action_plan(value):
        return value
    if any(isinstance(v, (dict, list)) for v in value.values()):
        return {k: eval_prop(v, ctx, bindable, errors) for k, v in value.items()}
    return value
