"""Walks the evaluated tree and emits `UILayout` calls. No bpy import: `layout` is any object
with the UILayout surface (row/column/box/split/grid_flow/label/prop/operator/progress/
separator and the attributes enabled/active/alert/scale_y/alignment), so tests drive it
with a recording fake.

Blender panels are immediate mode: `draw_tree` runs on every redraw and must not change
Blender data. It only reads the session (tree, slots, UI state) and records which action
belongs to which button key, for `openui.dispatch`.

OpenUI component -> UILayout construct
  Stack column/row/wrap   layout.column() / layout.row() / layout.grid_flow()
  Card                    layout.box() (variant "clear": plain column)
  CardHeader / TextContent / Label / Callout (box + icon, alert for warning/error)
  Separator               layout.separator(type='LINE')
  Tag / TagBlock          boxed labels (icon from the variant or the Icon element)
  Table / Col             layout.grid_flow(columns=n) with a boxed header row
  Form / FormControl      column + caption label + the field + dimmed hint
  Input / TextArea        layout.prop(slot, "s")           (password: slot "p")
  Select / RadioGroup     layout.prop(slot, "e") dropdown / expand=True
  Slider                  layout.prop(slot, "n", slider=True) + numeric field
  CheckBoxGroup / SwitchGroup  layout.prop(slot, "b") per item (switch: toggle button)
  Button / Buttons        layout.operator("openui.dispatch")
  Tabs / Accordion        layout.operator("openui.toggle") rows + selected content
  Steps                   numbered labels
  ProgressBar / Metric    layout.progress(...) / boxed labels
  BarChart / LineChart / PieChart   layout.progress bars per label and series
  Icon                    layout.label(icon=...)
"""
from __future__ import annotations

from typing import Any, Callable

from ..core import ast as oast
from . import view
from .view import elements, items_of, num, text

MAX_DEPTH = 24


class Ctx:
    def __init__(self, session: Any, width_chars: int = 40) -> None:
        self.session = session
        self.width = width_chars
        self.streaming = session.streaming
        self.actions: dict[str, dict] = {}

    def key(self, node: dict, path: str) -> str:
        k = str(node.get("componentId") or path)
        while k in self.actions:
            k += "'"
        return k


def draw_tree(layout: Any, session: Any, width_chars: int = 40) -> None:
    """Draw the session's evaluated tree into `layout`."""
    ctx = Ctx(session, width_chars)
    if session.tree is None:
        row = layout.row()
        row.active = False
        row.label(text="Nothing to show yet", icon="INFO")
    else:
        node(ctx, layout, session.tree, "", 0, "r")
    session.actions = ctx.actions


# Helpers

def lines(ctx: Ctx, layout: Any, s: str, depth: int, icon: str = "NONE", active: bool = True) -> None:
    """Plain, word-wrapped text; Blender labels do not wrap by themselves."""
    parts = view.wrap(view.plain(s), ctx.width - depth * 3)
    col = layout.column(align=True)
    if not active:
        col.active = False
    for i, part in enumerate(parts):
        if i == 0 and icon != "NONE":
            col.label(text=part, icon=icon)
        else:
            col.label(text=part)


def children(ctx: Ctx, layout: Any, items: Any, form: str, depth: int, path: str) -> None:
    n = 0
    for it in items_of(items):
        if oast.is_element(it):
            node(ctx, layout, it, form, depth, "%s/%d" % (path, n))
        elif isinstance(it, (str, int, float)) and not isinstance(it, bool):
            lines(ctx, layout, text(it), depth)
        elif isinstance(it, list):
            children(ctx, layout, it, form, depth, "%s/%d" % (path, n))
        n += 1


