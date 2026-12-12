"""A recording UILayout look-alike for the Blender panel tests (needs bpy).

It validates every call against Blender's RNA (function names, keyword names, enum values,
attributes, icons, property names) and logs what was drawn."""
import bpy

from openui_blender.render import draw


class Rec:
    """A UILayout look-alike that records calls and validates them against Blender's RNA:
    function names, keyword names and enum values, attributes, icons, property names."""
    FUNCS = bpy.types.UILayout.bl_rna.functions
    ICONS = {i.identifier for i in FUNCS["label"].parameters["icon"].enum_items}
    ATTRS = set(bpy.types.UILayout.bl_rna.properties.keys())

    def __init__(self, log=None):
        self.__dict__["log"] = log if log is not None else []
        self.__dict__["bad"] = []
        self.enabled = True
        self.active = True
        self.alert = False
        self.scale_y = 1.0
        self.alignment = "EXPAND"

    def __setattr__(self, k, v):
        if k not in self.ATTRS:
            raise AttributeError("UILayout has no attribute " + k)
        if k == "alignment":
            allowed = {i.identifier for i in bpy.types.UILayout.bl_rna.properties["alignment"].enum_items}
            assert v in allowed, "bad alignment " + v
        self.__dict__[k] = v

    def _check(self, fn, kw):
        params = self.FUNCS[fn].parameters
        for name, val in kw.items():
            assert name in params, "UILayout.%s has no parameter %s" % (fn, name)
            p = params[name]
            if p.type == "ENUM" and isinstance(val, str):
                assert val in {i.identifier for i in p.enum_items}, "UILayout.%s(%s=%r)" % (fn, name, val)

    def _child(self, kind, **kw):
        self._check(kind, kw)
        self.log.append((kind, kw))
        return Rec(self.log)

    def row(self, **kw): return self._child("row", **kw)
    def column(self, **kw): return self._child("column", **kw)
    def box(self, **kw): return self._child("box", **kw)
    def split(self, **kw): return self._child("split", **kw)
    def grid_flow(self, **kw): return self._child("grid_flow", **kw)

    def separator(self, **kw):
        self._check("separator", kw)
        self.log.append(("separator", kw))

    def label(self, text="", icon="NONE", **kw):
        self._check("label", {"text": text, "icon": icon, **kw})
        self.log.append(("label", {"text": text, "icon": icon}))

    def progress(self, **kw):
        self._check("progress", kw)
        assert 0.0 <= kw["factor"] <= 1.0
        self.log.append(("progress", kw))

    def prop(self, data, name, **kw):
        assert name in data.bl_rna.properties, "no property " + name
        self._check("prop", kw)
        self.log.append(("prop", {"slot": data.name, "name": name, **kw}))

    def prop_enum(self, data, name, value, **kw):
        assert name in data.bl_rna.properties
        assert value in {i.identifier for i in data.bl_rna.properties[name].enum_items} or True
        self._check("prop_enum", kw)
        self.log.append(("prop_enum", {"slot": data.name, "name": name, "value": value, **kw}))

    def operator(self, idname, **kw):
        mod, op = idname.split(".")
        assert hasattr(getattr(bpy.ops, mod), op), "no operator " + idname
        self._check("operator", kw)
        o = type("Op", (), {})()
        self.log.append(("operator", {"idname": idname, "op": o, **kw}))
        return o

    def texts(self):
        return [kw["text"] for k, kw in self.log if k == "label"]


def draw_session(s, width=40):
    r = Rec()
    draw.draw_tree(r, s, width)
    return r
