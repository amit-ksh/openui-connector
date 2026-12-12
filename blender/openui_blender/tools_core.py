"""Host tools for the Blender host, without bpy: validation, coercion, whitelists and the
confirm-then-write flow. The Blender side lives in tools.py and plugs in as a `Backend`.

Safety rules (docs/09-security.md): only whitelisted properties and modifier types are
reachable, values are bounded, object names are validated, writes go through the backend
(an undoable operator in Blender), the first write of every generation needs the user's
confirmation, and nothing here evaluates code or touches files.

    tools = HostTools(backend)
    tools.confirm = lambda text: pending_resolved_with_true
    runtime.tools = tools.tool_map()
"""
from __future__ import annotations

import math
import re
from typing import Any, Callable

from . import assets_core as ac
from .core.query_manager import Pending, ToolError

MAX_STRING = 1000
MAX_NAME = 63
MAX_OBJECTS = 100
MAX_SELECTED = 5
LOCATION_LIMIT = 100000.0
ROTATION_LIMIT_DEG = 3600.0
SCALE_MIN = 0.001
SCALE_MAX = 1000.0

# prop name -> (spec kind, lo, hi); vectors are length 3
_OBJECT_PROPS: dict[str, dict] = {
    "location": {"kind": "vec3", "lo": -LOCATION_LIMIT, "hi": LOCATION_LIMIT, "unit": "m"},
    "rotation_euler": {"kind": "vec3", "lo": -ROTATION_LIMIT_DEG, "hi": ROTATION_LIMIT_DEG, "unit": "deg"},
    "scale": {"kind": "vec3", "lo": SCALE_MIN, "hi": SCALE_MAX, "unit": ""},
    "hide_viewport": {"kind": "bool"},
    "material.base_color": {"kind": "color"},
    "material.roughness": {"kind": "float", "lo": 0.0, "hi": 1.0},
    "material.metallic": {"kind": "float", "lo": 0.0, "hi": 1.0},
}

# Modifier type -> {param: spec}. Only these types can be added or edited.
MODIFIERS: dict[str, dict[str, dict]] = {
    "SUBSURF": {"levels": {"kind": "int", "lo": 0, "hi": 6}, "render_levels": {"kind": "int", "lo": 0, "hi": 6}},
    "BEVEL": {"width": {"kind": "float", "lo": 0.0, "hi": 10.0}, "segments": {"kind": "int", "lo": 1, "hi": 16}},
    "SOLIDIFY": {"thickness": {"kind": "float", "lo": -10.0, "hi": 10.0}, "offset": {"kind": "float", "lo": -1.0, "hi": 1.0}},
    "DECIMATE": {"ratio": {"kind": "float", "lo": 0.0, "hi": 1.0}},
    "WIREFRAME": {"thickness": {"kind": "float", "lo": 0.0, "hi": 10.0}},
    "DISPLACE": {"strength": {"kind": "float", "lo": -10.0, "hi": 10.0}, "mid_level": {"kind": "float", "lo": 0.0, "hi": 1.0}},
    "ARRAY": {"count": {"kind": "int", "lo": 1, "hi": 100}},
}
MODIFIER_COMMON = {"show_viewport": {"kind": "bool"}, "show_render": {"kind": "bool"}}
MODIFIER_ALIASES = {"subdivision": "SUBSURF", "subdivision_surface": "SUBSURF", "subsurf": "SUBSURF",
                    "bevel": "BEVEL", "solidify": "SOLIDIFY", "decimate": "DECIMATE",
                    "wireframe": "WIREFRAME", "displace": "DISPLACE", "array": "ARRAY"}
OBJECT_TYPES = ("MESH", "CURVE", "SURFACE", "META", "FONT", "ARMATURE", "LATTICE", "EMPTY", "LIGHT", "CAMERA",
                "SPEAKER", "LIGHT_PROBE", "GPENCIL", "GREASEPENCIL", "VOLUME", "POINTCLOUD", "CURVES")