def node(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    if depth > MAX_DEPTH:
        layout.label(text="...", icon="THREE_DOTS")
        return
    h = HANDLERS.get(el.get("typeName", ""))
    if h is None:
        row = layout.row()
        row.active = False
        row.label(text="Unsupported: %s" % el.get("typeName", "?"), icon="QUESTION")
        return
    h(ctx, layout, el, form, depth, path)


Handler = Callable[[Ctx, Any, dict, str, int, str], None]
HANDLERS: dict[str, Handler] = {}


def handles(*names: str) -> Callable[[Handler], Handler]:
    def deco(fn: Handler) -> Handler:
        for n in names:
            HANDLERS[n] = fn
        return fn
    return deco


# Layout and content

@handles("Stack")
def _stack(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    gap = text(p.get("gap")) or "m"
    tight = gap in ("none", "xs")
    kids = items_of(p.get("children"))
    if p.get("direction") == "row":
        if p.get("wrap") is True:
            box = layout.grid_flow(row_major=True, columns=0, even_columns=False, even_rows=False, align=tight)
        else:
            box = layout.row(align=tight)
            share = max(1, len(kids))
            sub = Ctx(ctx.session, max(10, ctx.width // share))
            sub.actions = ctx.actions
            sub.streaming = ctx.streaming
            children(sub, box, kids, form, depth + 1, path)
            return
    else:
        box = layout.column(align=tight)
    children(ctx, box, kids, form, depth + 1, path)


@handles("Card")
def _card(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    outer = layout.column() if p.get("variant") == "clear" else layout.box()
    inner = outer.row() if p.get("direction") == "row" else outer.column()
    children(ctx, inner, p.get("children"), form, depth + 1, path)


@handles("CardHeader")
def _card_header(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    col = layout.column(align=True)
    if text(p.get("title")):
        lines(ctx, col, text(p.get("title")), depth)
    if text(p.get("subtitle")):
        lines(ctx, col, text(p.get("subtitle")), depth, active=False)


@handles("TextContent")
def _text(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    size = text(el["props"].get("size"))
    col = layout.column()
    if size.startswith("large"):
        col.scale_y = 1.3
    lines(ctx, col, text(el["props"].get("text")), depth, active=size != "small")


@handles("Label")
def _label(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    lines(ctx, layout, text(el["props"].get("text")), depth)


@handles("Callout")
def _callout(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    if p.get("visible") is False:
        return
    variant = text(p.get("variant")) or "info"
    box = layout.box()
    col = box.column(align=True)
    if variant in ("warning", "error"):
        col.alert = True
    lines(ctx, col, text(p.get("title")), depth + 1, icon=view.CALLOUT_ICONS.get(variant, "INFO"))
    d = text(p.get("description"))
    if d:
        lines(ctx, box.column(), d, depth + 1)


@handles("Separator")
def _separator(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    layout.separator(type="LINE")


def _icon_name(v: Any) -> str:
    if oast.is_element(v) and v.get("typeName") == "Icon":
        return view.icon_for(text(v["props"].get("name")))
    return ""


@handles("Icon")
def _icon(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    name = text(el["props"].get("name"))
    ident = view.icon_for(name, "")
    if ident:
        layout.label(text="", icon=ident)
    else:
        layout.label(text=name, icon="DOT")


@handles("Tag")
def _tag(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    icon = _icon_name(p.get("icon")) or view.TAG_ICONS.get(text(p.get("variant")) or "neutral", "DOT")
    b = layout.box()
    if text(p.get("variant")) == "danger":
        b.alert = True
    b.label(text=text(p.get("text")), icon=icon)


@handles("TagBlock")
def _tag_block(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    flow = layout.grid_flow(row_major=True, columns=0, even_columns=False, even_rows=False, align=False)
    for t in items_of(el["props"].get("tags")):
        flow.box().label(text=text(t), icon="DOT")


@handles("Metric")
def _metric(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    b = layout.box()
    col = b.column(align=True)
    cap = col.row()
    cap.active = False
    cap.label(text=text(p.get("label")))
    big = col.column()
    big.scale_y = 1.5
    big.label(text=text(p.get("value")))
    if text(p.get("delta")):
        variant = text(p.get("variant")) or "neutral"
        d = col.row()
        if variant == "danger":
            d.alert = True
        d.label(text=text(p.get("delta")), icon={"success": "TRIA_UP", "danger": "TRIA_DOWN", "warning": "ERROR"}.get(variant, "NONE"))


@handles("ProgressBar")
def _progress(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    v = num(p.get("value"))
    mx = num(p.get("max"), 100.0)
    f = 0.0 if mx <= 0 else min(max(v / mx, 0.0), 1.0)
    label = text(p.get("label"))
    shown = "%s / %s" % (view.fmt_number(v), view.fmt_number(mx))
    layout.progress(factor=f, type="BAR", text=("%s  %s" % (label, shown)) if label else shown)


@handles("Steps")
def _steps(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    col = layout.column()
    n = 0
    for it in elements(el["props"].get("items")):
        n += 1
        row = col.column(align=True)
        lines(ctx, row, "%d. %s" % (n, text(it["props"].get("title"))), depth)
        d = text(it["props"].get("details"))
        if d:
            sub = row.row()
            sub.separator(factor=1.5)
            lines(ctx, sub, d, depth + 1, active=False)


# Tables

@handles("Table")
def _table(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    cols = [c["props"] for c in elements(el["props"].get("columns"))]
    if not cols:
        return
    rows = max((len(items_of(c.get("data"))) for c in cols), default=0)
    grid = layout.grid_flow(row_major=True, columns=len(cols), even_columns=True, even_rows=False, align=False)
    cell_w = max(6, (ctx.width - depth * 3) // len(cols) - 1)
    for c in cols:
        h = grid.box().row()
        h.alignment = "RIGHT" if c.get("type") == "number" else "LEFT"
        h.label(text=_clip(text(c.get("label")), cell_w))
    for r in range(rows):
        for ci, c in enumerate(cols):
            data = items_of(c.get("data"))
            cell = data[r] if r < len(data) else None
            if oast.is_element(cell):
                node(ctx, grid.column(), cell, form, depth + 1, "%s/c%d_%d" % (path, r, ci))
            else:
                row = grid.row()
                row.alignment = "RIGHT" if c.get("type") == "number" else "LEFT"
                row.label(text=_clip(text(cell), cell_w))


def _clip(s: str, n: int) -> str:
    return s if len(s) <= n else s[:max(1, n - 1)] + "…"


# Forms

@handles("Form")
def _form(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    name = text(p.get("name"))
    col = layout.column()
    children(ctx, col, p.get("fields"), name, depth + 1, path + "/f")
    b = p.get("buttons")
    if oast.is_element(b):
        node(ctx, col, b, name, depth + 1, path + "/b")


@handles("FormControl")
def _form_control(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    col = layout.column(align=True)
    if text(p.get("label")):
        col.label(text=_clip(view.plain(text(p.get("label"))), ctx.width))
    inp = p.get("input")
    if oast.is_element(inp):
        node(ctx, col, inp, form, depth + 1, path + "/i")
    if text(p.get("hint")):
        lines(ctx, col, text(p.get("hint")), depth, active=False)


def _slot(ctx: Ctx, layout: Any, key: str) -> Any:
    ref = ctx.session.slots.ref(key)
    if ref is None:  # a field that streamed in after the last sync: shown next pump
        r = layout.row()
        r.active = False
        r.label(text="...")
    return ref


@handles("Input", "TextArea")
def _input(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    key = view.field_key(el, form)
    spec = ctx.session.fields.get(key)
    ref = _slot(ctx, layout, key)
    if ref is None or spec is None:
        return
    row = layout.row()
    row.enabled = not ctx.streaming
    row.prop(ref, "p" if spec["type"] == view.PWD else "s", text="", placeholder=spec.get("placeholder", ""))


@handles("Select")
def _select(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    ref = _slot(ctx, layout, view.field_key(el, form))
    if ref is None:
        return
    row = layout.row()
    row.enabled = not ctx.streaming
    row.prop(ref, "e", text="")


@handles("RadioGroup")
def _radio(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    key = view.field_key(el, form)
    spec = ctx.session.fields.get(key)
    ref = _slot(ctx, layout, key)
    if ref is None or spec is None:
        return
    col = layout.column(align=True)
    col.enabled = not ctx.streaming
    for value, label in spec["items"]:
        if value != view.NONE_ITEM:
            col.prop_enum(ref, "e", value, text=label)
            if spec["descs"].get(value):
                lines(ctx, col, spec["descs"][value], depth + 1, active=False)


@handles("Slider")
def _slider(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    key = view.field_key(el, form)
    spec = ctx.session.fields.get(key)
    ref = _slot(ctx, layout, key)
    if ref is None or spec is None:
        return
    row = layout.row(align=True)
    row.enabled = not ctx.streaming
    sp = row.split(factor=0.62, align=True)
    sp.prop(ref, "n", text="", slider=True)
    sp.prop(ref, "i" if spec["integer"] else "v", text="")


@handles("CheckBoxGroup", "SwitchGroup")
def _toggles(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    base = view.field_key(el, form)
    col = layout.column(align=True)
    col.enabled = not ctx.streaming
    switch = el["typeName"] == "SwitchGroup"
    for it in elements(el["props"].get("items")):
        p = it["props"]
        ref = _slot(ctx, col, "%s|%s" % (base, text(p.get("name"))))
        if ref is None:
            continue
        col.prop(ref, "b", text=text(p.get("label")), toggle=switch)
        if text(p.get("description")):
            lines(ctx, col, text(p.get("description")), depth + 1, active=False)


# Buttons and navigation

@handles("Button")
def _button(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    p = el["props"]
    key = ctx.key(el, path)
    label = text(p.get("label"))
    ctx.actions[key] = {"label": label, "form": form, "action": p.get("action")}
    row = layout.row()
    row.enabled = not ctx.streaming
    if p.get("type") == "destructive":
        row.alert = True
    op = row.operator("openui.dispatch", text=label, emboss=text(p.get("variant")) != "tertiary")
    op.key = key


@handles("Buttons")
def _buttons(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    kids = items_of(el["props"].get("buttons"))
    if not kids:
        return
    vertical = el["props"].get("direction") == "column" or len(kids) > 3
    box = layout.column(align=True) if vertical else layout.row(align=True)
    children(ctx, box, kids, form, depth + 1, path)


def _state(ctx: Ctx, key: str, default: Any) -> Any:
    return ctx.session.ui.get(key, default)


@handles("Tabs")
def _tabs(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    key = "tabs:" + str(el.get("componentId") or path)
    tabs = elements(el["props"].get("items"))
    if not tabs:
        return
    values = [text(t["props"].get("value")) for t in tabs]
    cur = _state(ctx, key, values[0])
    if cur not in values:
        cur = values[0]
    row = layout.row(align=True)
    for t, v in zip(tabs, values):
        op = row.operator("openui.toggle", text=_clip(text(t["props"].get("trigger")) or v, max(6, ctx.width // len(tabs))),
                          depress=(v == cur))
        op.key, op.value, op.kind = key, v, "tab"
    for t, v in zip(tabs, values):
        if v == cur:
            box = layout.box().column()
            children(ctx, box, t["props"].get("content"), form, depth + 1, "%s/%s" % (path, v))


@handles("Accordion")
def _accordion(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    col = layout.column(align=True)
    for it in elements(el["props"].get("items")):
        v = text(it["props"].get("value"))
        key = "acc:%s:%s" % (el.get("componentId") or path, v)
        is_open = bool(_state(ctx, key, False))
        box = col.box()
        op = box.operator("openui.toggle", text=text(it["props"].get("trigger")) or v,
                          icon="TRIA_DOWN" if is_open else "TRIA_RIGHT", emboss=False)
        op.key, op.value, op.kind = key, "" if is_open else "1", "accordion"
        if is_open:
            children(ctx, box.column(), it["props"].get("content"), form, depth + 1, "%s/%s" % (path, v))


# Charts: bars are what UILayout draws natively

def _series(el: dict) -> list[tuple[str, list]]:
    return [(text(s["props"].get("category")), items_of(s["props"].get("values"))) for s in elements(el["props"].get("series"))]


@handles("BarChart", "LineChart")
def _bars(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    labels = [text(x) for x in items_of(el["props"].get("labels"))]
    series = _series(el)
    peak = max([num(v) for _, vals in series for v in vals] + [0.0])
    box = layout.box()
    col = box.column(align=True)
    cap = " / ".join(x for x in (text(el["props"].get("yLabel")), text(el["props"].get("xLabel"))) if x)
    if cap:
        r = col.row()
        r.active = False
        r.label(text=cap)
    for i, lab in enumerate(labels):
        col.label(text=_clip(lab, ctx.width))
        for cat, vals in series:
            v = num(vals[i]) if i < len(vals) else 0.0
            f = 0.0 if peak <= 0 else min(max(v / peak, 0.0), 1.0)
            col.progress(factor=f, type="BAR", text=("%s  %s" % (cat, view.fmt_number(v))) if len(series) > 1 else view.fmt_number(v))


@handles("PieChart")
def _pie(ctx: Ctx, layout: Any, el: dict, form: str, depth: int, path: str) -> None:
    labels = [text(x) for x in items_of(el["props"].get("labels"))]
    vals = [max(num(v), 0.0) for v in items_of(el["props"].get("values"))]
    total = sum(vals)
    col = layout.box().column(align=True)
    for i, lab in enumerate(labels):
        v = vals[i] if i < len(vals) else 0.0
        f = 0.0 if total <= 0 else v / total
        col.progress(factor=f, type="BAR", text="%s  %d%%" % (_clip(lab, ctx.width), round(f * 100)))
