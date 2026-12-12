"""Official OpenUI 1.0 fixtures: program (Level 1) and interactions (Level 2).

    python blender/tests/run_conformance.py [--fixtures DIR] [--case SUBSTR] [--verbose]
    blender -b --python blender/tests/run_conformance.py -- [same options]

Prints `program N/N` and `interactions N/N`; exits nonzero on any failure.
Mirrors the Godot runners (godot/tests/conformance_runner.gd and
interaction_runner.gd) and the reference runners in packages/lang-core and
packages/react-lang.
"""
from __future__ import annotations

import json
import os
import re
import sys
from typing import Any, Callable

import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.abspath(__file__)))
import _common  # noqa: E402,F401  (sets sys.path)
from _common import REPO, finish, user_args

from openui_blender.core import ast as oast
from openui_blender.core import ecma, evaluator, jsonutil, merge, rules, serialize
from openui_blender.core.library import Library
from openui_blender.core.parser import Parser
from openui_blender.core.runtime import Runtime
from openui_blender.core.store import Store

fixtures_dir = os.path.join(REPO, "spec-fixtures", "1.0")
only = ""
verbose = False
lib: Library


def _dirs(path: str) -> list[str]:
    return sorted(n for n in os.listdir(path) if os.path.isdir(os.path.join(path, n)))


def _read(case_id: str, name: str) -> str | None:
    p = os.path.join(fixtures_dir, case_id, name)
    if not os.path.exists(p):
        return None
    with open(p, "r", encoding="utf-8", newline="") as f:
        return f.read()


def _upper(a: dict) -> str:
    return ("" if a.get("text") is None else ecma.to_js_string(a["text"])).upper()


# Comparison

def deep_equal(a: Any, b: Any) -> bool:
    if ecma.is_number(a) and ecma.is_number(b):
        return float(a) == float(b)
    if isinstance(a, str) and isinstance(b, str):
        return a == b
    if a is None or b is None:
        return a is None and b is None
    if isinstance(a, bool) or isinstance(b, bool):
        return isinstance(a, bool) and isinstance(b, bool) and a == b
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(deep_equal(x, y) for x, y in zip(a, b))
    if isinstance(a, dict) and isinstance(b, dict):
        return len(a) == len(b) and all(k in b and deep_equal(v, b[k]) for k, v in a.items())
    return False


def _claims(expected: list, actual: list) -> bool:
    pool = list(actual)
    for e in sorted(expected, key=lambda x: -len(x)):
        found = -1
        for i, p in enumerate(pool):
            if all(deep_equal(v, p.get(k)) for k, v in e.items()):
                found = i
                break
        if found == -1:
            return False
        del pool[found]
    return True


def _as_set(xs: Any) -> Any:
    if not isinstance(xs, list):
        return xs
    return sorted(set(xs))


def _jsonable(v: Any) -> Any:
    if isinstance(v, float):
        return int(v) if v == v and abs(v) < 1e15 and v == int(v) else v
    if isinstance(v, list):
        return [_jsonable(x) for x in v]
    if isinstance(v, dict):
        return {k: _jsonable(x) for k, x in v.items()}
    if isinstance(v, oast.Sentinel):
        return "<object>"
    return v


def _json(v: Any) -> str:
    return json.dumps(_jsonable(v), ensure_ascii=False, separators=(",", ":"), default=str)


# Canonical result