_HEX = re.compile(r"^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{3})$")


# Pure helpers

def is_number(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(float(v))


def to_number(v: Any) -> float | None:
    if is_number(v):
        return float(v)
    if isinstance(v, str):
        try:
            f = float(v.strip())
        except ValueError:
            return None
        return f if math.isfinite(f) else None
    return None


def valid_object_name(name: Any) -> bool:
    return (isinstance(name, str) and 0 < len(name) <= MAX_NAME
            and all(ord(c) >= 32 and ord(c) != 127 for c in name))


def srgb_to_linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def linear_to_srgb(c: float) -> float:
    c = min(max(c, 0.0), 1.0)
    return c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1 / 2.4)) - 0.055


def parse_hex(s: str) -> tuple[float, float, float] | None:
    """'#rrggbb' or '#rgb' -> sRGB floats 0..1, else None."""
    m = _HEX.match(s.strip())
    if not m:
        return None
    h = m.group(1)
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))  # type: ignore[return-value]


def to_hex(linear_rgb: Any) -> str:
    """Linear RGB(A) -> '#rrggbb'."""
    return "#" + "".join("%02x" % round(linear_to_srgb(float(c)) * 255) for c in list(linear_rgb)[:3])


def modifier_type_for(name: Any) -> str | None:
    """Canonical modifier type for 'SUBSURF', 'subdivision', ...; None when not whitelisted."""
    if not isinstance(name, str):
        return None
    key = name.strip()
    if key.upper() in MODIFIERS:
        return key.upper()
    return MODIFIER_ALIASES.get(key.lower().replace(" ", "_"))


def parse_property(prop: Any) -> dict:
    """Spec for a writable property name, or {"error": ...}.
    Names: location, rotation_euler (degrees), scale, hide_viewport, material.base_color,
    material.roughness, material.metallic, modifier.<ModifierName>.<param>."""
    if not isinstance(prop, str) or prop == "" or len(prop) > 120:
        return {"error": "Property name is missing"}
    if prop in _OBJECT_PROPS:
        return {"prop": prop, "scope": "object", **_OBJECT_PROPS[prop]}
    if prop.startswith("modifier."):
        parts = prop.split(".")
        if len(parts) < 3 or not parts[1] or not parts[-1]:
            return {"error": "Use modifier.<ModifierName>.<param>"}
        param = parts[-1]
        mod_name = ".".join(parts[1:-1])
        allowed = set(MODIFIER_COMMON)
        for params in MODIFIERS.values():
            allowed |= set(params)
        if param not in allowed:
            return {"error": "Modifier parameter not allowed: %s" % param}
        return {"prop": prop, "scope": "modifier", "modifier": mod_name, "param": param}
    return {"error": "Property not writable: %s" % prop}


def modifier_param_spec(mod_type: str, param: str) -> dict | None:
    """Spec of `param` for a whitelisted modifier type, else None."""
    if mod_type not in MODIFIERS:
        return None
    return MODIFIERS[mod_type].get(param) or MODIFIER_COMMON.get(param)


def _num_in(v: Any, lo: float, hi: float, what: str) -> tuple[float | None, str]:
    f = None if isinstance(v, bool) else to_number(v)
    if f is None:
        return None, "%s: expected a number" % what
    if f < lo or f > hi:
        return None, "%s: %s is outside %s..%s" % (what, _fmt(f), _fmt(lo), _fmt(hi))
    return f, ""


def _fmt(f: float) -> str:
    return ("%g" % f)


