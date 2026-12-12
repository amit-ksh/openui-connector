"""The RNA slot pool: how generated widgets get real Blender properties.

`UILayout.prop()` needs an RNA property, but the UI is not known when the add-on is
registered. So one `PropertyGroup` class with a fixed set of typed fields (`OpenUISlot`)
lives in a collection on the WindowManager (`wm.openui.slots`, runtime data, not saved with
scenes), and every generated field claims one slot, keyed by its binding target or form+name:

    s / p   string / password          n + v / i   slider position (0..100 %) + real value
    b       bool                       e           enum (items come from a callback)

Rules that keep it stable:
  * Slots are created and written only outside draw (`BpySlots.sync`, called by the session
    after it evaluated the tree). draw() just points `layout.prop` at an existing slot.
  * Runtime -> slot writes run under a guard, so `update` callbacks ignore them: no feedback
    loop. A slot is only touched when the runtime value really differs.
  * Slot -> runtime: `update` callbacks call `session.slot_edited(key, value)`.
  * Slots are keyed, never positional: streaming more source keeps the same slot (and the
    widget state) for the same field.

No `from __future__ import annotations` here: Blender reads real annotation objects.
"""
import bpy
from bpy.props import BoolProperty, CollectionProperty, EnumProperty, FloatProperty, IntProperty, PointerProperty, StringProperty
from bpy.types import PropertyGroup

from . import view

_state = {"session": None, "guard": 0}
_ENUM_ITEMS = {}   # slot key -> items list (must stay referenced while Blender may use it)
_RETIRED = []      # replaced item lists, kept alive a little longer
BIG = 1.0e9


def set_session(session):
    _state["session"] = session


def _notify(slot, value):
    s = _state["session"]
    if s is not None and _state["guard"] == 0:
        s.slot_edited(slot.name, value)


class _Guard:
    def __enter__(self):
        _state["guard"] += 1

    def __exit__(self, *exc):
        _state["guard"] -= 1
        return False


def _on_text(self, context):
    if _state["guard"] == 0:
        _notify(self, self.s)


def _on_password(self, context):
    if _state["guard"] == 0:
        _notify(self, self.p)


def _on_bool(self, context):
    if _state["guard"] == 0:
        _notify(self, self.b)


def _on_enum(self, context):
    if _state["guard"] == 0:
        _notify(self, self.e)


def _store_number(self, v):
    """Write every view of the number (slider position, float field, int field)."""
    span = max(self.hi - self.lo, 1e-9)
    with _Guard():
        self.v = v
        self.i = int(round(v))
        self.n = 100.0 * (v - self.lo) / span


def _on_n(self, context):
    if _state["guard"] != 0:
        return
    v = view.snap(self.lo + self.n / 100.0 * (self.hi - self.lo), self.lo, self.hi, self.step)
    _store_number(self, v)
    _notify(self, v)


def _on_v(self, context):
    if _state["guard"] != 0:
        return
    v = view.snap(self.v, self.lo, self.hi, self.step)
    _store_number(self, v)
    _notify(self, v)


def _on_i(self, context):
    if _state["guard"] != 0:
        return
    v = view.snap(float(self.i), self.lo, self.hi, self.step)
    _store_number(self, v)
    _notify(self, v)


def _enum_items(self, context):
    return _ENUM_ITEMS.get(self.name) or [(view.NONE_ITEM, "", "")]


class OpenUISlot(PropertyGroup):
    name: StringProperty()  # the slot key; also what CollectionProperty.find() looks up
    s: StringProperty(update=_on_text, maxlen=4096)
    p: StringProperty(update=_on_password, subtype='PASSWORD', maxlen=4096)
    b: BoolProperty(update=_on_bool)
    e: EnumProperty(items=_enum_items, update=_on_enum)
    n: FloatProperty(min=0.0, max=100.0, subtype='PERCENTAGE', precision=0, update=_on_n)
    v: FloatProperty(min=-BIG, max=BIG, precision=3, step=10, update=_on_v)
    i: IntProperty(min=-int(BIG), max=int(BIG), update=_on_i)
    lo: FloatProperty()
    hi: FloatProperty(default=1.0)
    step: FloatProperty(default=0.01)