def evaluate_result(result: dict) -> dict:
    store = Store()
    store.initialize(result.get("stateDeclarations", {}))
    ctx = evaluator.Ctx()
    ctx.lib = lib
    ctx.get_state = lambda name: store.get_value(name)

    def resolve(name: str) -> Any:
        for q in result["queryStatements"]:
            if q["statementId"] == name:
                return evaluator.evaluate(q["defaultsAST"], ctx) if q["defaultsAST"] is not None else None
        for m in result["mutationStatements"]:
            if m["statementId"] == name:
                return {"status": "idle", "data": None, "error": None}
        return None
    ctx.resolve_ref_fn = resolve
    for fname, fd in lib.spec.get("schema", {}).get("functions", {}).items():
        fdef = dict(fd)
        fdef["fn"] = lib.functions.get(fname)
        ctx.functions[fname] = fdef
    ctx.actions = lib.spec.get("schema", {}).get("actions", {})
    runtime_errors: list = []
    tree = None
    if result["root"] is not None:
        tree = evaluator.evaluate_element(result["root"], ctx, runtime_errors)
    elif "rootExpression" in result:
        v = evaluator.evaluate(result["rootExpression"], ctx, True)
        if oast.is_element(v):
            tree = evaluator.evaluate_element(v, ctx, runtime_errors)
        else:
            runtime_errors.append({"source": "runtime", "code": "no-root", "statementId": "root",
                                   "message": "root does not evaluate to a component"})
    error_objects: list = []
    for e in result["meta"]["errors"]:
        o = dict(e)
        o["source"] = "parser"
        if o.get("path", "") == "":
            o.pop("path", None)
        error_objects.append(o)
    error_objects.extend(runtime_errors)
    errors = [{"code": e["code"], "statementId": e.get("statementId")} for e in error_objects]
    return {
        "tree": tree,
        "root": summarize(tree, ctx),
        "errors": errors,
        "errorObjects": error_objects,
        "unresolved": result["meta"]["unresolved"],
        "orphans": result["meta"]["orphaned"],
        "incomplete": result["meta"]["incomplete"],
        "state": result.get("stateDeclarations", {}),
    }


def summarize(v: Any, ctx: evaluator.Ctx) -> Any:
    if isinstance(v, list):
        return [summarize(x, ctx) for x in v]
    if not isinstance(v, dict):
        return v
    if v.get("type") == "element":
        props: dict = {}
        for k, pv in v["props"].items():
            s = summarize(pv, ctx)
            if s is not None:
                props[k] = s
        return {"type": v["typeName"], "props": props}
    if isinstance(v.get("steps"), list):
        return {"actions": [_summarize_action(s, ctx) for s in v["steps"]]}
    if v.get("__reactive") == "assign":
        return {"$binding": v["target"]}
    return {k: summarize(x, ctx) for k, x in v.items()}


def _summarize_action(s: dict, ctx: evaluator.Ctx) -> dict:
    t = s.get("type")
    if t == "continue_conversation":
        return {"action": "ToAssistant",
                "args": [s["message"]] if s.get("context") is None else [s["message"], s["context"]]}
    if t == "open_url":
        return {"action": "OpenUrl", "args": [s["url"]]}
    if t == "set":
        return {"action": "Set", "args": [s["target"], evaluator.evaluate(s["valueAST"], ctx)]}
    if t == "reset":
        return {"action": "Reset", "args": s["targets"]}
    if t == "run":
        return {"action": "Run", "args": [s["statementId"]]}
    params = s.get("params", {})
    keys = lib.action_params.get(s.get("name"), list(params.keys()))
    return {"action": s.get("name"), "args": [summarize(params.get(k), ctx) for k in keys]}


def _check(case_id: str, expected: dict, result: dict, statements: Any) -> list[str]:
    actual = evaluate_result(result)
    actual["statements"] = statements
    diffs: list[str] = []
    keys = ["root", "errors", "unresolved", "orphans", "incomplete", "state", "statements", "errorObjects"]
    optional = ["state", "statements", "errorObjects"]
    for k in keys:
        if k not in expected and k in optional:
            continue
        want = expected.get(k)
        got = actual.get(k)
        if k == "errors":
            ok = isinstance(got, list) and len(want) == len(got) and _claims(want, got)
        elif k == "errorObjects":
            ok = _claims(want, got)
        elif k in ("unresolved", "orphans"):
            ok = deep_equal(_as_set(want), _as_set(got))
        else:
            ok = deep_equal(want, got)
        if not ok:
            diffs.append("%s: expected %s, got %s" % (k, _json(want), _json(got)))
    if "-roundtrip-" in case_id and actual["tree"] is not None:
        text = serialize.tree_to_source(actual["tree"], lib)
        again = evaluate_result(Parser(lib).parse(text))["root"]
        if not deep_equal(again, expected["root"]):
            diffs.append("roundtrip: %s parses to %s" % (json.dumps(text), _json(again)))
    return diffs