def coerce_value(spec: dict, value: Any, what: str = "value") -> dict:
    """Convert a model-supplied value to the spec's type. Returns {"ok": True, "value": v}
    (vec3 -> [x, y, z] floats, color -> [r, g, b] sRGB 0..1, int, float, bool) or
    {"ok": False, "error": "..."}."""
    kind = spec["kind"]
    if kind == "bool":
        if isinstance(value, bool):
            return {"ok": True, "value": value}
        if isinstance(value, str) and value in ("true", "false"):
            return {"ok": True, "value": value == "true"}
        if is_number(value) and value in (0, 1):
            return {"ok": True, "value": bool(value)}
        return {"ok": False, "error": "%s: expected true or false" % what}
    if kind in ("float", "int"):
        f, err = _num_in(value, spec["lo"], spec["hi"], what)
        if f is None:
            return {"ok": False, "error": err}
        return {"ok": True, "value": int(round(f)) if kind == "int" else f}
    if kind == "vec3":
        if isinstance(value, dict):
            items = [value.get(k) for k in ("x", "y", "z")]
        elif isinstance(value, (list, tuple)):
            items = list(value)
        elif isinstance(value, bool):
            return {"ok": False, "error": "%s: expected a number or [x, y, z]" % what}
        elif to_number(value) is not None:
            items = [value] * 3  # a single number means uniform
        else:
            return {"ok": False, "error": "%s: expected a number or [x, y, z]" % what}
        if len(items) != 3:
            return {"ok": False, "error": "%s: expected 3 numbers" % what}
        out = []
        for item in items:
            f, err = _num_in(item, spec["lo"], spec["hi"], what)
            if f is None:
                return {"ok": False, "error": err}
            out.append(f)
        return {"ok": True, "value": out}
    if kind == "color":
        rgb = None
        if isinstance(value, str):
            rgb = parse_hex(value)
        elif isinstance(value, (list, tuple)) and len(value) in (3, 4):
            nums = [None if isinstance(x, bool) else to_number(x) for x in value[:3]]
            if all(n is not None and 0.0 <= n <= 1.0 for n in nums):
                rgb = tuple(nums)
        if rgb is None:
            return {"ok": False, "error": "%s: expected a colour like \"#ff8800\"" % what}
        return {"ok": True, "value": list(rgb)}
    return {"ok": False, "error": "Property type is not allowed"}


def specs() -> list[dict]:
    """Tool descriptions for the prompt builder (the `tools` option)."""
    name = {"type": "string", "description": "Object name exactly as shown in the Outliner."}
    obj_out = {"type": "object", "properties": {"name": {"type": "string"}, "type": {"type": "string"}, "props": {"type": "object"}}}
    return [
        {"name": "get_selection",
         "description": "Currently selected objects with name, type and editable properties (location, rotation_euler in degrees, scale, hide_viewport, material.* and modifier.<name>.<param>).",
         "inputSchema": {"type": "object", "properties": {}},
         "outputSchema": {"type": "object", "properties": {"count": {"type": "number"}, "objects": {"type": "array", "items": obj_out}}}},
        {"name": "get_object_props", "description": "Editable properties of one object.",
         "inputSchema": {"type": "object", "properties": {"name": name}, "required": ["name"]},
         "outputSchema": {"type": "object", "properties": {"name": {"type": "string"}, "type": {"type": "string"}, "props": {"type": "object"}}}},
        {"name": "list_scene_objects", "description": "Objects of the active scene (capped).",
         "inputSchema": {"type": "object", "properties": {}},
         "outputSchema": {"type": "object", "properties": {"truncated": {"type": "boolean"}, "objects": {"type": "array", "items": {"type": "object", "properties": {"name": {"type": "string"}, "type": {"type": "string"}}}}}}},
        {"name": "set_object_property",
         "description": "Set one property of an object (undoable with Ctrl+Z; the user confirms the first write). Allowed: location, rotation_euler (degrees), scale (number = uniform), hide_viewport, material.base_color (\"#rrggbb\"), material.roughness, material.metallic (0..1), modifier.<ModifierName>.<param> (e.g. modifier.Subdivision.levels).",
         "inputSchema": {"type": "object", "properties": {"name": name, "property": {"type": "string"}, "value": {"type": "any"}}, "required": ["name", "property", "value"]}},
        {"name": "add_modifier",
         "description": "Add a modifier to an object. Undoable; the user confirms. Types: %s." % ", ".join(MODIFIERS),
         "inputSchema": {"type": "object", "properties": {"name": name, "type": {"type": "string"}}, "required": ["name", "type"]}},
    ] + ac.tool_specs()


