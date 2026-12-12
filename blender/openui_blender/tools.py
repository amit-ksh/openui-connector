"""Blender side of the host tools: the `Backend` that tools_core.HostTools drives, and the
undoable operator that performs every scene write.

Reads use `bpy.data` directly. Writes never happen here: `BlenderBackend.write` and
`add_modifier` call `bpy.ops.openui.apply_write`, an operator with `{'REGISTER', 'UNDO'}`,
so Ctrl+Z reverts them (inside another undoable operator, such as `openui.dispatch`, the
outer operator owns the undo step). The operator re-validates its payload with the same
pure functions, so it cannot be used to reach anything outside the whitelist.

No `from __future__ import annotations`: Blender reads real annotation objects.
"""
import json
import math

import bpy
from bpy.props import StringProperty
from bpy.types import Operator

from . import tools_core as tc

DEFAULT_MODIFIER_NAMES = {"SUBSURF": "Subdivision", "BEVEL": "Bevel", "SOLIDIFY": "Solidify", "DECIMATE": "Decimate",
                          "WIREFRAME": "Wireframe", "DISPLACE": "Displace", "ARRAY": "Array"}
MAX_PROPS = 40
_last = {"result": None, "error": ""}


def _round(v, n=4):
    return round(float(v), n)


def _scene_object(name):
    scene = bpy.context.scene
    return scene.objects.get(name) if scene is not None else None


def _principled(obj):
    mat = getattr(obj, "active_material", None)
    if mat is None or mat.node_tree is None:
        return None
    for n in mat.node_tree.nodes:
        if n.type == "BSDF_PRINCIPLED":
            return n
    return None


def _in_object_mode():
    return bpy.context.mode == "OBJECT"


def read_props(obj):
    """Whitelisted properties of an object as {name: json value} (same names set_object_property takes)."""
    props = {"location": [_round(x) for x in obj.location]}
    if obj.rotation_mode not in ("QUATERNION", "AXIS_ANGLE"):
        props["rotation_euler"] = [_round(math.degrees(x), 3) for x in obj.rotation_euler]
    props["scale"] = [_round(x) for x in obj.scale]
    props["hide_viewport"] = bool(obj.hide_viewport)
    node = _principled(obj)
    if node is not None:
        props["material.base_color"] = tc.to_hex(node.inputs["Base Color"].default_value)
        props["material.roughness"] = _round(node.inputs["Roughness"].default_value)
        props["material.metallic"] = _round(node.inputs["Metallic"].default_value)
    for m in obj.modifiers:
        if m.type not in tc.MODIFIERS or len(props) >= MAX_PROPS:
            continue
        for param in list(tc.MODIFIERS[m.type]) + list(tc.MODIFIER_COMMON):
            v = getattr(m, param)
            props["modifier.%s.%s" % (m.name, param)] = bool(v) if isinstance(v, bool) else (int(v) if isinstance(v, int) else _round(v))
    return props


class BlenderBackend(tc.Backend):
    def selection(self):
        return [o.name for o in bpy.context.view_layer.objects if o.select_get()]

    def list_objects(self, limit):
        scene = bpy.context.scene
        return [{"name": o.name, "type": o.type} for o in list(scene.objects)[:limit]] if scene else []

    def describe(self, name):
        obj = _scene_object(name)
        if obj is None:
            return None
        return {"name": obj.name, "type": obj.type, "props": read_props(obj),
                "modifiers": [{"name": m.name, "type": m.type} for m in obj.modifiers][:20]}

    def modifier_type(self, name, modifier):
        obj = _scene_object(name)
        m = obj.modifiers.get(modifier) if obj is not None else None
        return m.type if m is not None else None

    def check_write(self, name, spec):
        obj = _scene_object(name)
        if obj is None:
            return "Object not found: %s" % name
        if not _in_object_mode():
            return "Switch to Object Mode first"
        if spec.get("prop") == "rotation_euler" and obj.rotation_mode in ("QUATERNION", "AXIS_ANGLE"):
            return "The object does not use Euler rotation"
        if str(spec.get("prop", "")).startswith("material."):
            if _principled(obj) is None:
                return "The object has no active material with a Principled BSDF"
        return ""

    def write(self, name, spec, value):
        return self._run({"op": "set", "name": name, "prop": spec["prop"], "value": value})

    def add_modifier(self, name, mod_type):
        return self._run({"op": "add_modifier", "name": name, "type": mod_type})

    @staticmethod
    def _run(payload):
        _last["result"], _last["error"] = None, ""
        try:
            r = bpy.ops.openui.apply_write("EXEC_DEFAULT", payload=json.dumps(payload))
        except RuntimeError as exc:  # poll failed (wrong mode) or the operator raised
            raise RuntimeError(_last["error"] or str(exc).strip().splitlines()[-1])
        if "FINISHED" not in r:
            raise RuntimeError(_last["error"] or "The change was not applied")
        return _last["result"]