def _run_validation(text: str) -> list[str]:
    data = jsonutil.loads(text)
    out: list[str] = []
    for i, c in enumerate(data["cases"]):
        err = rules.validate(c["value"], rules.parse_structured(c["rules"]))
        if (err == "") != c["valid"]:
            out.append("case %d %s %s: got %s" % (i, _json(c["rules"]), _json(c["value"]), err))
    return out


def run_case(case_id: str) -> list[str]:
    validation = _read(case_id, "validation.json")
    if validation is not None:
        return _run_validation(validation)
    expected = jsonutil.loads(_read(case_id, "expected.json"))
    parser = Parser(lib)
    chunks_text = _read(case_id, "chunks.json")
    if chunks_text is not None:
        chunks = jsonutil.loads(chunks_text)
        st = parser.stream()
        for ci, ch in enumerate(chunks):
            st.push(ch, ci == len(chunks) - 1)
        out = ["streamed " + d for d in _check(case_id, expected, st.result(True), None)]
        out += ["batch " + d for d in _check(case_id, expected, parser.parse("".join(chunks)), None)]
        return out
    text = _read(case_id, "input.oui")
    patch = _read(case_id, "patch.oui")
    if patch is None:
        return _check(case_id, expected, parser.parse(text), None)
    merged = merge.merge(text, patch)
    statements = []
    rx = re.compile(r"^(\$?\w+)\s*=(?!=)", re.ASCII)
    for line in merged.split("\n"):
        m = rx.search(line)
        if m is not None:
            statements.append(m.group(1))
    return _check(case_id, expected, parser.parse(merged), statements)


# Interactions (Level 2)

class InteractionRunner:
    def __init__(self) -> None:
        self.clicks: dict[str, Callable[[], None]] = {}
        self.inputs: dict[str, Callable[[str], None]] = {}
        self.events: list[dict] = []
        self.tool_calls: list[dict] = []

    # Fake renderers: walk the evaluated tree like a renderer, registering handlers by statement id.
    def render(self, rt: Runtime) -> None:
        self.clicks.clear()
        self.inputs.clear()
        tree = rt.evaluate_tree()["tree"]
        if tree is not None:
            self._render_value(rt, tree, "")

    def _render_value(self, rt: Runtime, v: Any, form: str) -> None:
        if isinstance(v, list):
            for x in v:
                self._render_value(rt, x, form)
            return
        if not oast.is_element(v):
            return
        props = v["props"]
        sid = v.get("statementId", "")
        child_form = form
        tn = v["typeName"]
        if tn == "Form":
            child_form = str(props.get("name", "")) if props.get("name") is not None else ""
        elif tn == "Input":
            name = str(props.get("name", ""))

            def on_type(text: str, props: dict = props, name: str = name, form: str = form) -> None:
                bound = props.get("value")
                if oast.is_reactive_assign(bound):
                    rt.set_binding(bound, text)
                else:
                    rt.set_field_value(form, "input", name, text)
            self.inputs[sid] = on_type
        elif tn == "Button":
            def on_click(props: dict = props, form: str = form) -> None:
                rt.trigger_action(str(props.get("label", "")), form, props.get("action"))
            self.clicks[sid] = on_click
        for pv in props.values():
            self._render_value(rt, pv, child_form)

    def _set_tool(self, tools: dict, name: str, result: Any) -> None:
        def fn(args: dict) -> Any:
            self.tool_calls.append({"tool": name, "args": json.loads(json.dumps(args, default=str))})
            return result
        tools[name] = fn

    def run_case(self, case_id: str, path: str) -> list[str]:
        data = jsonutil.load_file(path)
        steps = data["interactions"]
        expected = data["expected"]
        program = _read(case_id, "input.oui")
        self.events = []
        self.tool_calls = []
        tools: dict = {}
        i = 0
        # Tool steps before the first user step apply before the program mounts.
        while i < len(steps) and "tool" in steps[i]:
            self._set_tool(tools, steps[i]["tool"], steps[i].get("result"))
            i += 1
        rt = Runtime(lib)
        rt.tools = tools
        rt.host_event.connect(lambda e: self.events.append(json.loads(json.dumps(e, default=str))))
        rt.tree_changed.connect(lambda: self.render(rt))
        rt.set_source(program, False)
        self.render(rt)
        diffs: list[str] = []
        while i < len(steps):
            s = steps[i]
            if "tool" in s:
                self._set_tool(tools, s["tool"], s.get("result"))
                i += 1
                continue
            if "type" in s:
                sid = s["type"][0]
                handler = self.inputs.get(sid)
            else:
                sid = s["click"]
                handler = self.clicks.get(sid)
            if handler is None:
                diffs.append("step %d: nothing rendered for %s" % (i, sid))
                break
            if "type" in s:
                handler(s["type"][1])
            else:
                handler()
            self.render(rt)
            i += 1

        want = expected.get("events", [])
        events_ok = len(want) == len(self.events)
        if events_ok:
            for k, w in enumerate(want):
                for key, wv in w.items():
                    if not deep_equal(wv, self.events[k].get(key)):
                        events_ok = False
        if not events_ok:
            diffs.append("events: expected %s, got %s" % (_json(want), _json(self.events)))
        for key, wv in expected.get("state", {}).items():
            got = rt.store.get_value(key)
            if not deep_equal(wv, got):
                diffs.append("state %s: expected %s, got %s" % (key, _json(wv), _json(got)))
        calls: list = []
        for k, c in enumerate(self.tool_calls):
            if k == 0 or not deep_equal(c, self.tool_calls[k - 1]):
                calls.append(c)
        if "toolCalls" in expected and not deep_equal(expected["toolCalls"], calls):
            diffs.append("toolCalls: expected %s, got %s" % (_json(expected["toolCalls"]), _json(calls)))
        rt.dispose()
        return diffs


