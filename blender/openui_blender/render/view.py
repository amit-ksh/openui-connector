"""bpy-free helpers shared by the drawing code and the slot pool: text handling, icon
names, and the walk that finds every input field of an evaluated tree.

An *evaluated tree* is what `Runtime.evaluate_tree()` returns: elements are dicts
`{"typeName", "props", "componentId", "statementId", ...}`; bound props hold a
`{"__reactive": "assign", "target", "expr"}` marker.
"""
from __future__ import annotations

import re
from typing import Any

from ..core import ast as oast
from ..core import ecma

# Slot value types
STR, PWD, NUM, BOOL, ENUM = "str", "pwd", "num", "bool", "enum"
NONE_ITEM = "__none__"  # enum id of a Select placeholder row

FIELD_TYPES = ("Input", "TextArea", "Select", "Slider", "CheckBoxGroup", "SwitchGroup", "RadioGroup")


# Props

def text(v: Any) -> str:
    """Display text of any prop value; null / not streamed yet is ""."""
    if v is None or oast.is_invalid(v) or oast.is_undefined(v) or isinstance(v, (dict, list)):
        return ""
    return ecma.to_js_string(v)


def num(v: Any, fallback: float = 0.0) -> float:
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else fallback


def items_of(v: Any) -> list:
    return v if isinstance(v, list) else []


def elements(v: Any) -> list[dict]:
    """The element dicts of a prop that holds one element or a (nested) list of them."""
    out: list[dict] = []
    if oast.is_element(v):
        out.append(v)
    elif isinstance(v, list):
        for x in v:
            out.extend(elements(x))
    return out


# Text layout (UILayout has no wrapping)