class Backend:
    """What HostTools needs from the host application. tools.py implements it with bpy."""

    def selection(self) -> list[str]:
        return []

    def list_objects(self, limit: int) -> list[dict]:
        """[{"name", "type"}] of the active scene, at most `limit`."""
        return []

    def describe(self, name: str) -> dict | None:
        """{"name", "type", "props"} or None when there is no such object."""
        return None

    def modifier_type(self, name: str, modifier: str) -> str | None:
        """Type of the named modifier on the named object, None when absent."""
        return None

    def check_write(self, name: str, spec: dict) -> str:
        """'' when the property can be written now, else the reason (no material, wrong mode...)."""
        return ""

    def write(self, name: str, spec: dict, value: Any) -> Any:
        """Apply the (already validated) value. Must be undoable. Returns the stored JSON value."""
        raise NotImplementedError

    def add_modifier(self, name: str, mod_type: str) -> dict:
        """Add a modifier of a whitelisted type. Returns {"modifier": name}. Must be undoable."""
        raise NotImplementedError

    def check_create(self) -> str:
        """'' when new objects can be created now, else the reason (wrong mode...)."""
        return ""

    def create_assets(self, tool: str, params: dict) -> dict:
        """Build the validated asset call (build_house, build_props, add_primitive) into the "OpenUI
        Assets" collection. Must be undoable. Returns {"objects": [names], "collection": name}."""
        raise NotImplementedError