def main() -> None:
    global fixtures_dir, only, verbose, lib
    args = user_args()
    i = 0
    while i < len(args):
        if args[i] == "--fixtures":
            fixtures_dir = args[i + 1]
            i += 1
        elif args[i] == "--case":
            only = args[i + 1]
            i += 1
        elif args[i] == "--verbose":
            verbose = True
        i += 1
    lib = Library.load_file(os.path.join(fixtures_dir, "library.json"))
    lib.functions["Upper"] = _upper

    passed = 0
    failed: list[str] = []
    ipassed = 0
    ifailed: list[str] = []
    runner = InteractionRunner()
    for area in _dirs(fixtures_dir):
        for name in _dirs(os.path.join(fixtures_dir, area)):
            case_id = area + "/" + name
            if only and only not in case_id:
                continue
            try:
                diffs = run_case(case_id)
            except Exception as exc:  # a crash is a failure, not an abort
                import traceback
                diffs = ["EXCEPTION " + "".join(traceback.format_exception_only(type(exc), exc)).strip()]
                if verbose:
                    traceback.print_exc()
            if not diffs:
                passed += 1
                if verbose:
                    print("PASS", case_id)
            else:
                failed.append(case_id)
                print("FAIL", case_id)
                for d in diffs:
                    print("   ", d)
    print("program %d/%d" % (passed, passed + len(failed)))
    for area in _dirs(fixtures_dir):
        for name in _dirs(os.path.join(fixtures_dir, area)):
            case_id = area + "/" + name
            if only and only not in case_id:
                continue
            p = os.path.join(fixtures_dir, case_id, "interactions.json")
            if not os.path.exists(p):
                continue
            try:
                diffs = runner.run_case(case_id, p)
            except Exception as exc:
                import traceback
                diffs = ["EXCEPTION " + "".join(traceback.format_exception_only(type(exc), exc)).strip()]
                if verbose:
                    traceback.print_exc()
            if not diffs:
                ipassed += 1
                if verbose:
                    print("PASS", case_id)
            else:
                ifailed.append(case_id)
                print("FAIL", case_id)
                for d in diffs:
                    print("   ", d)
    print("interactions %d/%d" % (ipassed, ipassed + len(ifailed)))
    finish(not failed and not ifailed)


if __name__ == "__main__":
    main()