_MD_STRIP = [(re.compile(r"\*\*(.+?)\*\*"), r"\1"), (re.compile(r"__(.+?)__"), r"\1"),
             (re.compile(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"), r"\1"),
             (re.compile(r"`([^`]*)`"), r"\1"), (re.compile(r"^#{1,6}\s+", re.M), ""),
             (re.compile(r"\[([^\]]+)\]\([^)]*\)"), r"\1")]


def plain(s: str) -> str:
    """Inline markdown markers removed; Blender labels are plain text."""
    for rx, rep in _MD_STRIP:
        s = rx.sub(rep, s)
    return s


def wrap(s: str, width: int) -> list[str]:
    """Word-wrap to `width` characters; keeps explicit newlines, splits over-long words."""
    width = max(8, int(width))
    out: list[str] = []
    for para in s.replace("\r\n", "\n").split("\n"):
        line = ""
        for word in para.split(" "):
            while len(word) > width:
                if line:
                    out.append(line)
                    line = ""
                out.append(word[:width])
                word = word[width:]
            if line == "":
                line = word
            elif len(line) + 1 + len(word) <= width:
                line += " " + word
            else:
                out.append(line)
                line = word
        out.append(line)
    return out


def fmt_number(v: float) -> str:
    return ecma.number_to_string(float(v))


# Icons: lucide names (what OpenUI's Icon uses) -> Blender icon identifiers. Aliases mirror
# godot/addons/openui/render/icon_view.gd so both hosts accept the same names.
ICONS = {
    "check": ("CHECKMARK", ["check", "tick", "done"]),
    "x": ("X", ["x", "close", "cross"]),
    "plus": ("ADD", ["plus", "add"]),
    "minus": ("REMOVE", ["minus", "remove"]),
    "chevron-left": ("TRIA_LEFT", ["chevron-left", "arrow-left-small"]),
    "chevron-right": ("TRIA_RIGHT", ["chevron-right", "arrow-right-small"]),
    "chevron-up": ("TRIA_UP", ["chevron-up"]),
    "chevron-down": ("TRIA_DOWN", ["chevron-down"]),
    "arrow-left": ("BACK", ["arrow-left"]),
    "arrow-right": ("FORWARD", ["arrow-right"]),
    "arrow-up": ("SORT_DESC", ["arrow-up"]),
    "arrow-down": ("SORT_ASC", ["arrow-down"]),
    "circle": ("DOT", ["circle", "dot"]),
    "circle-check": ("CHECKMARK", ["circle-check", "check-circle", "badge-check"]),
    "circle-x": ("CANCEL", ["circle-x", "x-circle"]),
    "circle-alert": ("INFO", ["circle-alert", "alert-circle", "info", "circle-help", "help-circle", "circle-question-mark"]),
    "triangle-alert": ("ERROR", ["triangle-alert", "alert-triangle", "alert", "warning"]),
    "star": ("SOLO_ON", ["star"]),
    "heart": ("HEART", ["heart"]),
    "play": ("PLAY", ["play"]),
    "pause": ("PAUSE", ["pause"]),
    "menu": ("COLLAPSEMENU", ["menu"]),
    "search": ("VIEWZOOM", ["search"]),
    "home": ("HOME", ["home", "house"]),
    "settings": ("PREFERENCES", ["settings", "cog", "gear"]),
    "user": ("USER", ["user", "person"]),
    "clock": ("TIME", ["clock", "timer", "history"]),
    "trash": ("TRASH", ["trash", "trash-2"]),
    "external-link": ("URL", ["external-link"]),
}
_ALIAS = {
    a: ident for ident, aliases in ICONS.values() for a in aliases}


def icon_for(name: str, fallback: str = "DOT") -> str:
    """Blender icon identifier for an OpenUI icon name (unknown names give `fallback`)."""
    return _ALIAS.get(name.strip().lower(), fallback)


CALLOUT_ICONS = {"info": "INFO", "warning": "ERROR", "error": "CANCEL", "success": "CHECKMARK", "neutral": "DOT"}
TAG_ICONS = {"neutral": "DOT", "info": "INFO", "success": "CHECKMARK", "warning": "ERROR", "danger": "CANCEL"}


# Fields

def field_key(node: dict, form: str) -> str:
    """Stable slot key: the binding target when bound, else form + field name; typeName keeps
    two kinds of widget bound to one variable apart."""
    props = node.get("props", {})
    kind = node.get("typeName", "")
    bound = props.get("value")
    if oast.is_reactive_assign(bound):
        return "b:%s#%s" % (bound["target"], kind)
    return "f:%s:%s#%s" % (form, text(props.get("name")), kind)


def read_field(rt: Any, node: dict, form: str) -> Any:
    props = node.get("props", {})
    bound = props.get("value")
    if oast.is_reactive_assign(bound):
        return rt.get_binding_value(bound)
    return rt.get_field_value(form, text(props.get("name")))


def _snap(v: float, lo: float, hi: float, step: float) -> float:
    if step > 0:
        v = lo + round((v - lo) / step) * step
        v = round(v, 10)
    return min(max(v, lo), hi)


snap = _snap


def collect_fields(tree: Any, rt: Any, streaming: bool, apply_defaults: bool = True) -> dict[str, dict]:
    """Every input field of the tree as slot specs {key: spec}. A spec has: key, type (STR/PWD/NUM/
    BOOL/ENUM), value (what the runtime holds now), wspec (how to write back: binding, form,
    name, ctype) and type specific keys (lo/hi/step/integer, items, placeholder, siblings).
    With `apply_defaults` a component default is stored once streaming ends (Slider, RadioGroup)."""
    out: dict[str, dict] = {}

    def add(spec: dict) -> None:
        k = spec["key"]
        if k not in out:  # the same field drawn twice shares one slot
            out[k] = spec

    def field(node: dict, form: str) -> None:
        t = node["typeName"]
        props = node["props"]
        key = field_key(node, form)
        name = text(props.get("name"))
        bound = props.get("value")
        w = {"binding": bound if oast.is_reactive_assign(bound) else None, "form": form, "name": name}
        cur = read_field(rt, node, form)
        if t in ("Input", "TextArea"):
            ctype = "input" if t == "Input" else "textarea"
            kind = PWD if props.get("type") == "password" else STR
            add({"key": key, "type": kind, "value": text(cur), "wspec": {**w, "ctype": ctype},
                 "placeholder": text(props.get("placeholder"))})
        elif t == "Select":
            items = [(text(it["props"].get("value")), text(it["props"].get("label")))
                     for it in elements(props.get("items"))]
            ph = text(props.get("placeholder"))
            items.insert(0, (NONE_ITEM, ph or "Select..."))
            values = [i[0] for i in items]
            c = text(cur) if cur is not None else ""
            add({"key": key, "type": ENUM, "value": c if c in values else NONE_ITEM,
                 "items": items, "wspec": {**w, "ctype": "select"}, "placeholder": ph})
        elif t == "RadioGroup":
            items = [(text(it["props"].get("value")), text(it["props"].get("label")), text(it["props"].get("description")))
                     for it in elements(props.get("items"))]
            ctype = "radio"
            if apply_defaults and not streaming and w["binding"] is None and props.get("defaultValue") is not None:
                rt.apply_default(form, ctype, name, rt.get_field_value(form, name), text(props.get("defaultValue")))
                cur = read_field(rt, node, form)
            values = [i[0] for i in items]
            c = text(cur) if cur is not None else ""
            add({"key": key, "type": ENUM, "value": c if c in values else NONE_ITEM,
                 "items": [(NONE_ITEM, "")] + [(a, b) for a, b, _ in items],
                 "descs": {a: d for a, _, d in items}, "wspec": {**w, "ctype": ctype}, "placeholder": ""})
        elif t == "Slider":
            lo = num(props.get("min"), 0.0)
            hi = max(num(props.get("max"), lo + 1.0), lo + 0.0001)
            step = num(props.get("step"), 0.0)
            if step <= 0:
                step = 1.0 if props.get("variant") == "discrete" else 0.01
            dv = items_of(props.get("defaultValue"))
            if apply_defaults and not streaming and w["binding"] is None and dv:
                rt.apply_default(form, "slider", name, rt.get_field_value(form, name), dv)
                cur = read_field(rt, node, form)
            arr = items_of(cur) if cur is not None else dv
            if not arr and isinstance(cur, (int, float)) and not isinstance(cur, bool):
                arr = [cur]
            v = num(arr[0], lo) if arr else lo
            integer = float(lo).is_integer() and float(hi).is_integer() and float(step).is_integer()
            add({"key": key, "type": NUM, "value": _snap(v, lo, hi, step), "lo": lo, "hi": hi, "step": step,
                 "integer": integer, "label": text(props.get("label")), "wspec": {**w, "ctype": "slider"}})
        elif t in ("CheckBoxGroup", "SwitchGroup"):
            ctype = "checkbox" if t == "CheckBoxGroup" else "switch"
            its = [it["props"] for it in elements(props.get("items"))]
            names = [text(p.get("name")) for p in its]
            stored = cur if isinstance(cur, dict) else None
            for p in its:
                n = text(p.get("name"))
                on = (stored[n] is True) if stored is not None and n in stored else (p.get("defaultChecked") is True)
                add({"key": "%s|%s" % (key, n), "type": BOOL, "value": on, "wspec": {**w, "ctype": ctype},
                     "siblings": ["%s|%s" % (key, s) for s in names], "item": n, "names": names})

    def visit(v: Any, form: str) -> None:
        if isinstance(v, list):
            for x in v:
                visit(x, form)
        elif isinstance(v, dict):
            if oast.is_element(v):
                f = form
                if v["typeName"] == "Form":
                    f = text(v["props"].get("name"))
                if v["typeName"] in FIELD_TYPES:
                    field(v, form)
                for pv in v["props"].values():
                    visit(pv, f)
            elif not oast.is_reactive_assign(v):
                for pv in v.values():
                    visit(pv, form)

    visit(tree, "")
    return out