def perform(payload):
    """Validate and apply one write. Returns the stored JSON value (set) or {"modifier": name}
    (add_modifier); raises ValueError with a user-facing message on any rejection."""
    op = payload.get("op")
    name = payload.get("name")
    if not tc.valid_object_name(name):
        raise ValueError("Invalid object name")
    obj = _scene_object(name)
    if obj is None:
        raise ValueError("Object not found: %s" % name)
    if op == "add_modifier":
        mtype = tc.modifier_type_for(payload.get("type"))
        if mtype is None or obj.type != "MESH":
            raise ValueError("Modifier type not allowed")
        m = obj.modifiers.new(name=DEFAULT_MODIFIER_NAMES.get(mtype, mtype.title()), type=mtype)
        return {"modifier": m.name}
    if op != "set":
        raise ValueError("Unknown operation")
    spec = tc.parse_property(payload.get("prop"))
    if "error" in spec:
        raise ValueError(spec["error"])
    mod = None
    if spec["scope"] == "modifier":
        mod = obj.modifiers.get(spec["modifier"])
        if mod is None:
            raise ValueError("Modifier not found: %s" % spec["modifier"])
        pspec = tc.modifier_param_spec(mod.type, spec["param"])
        if pspec is None:
            raise ValueError("Parameter %s is not allowed for %s modifiers" % (spec["param"], mod.type))
        spec = {**spec, **pspec}
    c = tc.coerce_value(spec, payload.get("value"), str(payload.get("prop")))
    if not c["ok"]:
        raise ValueError(c["error"])
    v = c["value"]
    p = spec["prop"]
    if mod is not None:
        setattr(mod, spec["param"], v)
        return v
    if p == "location":
        obj.location = v
    elif p == "rotation_euler":
        obj.rotation_euler = [math.radians(x) for x in v]
    elif p == "scale":
        obj.scale = v
    elif p == "hide_viewport":
        obj.hide_viewport = v
    else:
        node = _principled(obj)
        if node is None:
            raise ValueError("The object has no active material with a Principled BSDF")
        if p == "material.base_color":
            node.inputs["Base Color"].default_value = [tc.srgb_to_linear(x) for x in v] + [1.0]
            return tc.to_hex([tc.srgb_to_linear(x) for x in v])
        node.inputs["Roughness" if p == "material.roughness" else "Metallic"].default_value = v
    return v


class OPENUI_OT_apply_write(Operator):
    """Apply one whitelisted scene change requested by the generated UI (undoable)"""
    bl_idname = "openui.apply_write"
    bl_label = "OpenUI: Apply Change"
    bl_options = {'REGISTER', 'UNDO', 'INTERNAL'}

    payload: StringProperty(options={'SKIP_SAVE', 'HIDDEN'})

    @classmethod
    def poll(cls, context):
        return context.mode == "OBJECT"

    def execute(self, context):
        try:
            _last["result"] = perform(json.loads(self.payload))
            _last["error"] = ""
        except (ValueError, TypeError) as exc:
            _last["error"] = str(exc)
            self.report({'WARNING'}, str(exc))
            return {'CANCELLED'}
        return {'FINISHED'}


CLASSES = (OPENUI_OT_apply_write,)


def register():
    for c in CLASSES:
        bpy.utils.register_class(c)


def unregister():
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)
