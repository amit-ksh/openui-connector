"""A compiled OpenUI LibrarySpec (prompt.md 2): positional params per component,
call registry (built-ins + library functions + actions), the root component
name and bindable ($binding<T>) props."""
from __future__ import annotations

import re
from typing import Any, Callable

from . import builtins, jsonutil

_BINDING_RE = re.compile(r"(\w+)\??: \$binding<", re.ASCII)


class Library:
    def __init__(self) -> None:
        self.spec: dict = {}
        self.root_name: str = ""
        # component name -> [ParamDef]; ParamDef = {name, required, schema, has_default, default}
        self.components: dict[str, list] = {}
        # call name -> CallDef {kind, params, builtin, lazy}
        self.call_defs: dict[str, dict] = {}
        # component name -> {prop: True} for props whose signature prints $binding<...>
        self.bindable: dict[str, dict[str, bool]] = {}
        # custom action name -> param names (positional order)
        self.action_params: dict[str, list[str]] = {}
        # custom function name -> callable(args: dict) -> value (supplied by the host)
        self.functions: dict[str, Callable[[dict], Any]] = {}

    @staticmethod
    def from_json_text(text: str) -> "Library":
        data = jsonutil.loads(text)
        if not isinstance(data, dict):
            return Library()
        return Library.from_spec(data)

    @staticmethod
    def load_file(path: str) -> "Library":
        return Library.from_json_text(open(path, "r", encoding="utf-8").read())

    @staticmethod
    def from_spec(spec_in: dict) -> "Library":
        lib = Library()
        lib.spec = spec_in
        lib.root_name = str(spec_in.get("root", ""))
        lib._compile(spec_in.get("schema", {}))
        comps = spec_in.get("components", {})
        for name, comp in comps.items():
            sig = str(comp.get("signature", ""))
            lib.bindable[name] = {m.group(1): True for m in _BINDING_RE.finditer(sig)}
        return lib

    def has_component(self, name: str) -> bool:
        return name in self.components

    def is_bindable(self, component: str, prop: str) -> bool:
        return prop in self.bindable.get(component, {})

    def _compile(self, schema: dict) -> None:
        has_props = "properties" in schema
        comp_names = set(schema["properties"]) if has_props else set()
        defs: dict = schema.get("$defs", {})
        actions: dict = schema.get("actions", {})
        action_names = set(builtins.ACTION_DEF_NAMES) | set(actions)
        # Data $defs (action shapes, named prop types) are inlined; component refs stay.
        data_defs: dict = {}
        for name in defs:
            if str(name).startswith("__schema"):
                continue
            is_data = (name not in comp_names) if has_props else (name in action_names)
            if is_data:
                data_defs["#/$defs/" + name] = defs[name]
        for name in defs:
            if has_props:
                if name not in comp_names:
                    continue
            elif ("#/$defs/" + name) in data_defs:
                continue
            self.components[name] = _compile_params(defs[name], data_defs)
        self.call_defs = builtins.builtin_call_defs()
        for name, fn in schema.get("functions", {}).items():
            self.call_defs[name] = {"kind": "function", "params": _compile_params(fn.get("params", {}), data_defs),
                                    "builtin": False, "lazy": False, "schema": fn}
        for name, act in actions.items():
            self.call_defs[name] = {"kind": "action", "params": _compile_params(act.get("params", {}), data_defs),
                                    "builtin": False, "lazy": False, "schema": act}
            self.action_params[name] = list(act.get("params", {}).get("properties", {}).keys())


def _compile_params(definition: dict, data_defs: dict) -> list:
    props = definition.get("properties", {})
    required = definition.get("required", [])
    out: list = []
    for key, raw in props.items():
        schema = _inline_refs(raw, data_defs, {}) if data_defs else raw
        p = {"name": key, "required": key in required, "schema": schema, "has_default": False, "default": None}
        if isinstance(schema, dict) and "default" in schema:
            p["has_default"] = True
            p["default"] = schema["default"]
        out.append(p)
    return out


def _inline_refs(node: Any, data_defs: dict, inlining: dict) -> Any:
    if isinstance(node, list):
        return [_inline_refs(i, data_defs, inlining) for i in node]
    if not isinstance(node, dict):
        return node
    ref = node.get("$ref")
    if isinstance(ref, str):
        if ref not in data_defs or ref in inlining:
            return node
        nxt = dict(inlining)
        nxt[ref] = True
        body = _inline_refs(data_defs[ref], data_defs, nxt)
        merged = dict(body) if isinstance(body, dict) else {}
        for k, v in node.items():
            if k != "$ref":
                merged[k] = v
        return merged
    return {k: _inline_refs(v, data_defs, inlining) for k, v in node.items()}