class HostTools:
    def __init__(self, backend: Backend) -> None:
        self.backend = backend
        # (text) -> Pending resolving True/False. None = no confirmation available: writes are refused.
        self.confirm: Callable[[str], Pending] | None = None
        self._approved = False
        self._created = 0   # objects created by asset tools in this generation

    def begin_generation(self) -> None:
        """A new generation starts: the next write asks again."""
        self._approved = False
        self._created = 0

    @property
    def approved(self) -> bool:
        return self._approved

    def tool_map(self) -> dict[str, Callable[[dict], Any]]:
        return {
            "get_selection": self.get_selection,
            "get_object_props": self.get_object_props,
            "list_scene_objects": self.list_scene_objects,
            "set_object_property": self.set_object_property,
            "add_modifier": self.add_modifier,
            "build_house": lambda a: self.create_assets("build_house", a),
            "build_props": lambda a: self.create_assets("build_props", a),
            "add_primitive": lambda a: self.create_assets("add_primitive", a),
        }

    # Queries

    def get_selection(self, _args: dict | None = None) -> Any:
        out = []
        for name in self.backend.selection()[:MAX_SELECTED]:
            d = self.backend.describe(name)
            if d is not None:
                out.append(d)
        return {"count": len(out), "objects": out}

    def get_object_props(self, args: dict) -> Any:
        name = args.get("name")
        if not valid_object_name(name):
            return ToolError("Invalid object name")
        d = self.backend.describe(name)
        if d is None:
            return ToolError("Object not found: %s" % name)
        return d

    def list_scene_objects(self, _args: dict | None = None) -> Any:
        objs = self.backend.list_objects(MAX_OBJECTS)
        return {"truncated": len(objs) >= MAX_OBJECTS, "objects": objs[:MAX_OBJECTS]}

    # Mutations

    def set_object_property(self, args: dict) -> Any:
        name = args.get("name")
        if not valid_object_name(name):
            return ToolError("Invalid object name")
        if self.backend.describe(name) is None:
            return ToolError("Object not found: %s" % name)
        spec = parse_property(args.get("property"))
        if "error" in spec:
            return ToolError(spec["error"])
        if spec["scope"] == "modifier":
            mtype = self.backend.modifier_type(name, spec["modifier"])
            if mtype is None:
                return ToolError("Modifier not found: %s" % spec["modifier"])
            pspec = modifier_param_spec(mtype, spec["param"])
            if pspec is None:
                return ToolError("Parameter %s is not allowed for %s modifiers" % (spec["param"], mtype))
            spec = {**spec, **pspec, "modifier_type": mtype}
        c = coerce_value(spec, args.get("value"), str(args.get("property")))
        if not c["ok"]:
            return ToolError(c["error"])
        why = self.backend.check_write(name, spec)
        if why != "":
            return ToolError(why)
        value = c["value"]
        text = "Set %s.%s = %s" % (name, spec["prop"], _show(value))
        return self._after_confirm(text, lambda: self._do_write(name, spec, value))

    def add_modifier(self, args: dict) -> Any:
        name = args.get("name")
        if not valid_object_name(name):
            return ToolError("Invalid object name")
        d = self.backend.describe(name)
        if d is None:
            return ToolError("Object not found: %s" % name)
        mtype = modifier_type_for(args.get("type"))
        if mtype is None:
            return ToolError("Modifier type not allowed (use one of: %s)" % ", ".join(MODIFIERS))
        if d.get("type") != "MESH":
            return ToolError("Modifiers of this kind can only be added to mesh objects")
        why = self.backend.check_write(name, {"scope": "add_modifier"})
        if why != "":
            return ToolError(why)
        text = "Add a %s modifier to %s" % (mtype, name)
        return self._after_confirm(text, lambda: self._do_add(name, mtype))

    def create_assets(self, tool: str, args: Any) -> Any:
        params, notes, err = ac.normalize(tool, args)
        if err:
            return ToolError(err)
        n = ac.object_count(tool, params)
        if n > ac.MAX_OBJECTS_PER_CALL:
            return ToolError("At most %d objects per call" % ac.MAX_OBJECTS_PER_CALL)
        if self._created + n > ac.MAX_OBJECTS_PER_GENERATION:
            return ToolError("Asset limit reached: at most %d objects per generation" % ac.MAX_OBJECTS_PER_GENERATION)
        why = self.backend.check_create()
        if why != "":
            return ToolError(why)
        return self._after_confirm(ac.describe(tool, params), lambda: self._do_create(tool, params, notes, n))

    def _do_create(self, tool: str, params: dict, notes: list, n: int) -> Any:
        try:
            r = self.backend.create_assets(tool, params)
        except Exception as exc:
            return ToolError(str(exc))
        self._created += len(r.get("objects", [])) or n
        out = {"ok": True, **r}
        if notes:
            out["notes"] = notes
        return out

    def _do_write(self, name: str, spec: dict, value: Any) -> Any:
        try:
            stored = self.backend.write(name, spec, value)
        except Exception as exc:  # backend failures become tool errors
            return ToolError(str(exc))
        return {"ok": True, "name": name, "property": spec["prop"], "value": stored}

    def _do_add(self, name: str, mtype: str) -> Any:
        try:
            r = self.backend.add_modifier(name, mtype)
        except Exception as exc:
            return ToolError(str(exc))
        return {"ok": True, "name": name, "type": mtype, **r}

    def _after_confirm(self, text: str, action: Callable[[], Any]) -> Any:
        """Run `action` now when this generation was approved, else after the user says yes.
        Returns the action's result or a Pending resolving with it (ToolError when declined)."""
        if self._approved:
            return action()
        if self.confirm is None:
            return ToolError("No confirmation available, write refused")
        answer = self.confirm(text)
        out = Pending()

        def settled() -> None:
            if answer.value is True:
                self._approved = True
                r = action()
                if isinstance(r, ToolError):
                    out.reject(r.message)
                else:
                    out.resolve(r)
            else:
                out.reject("The user declined this change")
        answer.add_done_callback(settled)
        return out


def _show(v: Any) -> str:
    if isinstance(v, list):
        return "[" + ", ".join(_show(x) for x in v) + "]"
    if isinstance(v, float):
        return "%.4g" % v
    return str(v)