def _sample_items(self, context):
    from . import session as S
    items = [("AUTO", "Auto (match the prompt)", "Pick the recorded stream that fits the prompt")]
    items += [(n, n, "") for n in S.list_samples()]
    _ENUM_ITEMS["__samples__"] = items
    return items


class OpenUIState(PropertyGroup):
    prompt: StringProperty(name="Prompt", description="What should the panel show or do?", maxlen=4000)
    sample: EnumProperty(name="Sample", items=_sample_items, description="Recorded stream used in offline mode")
    slots: CollectionProperty(type=OpenUISlot)


class BpySlots:
    """Slot store backed by `wm.openui.slots`."""

    def __init__(self):
        self.session = None
        self.index = {}

    @staticmethod
    def _coll():
        wm = bpy.context.window_manager
        st = getattr(wm, "openui", None)
        return None if st is None else st.slots

    def _find(self, key):
        coll = self._coll()
        if coll is None:
            return None
        i = self.index.get(key)
        if i is not None and i < len(coll) and coll[i].name == key:
            return coll[i]
        return None

    def ref(self, key):
        return self._find(key)

    def value_of(self, key):
        slot = self._find(key)
        if slot is None:
            return None
        spec = self.session.fields.get(key) if self.session is not None else None
        t = spec["type"] if spec else view.STR
        return {view.STR: slot.s, view.PWD: slot.p, view.BOOL: slot.b, view.ENUM: slot.e, view.NUM: slot.v}[t]

    def clear(self):
        coll = self._coll()
        if coll is not None:
            coll.clear()
        self.index = {}
        for k in list(_ENUM_ITEMS):
            if k != "__samples__":
                _RETIRED.append(_ENUM_ITEMS.pop(k))
        del _RETIRED[:-64]

    def _ensure(self, key):
        slot = self._find(key)
        if slot is not None:
            return slot
        coll = self._coll()
        if coll is None:
            return None
        slot = coll.add()
        slot.name = key
        self.index[key] = len(coll) - 1
        return slot

    def sync(self, fields):
        """Create missing slots and push runtime values into them (guarded, only on change)."""
        with _Guard():
            for key, spec in fields.items():
                slot = self._ensure(key)
                if slot is not None:
                    self._apply(slot, key, spec)

    def _apply(self, slot, key, spec):
        t = spec["type"]
        v = spec["value"]
        if t == view.STR:
            if slot.s != v:
                slot.s = v
        elif t == view.PWD:
            if slot.p != v:
                slot.p = v
        elif t == view.BOOL:
            if slot.b != bool(v):
                slot.b = bool(v)
        elif t == view.NUM:
            if slot.lo != spec["lo"]:
                slot.lo = spec["lo"]
            if slot.hi != spec["hi"]:
                slot.hi = spec["hi"]
            if slot.step != spec["step"]:
                slot.step = spec["step"]
            if abs(slot.v - v) > 1e-5 * (1.0 + abs(v)):  # slots hold float32
                _store_number(slot, v)
        elif t == view.ENUM:
            items = _dedupe(spec["items"])
            old = _ENUM_ITEMS.get(key)
            if old is None or [(a, b) for a, b, _ in old] != [(a, b) for a, b, _ in items]:
                if old is not None:
                    _RETIRED.append(old)
                    del _RETIRED[:-64]
                _ENUM_ITEMS[key] = items
            ids = [a for a, _, _ in items]
            if v in ids:
                try:
                    if slot.e != v:
                        slot.e = v
                except TypeError:
                    pass


def _dedupe(items):
    seen = set()
    out = []
    for value, label in items:
        ident = value
        while ident in seen:
            ident += "'"
        seen.add(ident)
        out.append((ident, label or value, ""))
    return out


CLASSES = (OpenUISlot, OpenUIState)


def register():
    for c in CLASSES:
        bpy.utils.register_class(c)
    bpy.types.WindowManager.openui = PointerProperty(type=OpenUIState)


def unregister():
    del bpy.types.WindowManager.openui
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)
