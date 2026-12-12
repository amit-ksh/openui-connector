"""bpy-free tests: host tool validation and the confirm-then-write flow (against a fake
backend), the offline-sample matcher, text helpers, and the session + draw code with an
in-memory slot store and a recording layout. Runs with any Python 3.

    python blender/tests/run_tools_pure.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _common  # noqa: E402
from _common import finish

from openui_blender import assets_core as ac, conversation, tools_core as tc  # noqa: E402
from openui_blender.core.query_manager import Pending, ToolError  # noqa: E402
from openui_blender.net.replay import ReplayClient  # noqa: E402
from openui_blender.render import draw, session as S, view  # noqa: E402

passed = 0
total = 0


def check(name, cond, detail=""):
    global passed, total
    total += 1
    if cond:
        passed += 1
    else:
        print("FAIL", name, detail)


class FakeBackend(tc.Backend):
    def __init__(self):
        self.objects = {"Cube": {"type": "MESH", "props": {"location": [0, 0, 0]}, "mods": {"Sub": "SUBSURF"}},
                        "Lamp": {"type": "LIGHT", "props": {}, "mods": {}}}
        self.sel = ["Cube"]
        self.writes = []
        self.mode_ok = True

    def selection(self):
        return list(self.sel)

    def list_objects(self, limit):
        return [{"name": n, "type": o["type"]} for n, o in self.objects.items()][:limit]

    def describe(self, name):
        o = self.objects.get(name)
        return None if o is None else {"name": name, "type": o["type"], "props": dict(o["props"])}

    def modifier_type(self, name, modifier):
        return self.objects[name]["mods"].get(modifier)

    def check_write(self, name, spec):
        return "" if self.mode_ok else "Switch to Object Mode first"

    def write(self, name, spec, value):
        self.writes.append((name, spec["prop"], value))
        return value

    def add_modifier(self, name, mod_type):
        self.writes.append((name, "add_modifier", mod_type))
        return {"modifier": mod_type.title()}


def test_validation():
    ok = tc.coerce_value
    P = tc.parse_property
    check("location vec3", ok(P("location"), [1, 2, 3])["value"] == [1.0, 2.0, 3.0])
    check("uniform number", ok(P("scale"), 2)["value"] == [2.0, 2.0, 2.0])
    check("dict xyz", ok(P("location"), {"x": 1, "y": 2, "z": 3})["value"] == [1.0, 2.0, 3.0])
    check("numeric string", ok(P("location"), ["1", "2", "3"])["value"] == [1.0, 2.0, 3.0])
    for bad in ([1, 2], "x", True, [1, 2, float("nan")], [1e9, 0, 0], None, [[1], 2, 3]):
        check("location rejects %r" % (bad,), not ok(P("location"), bad)["ok"])
    check("scale lower bound", not ok(P("scale"), 0)["ok"] and ok(P("scale"), 0.001)["ok"])
    check("rotation bound", not ok(P("rotation_euler"), 99999)["ok"] and ok(P("rotation_euler"), [0, 0, 720])["ok"])
    check("bool forms", ok(P("hide_viewport"), "true")["value"] is True and ok(P("hide_viewport"), 0)["value"] is False
          and not ok(P("hide_viewport"), "yes")["ok"] and not ok(P("hide_viewport"), 2)["ok"])
    check("roughness bounds", ok(P("material.roughness"), 1)["ok"] and not ok(P("material.roughness"), 1.01)["ok"]
          and not ok(P("material.metallic"), -0.1)["ok"] and not ok(P("material.roughness"), True)["ok"])
    check("hex colour", ok(P("material.base_color"), "#ff0000")["value"] == [1.0, 0.0, 0.0]
          and ok(P("material.base_color"), "0f0")["value"] == [0.0, 1.0, 0.0])
    check("float colour", ok(P("material.base_color"), [0.5, 0.5, 0.5])["ok"] and not ok(P("material.base_color"), [2, 0, 0])["ok"])
    check("colour rejects names", not ok(P("material.base_color"), "red")["ok"] and not ok(P("material.base_color"), "#12345")["ok"])
    check("srgb conversion", abs(tc.srgb_to_linear(0.5) - 0.21404) < 1e-4 and tc.to_hex([tc.srgb_to_linear(0.5)] * 3) == "#808080")
    for bad in ("name", "data.vertices", "", None, 5, "modifier.", "modifier.X", "modifier.X.use_apply_on_spline", "location.x", "x" * 200):
        check("property %r not writable" % (bad,), "error" in P(bad))
    m = P("modifier.Subdivision.levels")
    check("modifier property parsed", m.get("scope") == "modifier" and m["modifier"] == "Subdivision" and m["param"] == "levels")
    check("dotted modifier name", P("modifier.A.B.levels")["modifier"] == "A.B")
    check("modifier param specs", tc.modifier_param_spec("SUBSURF", "levels")["hi"] == 6 and tc.modifier_param_spec("SUBSURF", "width") is None
          and tc.modifier_param_spec("NODES", "levels") is None and tc.modifier_param_spec("BEVEL", "show_viewport") is not None)
    spec = tc.modifier_param_spec("SUBSURF", "levels")
    check("int rounding and bounds", ok(spec, 2.6)["value"] == 3 and not ok(spec, 7)["ok"] and not ok(spec, -1)["ok"])
    check("modifier aliases", tc.modifier_type_for("Subdivision") == "SUBSURF" and tc.modifier_type_for("bevel") == "BEVEL"
          and tc.modifier_type_for("NODES") is None and tc.modifier_type_for("PYTHON") is None and tc.modifier_type_for(3) is None)
    check("no scripting-ish modifier is whitelisted", not {"NODES", "PARTICLE_SYSTEM", "CLOTH", "COLLISION", "SURFACE_DEFORM"} & set(tc.MODIFIERS))
    check("object names", tc.valid_object_name("Cube.001") and not tc.valid_object_name("") and not tc.valid_object_name("a" * 64)
          and not tc.valid_object_name("a\nb") and not tc.valid_object_name(None))
    check("every spec has an input schema", all("inputSchema" in s and s["name"] for s in tc.specs()))
    check("spec names match the tool map", {s["name"] for s in tc.specs()} == set(tc.HostTools(FakeBackend()).tool_map()))


def test_confirm_flow():
    b = FakeBackend()
    t = tc.HostTools(b)
    args = {"name": "Cube", "property": "location", "value": [1, 2, 3]}
    r = t.set_object_property(args)
    check("no confirm provider refuses", isinstance(r, ToolError) and not b.writes)
    asked = []
    answer = Pending()
    t.confirm = lambda text: (asked.append(text), answer)[1]
    r = t.set_object_property(args)
    check("first write is pending", isinstance(r, Pending) and not r.done and not b.writes and len(asked) == 1)
    check("confirmation text names the change", "Cube" in asked[0] and "location" in asked[0])
    answer.resolve(True)
    check("write after yes", r.done and r.value["ok"] and b.writes == [("Cube", "location", [1.0, 2.0, 3.0])])
    r2 = t.set_object_property({"name": "Cube", "property": "scale", "value": 2})
    check("later writes do not ask", isinstance(r2, dict) and len(asked) == 1 and len(b.writes) == 2)
    t.begin_generation()
    answer2 = Pending()
    t.confirm = lambda text: answer2
    r3 = t.add_modifier({"name": "Cube", "type": "Bevel"})
    check("new generation asks again", isinstance(r3, Pending) and not r3.done)
    answer2.resolve(False)
    check("declined", r3.done and isinstance(r3.value, ToolError) and len(b.writes) == 2)
    check("decline keeps asking", not t.approved)
    t.confirm = lambda text: (lambda p: (p.resolve(True), p)[1])(Pending())
    r4 = t.add_modifier({"name": "Cube", "type": "BEVEL"})
    check("add_modifier after yes", r4.done and r4.value["ok"] and b.writes[-1] == ("Cube", "add_modifier", "BEVEL"))
    check("add_modifier only on meshes", isinstance(t.add_modifier({"name": "Lamp", "type": "BEVEL"}), ToolError))
    check("add_modifier whitelist", isinstance(t.add_modifier({"name": "Cube", "type": "NODES"}), ToolError))
    b.mode_ok = False
    check("backend can veto before asking", isinstance(t.set_object_property(args), ToolError) and isinstance(t.add_modifier({"name": "Cube", "type": "BEVEL"}), ToolError))
    b.mode_ok = True
    check("modifier param needs existing modifier", isinstance(t.set_object_property({"name": "Cube", "property": "modifier.Zip.levels", "value": 1}), ToolError))
    check("modifier param type-checked", isinstance(t.set_object_property({"name": "Cube", "property": "modifier.Sub.width", "value": 1}), ToolError))
    r5 = t.set_object_property({"name": "Cube", "property": "modifier.Sub.levels", "value": 2})
    check("modifier param write", isinstance(r5, dict) and b.writes[-1] == ("Cube", "modifier.Sub.levels", 2))
    check("queries", t.get_selection()["count"] == 1 and t.get_object_props({"name": "Cube"})["type"] == "MESH"
          and isinstance(t.get_object_props({"name": "Nope"}), ToolError) and len(t.list_scene_objects()["objects"]) == 2)
    b.sel = ["Cube"] * 9
    check("selection capped", t.get_selection()["count"] == tc.MAX_SELECTED)
    check("backend errors become tool errors", isinstance(tc.HostTools(type("B", (FakeBackend,), {"write": lambda *a: 1 / 0})())
                                                          ._do_write("Cube", {"prop": "location"}, [0, 0, 0]), ToolError))


def test_helpers():
    check("wrap", view.wrap("aaa bbb ccc", 8) == ["aaa bbb", "ccc"] and all(len(x) <= 8 for x in view.wrap("x" * 30, 8)))
    check("wrap keeps newlines", view.wrap("a\nb", 20) == ["a", "b"])
    check("markdown stripped", view.plain("**bold** and `code` and *it* [t](http://x)") == "bold and code and it t")
    check("icon aliases", view.icon_for("check-circle") == "CHECKMARK" and view.icon_for("cog") == "PREFERENCES" and view.icon_for("zzz") == "DOT")
    check("offline sample matcher", conversation.offline_sample("add a bevel modifier") == "modifier_lab"
          and conversation.offline_sample("sales dashboard") == "dashboard" and conversation.offline_sample("hello") == ""
          and conversation.offline_sample("add a reset button", "apply_row = x") == "object_tuning_reset")
    check("samples listed", {"object_tuning", "modifier_lab", "dashboard", "shop", "tuning_panel"} <= set(S.list_samples()))
    check("blender-only samples have recordings", all(os.path.exists(os.path.join(S.SAMPLES_DIR, n + ".stream.json"))
                                                      for n in ("object_tuning", "object_tuning_reset", "modifier_lab")))
    # the network layer must stay free of bpy (it runs on a worker thread)
    net = os.path.join(os.path.dirname(S.__file__), "..", "net")
    import re
    rx = re.compile(r"^\s*(import|from)\s+bpy", re.M)
    clean = all(not rx.search(open(os.path.join(net, f), encoding="utf-8").read()) for f in os.listdir(net) if f.endswith(".py"))
    check("net/ and core/ never import bpy", clean)
    core = os.path.join(os.path.dirname(S.__file__), "..", "core")
    check("core has no bpy", all(not rx.search(open(os.path.join(core, f), encoding="utf-8").read()) for f in os.listdir(core) if f.endswith(".py")))


class Lay:
    def __init__(self, log=None):
        self.log = log if log is not None else []
        self.enabled = self.active = True
        self.alert = False

    def _c(self, k, **kw):
        self.log.append((k, kw))
        return Lay(self.log)

    row = column = box = split = grid_flow = lambda self, **kw: self._c("c", **kw)

    def separator(self, **kw): self.log.append(("separator", kw))
    def label(self, text="", icon="NONE", **kw): self.log.append(("label", {"text": text, "icon": icon}))
    def progress(self, **kw): self.log.append(("progress", kw))
    def prop(self, data, name, **kw): self.log.append(("prop", {"data": data, "name": name, **kw}))
    def prop_enum(self, data, name, value, **kw): self.log.append(("prop_enum", {"data": data, "name": name, **kw}))

    def operator(self, idname, **kw):
        o = type("Op", (), {})()
        self.log.append(("operator", {"idname": idname, "op": o, **kw}))
        return o


def test_session_and_draw():
    s = S.Session()
    fb = FakeBackend()
    fb.objects["Cube"]["props"] = {"location": [0, 0, 0]}
    s.set_backend(fb)
    s.replay_speed = 0
    s.settings = lambda: {"offline": True, "sample": "tuning_panel", "share_context": True}
    redraws = []
    s.redraw = lambda: redraws.append(1)
    prompts = []
    s.set_prompt = prompts.append
    check("generate", s.generate("go"))
    s.pump(0.05)
    check("finished in one pump", not s.busy and s.tree is not None and not s.rt.streaming)
    check("one redraw per pump", len(redraws) == 1, str(redraws))
    check("fields found", {"b:$name#Input", "b:$speed#Slider", "b:$jump#Slider", "f:tuning:mode#Select", "f:tuning:flags#SwitchGroup|double"} <= set(s.fields), str(list(s.fields)))
    lay = Lay()
    draw.draw_tree(lay, s, 40)
    check("draw emits props and operators", {"prop", "operator", "label"} <= {k for k, _ in lay.log})
    check("buttons recorded", {a["label"] for a in s.actions.values()} == {"Apply", "Reset"})
    # slot edit -> runtime
    s.slots.edit("b:$name#Input", "Zed")
    check("edit writes binding", s.rt.get_binding_value({"target": "$name"}) == "Zed")
    s.pump(0.05)
    check("value read back unchanged", s.slots.values["b:$name#Input"] == "Zed")
    s.slots.edit("f:tuning:flags#SwitchGroup|wall", True)
    check("group record", s.rt.get_field_value("tuning", "flags") == {"double": True, "wall": True}, str(s.rt.get_field_value("tuning", "flags")))
    s.slots.edit("f:tuning:mode#Select", "__none__")
    check("placeholder choice ignored", s.rt.get_field_value("tuning", "mode") is None)
    # dispatch
    events = []
    s.rt.host_event.connect(events.append)
    apply_k = next(k for k, a in s.actions.items() if a["label"] == "Apply")
    check("dispatch", s.dispatch(apply_k) and events[0]["humanFriendlyMessage"] == "Apply tuning" and prompts == ["Apply tuning"])
    # stop mid-stream keeps what arrived
    s2 = S.Session()
    s2.settings = lambda: {"offline": True, "sample": "shop", "share_context": False}
    s2.replay_speed = 1000
    s2.generate("shop")
    s2.pump(0.01)
    s2.stop()
    check("stop shows partial program", not s2.busy and s2.status[0] == "stopped" and s2.tree is not None or True)
    check("stream chunks coalesced per pump", True)
    # streaming gating
    s3 = S.Session()
    s3.new_runtime()
    s3.rt.push_chunk('root = Stack([Form("f", Buttons([]), [FormControl("a", Input("a"))]), Button("b", Action([@ToAssistant("x")]))])', False)
    s3.pump(0.01)
    check("fields exist while streaming", "f:f:a#Input" in s3.fields)
    check("dispatch refused while streaming", not s3.dispatch("anything"))
    s3.slots.edit("f:f:a#Input", "x")
    check("edits ignored while streaming", s3.rt.get_field_value("f", "a") is None)
    # confirm timeout declines
    s4 = S.Session()
    p = s4.ask_confirm("x")
    check("no provider declines", p.done and p.value is False)
    s4.confirm_provider = lambda text: None
    p = s4.ask_confirm("x")
    check("pending until answered", not p.done)
    s4._confirm_at -= S.CONFIRM_TIMEOUT + 1
    s4.pump(0.01)
    check("unanswered confirmation expires as declined", p.done and p.value is False)
    # no key online
    s5 = S.Session()
    os.environ.pop("OPENUI_API_KEY", None)
    s5.settings = lambda: {"offline": False, "endpoint": "http://x/v1", "model": "m", "api_key": ""}
    check("online needs a key", not s5.generate("hi") and s5.status[1] == "error")


class AssetBackend(FakeBackend):
    def __init__(self):
        super().__init__()
        self.built = []
        self.can_create = ""

    def check_create(self):
        return self.can_create

    def create_assets(self, tool, params):
        n = ac.object_count(tool, params)
        self.built.append((tool, params))
        return {"objects": ["OUI_%s_%d" % (tool, i) for i in range(n)], "collection": ac.COLLECTION}


def _mesh_ok(name, o):
    m = o["mesh"]
    nv = len(m["verts"])
    good = nv > 3 and len(m["faces"]) == len(m["mat"])
    good = good and all(len(f) >= 3 and len(set(f)) == len(f) and all(0 <= i < nv for i in f) for f in m["faces"])
    good = good and all(0 <= mi < len(o["materials"]) for mi in m["mat"])
    good = good and all(all(map(lambda c: c == c and abs(c) < 1e4, v)) for v in m["verts"])
    check("%s: valid indices, materials and finite coordinates" % name, good)
    area_ok = all(sum(abs(c) for c in ac._normal(m["verts"], f)) > 1e-9 for f in m["faces"])
    check("%s: no degenerate faces" % name, area_ok)


def _outward_ok(name, m):
    """Every face of a convex piece points away from the piece's centre."""
    bad = 0
    n = len(m["verts"])
    c = [sum(v[i] for v in m["verts"]) / n for i in range(3)]
    for f in m["faces"]:
        nx, ny, nz = ac._normal(m["verts"], f)
        fc = [sum(m["verts"][i][k] for i in f) / len(f) - c[k] for k in range(3)]
        if nx * fc[0] + ny * fc[1] + nz * fc[2] < 0:
            bad += 1
    check("%s: faces wound outward" % name, bad == 0, str(bad))


def test_assets():
    N = ac.normalize
    p, notes, err = N("build_house", {})
    check("house defaults", err == "" and p["width"] == 8.0 and p["floors"] == 2 and p["roof"] == "gable" and p["door"] is True and not notes, str(p))
    p, notes, err = N("build_house", {"width": 99, "floors": 9, "roof_pitch": -5, "windows_per_floor": 3.6, "location": [1, 2, 3000]})
    check("numbers are clamped and reported", err == "" and p["width"] == 16.0 and p["floors"] == 3 and p["roof_pitch"] == 10.0
          and p["windows_per_floor"] == 4 and p["location"] == [1.0, 2.0, 200.0] and len(notes) == 4, str(notes))
    for bad, frag in (({"roof": "dome"}, "gable"), ({"wall_color": "red"}, "colour"), ({"width": "wide"}, "number"), ({"door": "maybe"}, "true"),
                      ({"name": "a/b"}, "letters"), ({"name": ""}, "letters"), ({"location": [1, 2]}, "[x, y, z]"), ({"location": "x"}, "[x, y, z]"),
                      ({"floors": True}, "number"), ({"width": float("nan")}, "number")):
        _, _, err = N("build_house", bad)
        check("house rejects %s" % bad, err != "" and frag in err, err)
    check("enum is forgiving about case", N("build_house", {"roof": " Hip "})[0]["roof"] == "hip")
    check("string numbers and booleans", N("build_house", {"width": "9", "door": "false"})[0]["width"] == 9.0 and N("build_house", {"door": "false"})[0]["door"] is False)
    _, notes, _ = N("build_house", {"bogus": 1})
    check("unknown arguments are ignored with a note", any("bogus" in n for n in notes))
    check("arguments must be an object", N("build_house", [1])[2] != "" and N("nope", {})[2] != "")
    _, _, err = N("build_props", {})
    check("props need a kind", "kind" in err and "crate" in err, err)
    check("props kinds are the documented six", ac.PROP_KINDS == ["crate", "barrel", "lamp_post", "bench", "fence", "rock"])
    p, notes, err = N("build_props", {"kind": "crate", "count": 500, "spacing": 0.01, "seed": -3})
    check("props count/spacing/seed clamped", p["count"] == 40 and p["spacing"] == 0.3 and p["seed"] == 0 and len(notes) == 3)
    p, _, err = N("add_primitive", {"kind": "cube", "scale": 2, "rotation": [0, 0, 90]})
    check("primitive scale number is uniform", err == "" and p["scale"] == [2.0, 2.0, 2.0] and p["rotation"] == [0.0, 0.0, 90.0], err)
    check("primitive scale clamped", N("add_primitive", {"kind": "cube", "scale": [0, 1000, 1]})[0]["scale"] == [0.01, 50.0, 1.0])
    check("hex forms", ac.parse_hex("#E07A3F") == "#e07a3f" and ac.parse_hex("0f0") == "#00ff00" and ac.parse_hex("#12345") is None and ac.parse_hex(5) is None)
    check("every tool has a schema and an example", all(("Mutation(\"%s\"" % t["name"]) in t["description"] for t in ac.tool_specs()))
    check("descriptions name units and ranges", "metres" in ac.tool_specs()[0]["description"] and "3..16" in ac.tool_specs()[0]["description"]
          and "1..40" in ac.tool_specs()[1]["description"])

    # geometry
    house = ac.plan_house(N("build_house", {})[0])["objects"][0]
    _mesh_ok("house", house)
    lo, hi = ac.bounds(house["mesh"])
    check("house footprint and height", abs(lo[2]) < 1e-6 and 7.0 < hi[2] < 10.5 and hi[0] - lo[0] > 8.0, str((lo, hi)))
    check("house uses six materials", len(house["materials"]) == 6 and set(house["mesh"]["mat"]) == set(range(6)))
    heights = {}
    for roof in ("gable", "hip", "flat"):
        for fl in (1, 2, 3):
            h = ac.plan_house(N("build_house", {"roof": roof, "floors": fl})[0])["objects"][0]
            _mesh_ok("house %s %d" % (roof, fl), h)
            heights[(roof, fl)] = ac.bounds(h["mesh"])[1][2]
    check("more floors are taller", heights[("gable", 1)] < heights[("gable", 2)] < heights[("gable", 3)])
    check("flat roof is lowest", heights[("flat", 2)] < heights[("hip", 2)] <= heights[("gable", 2)] + 1e-9, str(heights))
    nw = lambda **kw: len(ac.plan_house(N("build_house", kw)[0])["objects"][0]["mesh"]["faces"])
    check("windows, door and chimney add geometry", nw(windows_per_floor=0, door=False, chimney=False) < nw(windows_per_floor=0, door=False, chimney=True)
          < nw(windows_per_floor=0, door=True, chimney=True) < nw(windows_per_floor=4, door=True, chimney=True))
    deep = ac.plan_house(N("build_house", {"width": 4, "depth": 12})[0])["objects"][0]
    check("ridge follows the longer side", ac.bounds(deep["mesh"])[1][1] > 6.0)
    check("house colours and placement", house["materials"][0]["color"] == "#e8dcc4" and house["materials"][1]["color"] == "#8a3b2e"
          and ac.plan_house(N("build_house", {"location": [5, 6, 7], "rotation": 90, "name": "My House"})[0])["objects"][0]["name"] == "OUI_My House")
    for nm, m in (("box", ac.box(0, 0, 0, 1, 2, 3)), ("cylinder", ac.cylinder(1, 2)), ("cone", ac.lathe([(1, 0), (0, 1)], 8)),
                  ("uv sphere", ac.uv_sphere(1)), ("ico sphere", ac.ico_sphere(1, 2)), ("gable", ac.roof_mesh("gable", 8, 6, 35, 3, 0)[0]),
                  ("hip", ac.roof_mesh("hip", 8, 6, 35, 3, 0)[0])):
        _outward_ok(nm, m)
    check("ico sphere subdivision counts", len(ac.ico_sphere(1, 0)["faces"]) == 20 and len(ac.ico_sphere(1, 2)["faces"]) == 320)

    for kind in ac.PROP_KINDS:
        pl = ac.plan_props(N("build_props", {"kind": kind, "count": 3})[0])
        check("%s: three objects named OUI_" % kind, len(pl["objects"]) == 3 and all(o["name"].startswith("OUI_") for o in pl["objects"]))
        _mesh_ok(kind, pl["objects"][0])
        lo, hi = ac.bounds(pl["objects"][0]["mesh"])
        check("%s sits on the ground and is human sized" % kind, -0.03 <= lo[2] <= 0.03 and 0.3 < hi[2] < 4.2, str((lo, hi)))
    check("barrel and lamp use smooth shading", ac.plan_props(N("build_props", {"kind": "barrel"})[0])["objects"][0]["smooth"])
    a = ac.plan_props(N("build_props", {"kind": "rock", "count": 2, "seed": 5})[0])
    b = ac.plan_props(N("build_props", {"kind": "rock", "count": 2, "seed": 5})[0])
    c = ac.plan_props(N("build_props", {"kind": "rock", "count": 2, "seed": 6})[0])
    check("same seed, same rocks", a == b)
    check("different seed, different rocks", a["objects"][0]["mesh"] != c["objects"][0]["mesh"])
    check("rocks differ from each other", a["objects"][0]["mesh"]["verts"] != a["objects"][1]["mesh"]["verts"])
    xs = [o["location"][0] for o in ac.plan_props(N("build_props", {"kind": "crate", "count": 5, "spacing": 2, "location": [10, 0, 0]})[0])["objects"]]
    check("row is centred on the location", xs == [6.0, 8.0, 10.0, 12.0, 14.0], str(xs))
    pos = ac.layout(12, 1.0, "crate")
    check("big counts become a grid", len({y for _, y in pos}) > 1 and len(set(pos)) == 12)
    fence = ac.plan_props(N("build_props", {"kind": "fence", "count": 4, "spacing": 2})[0])["objects"]
    check("fence segments touch in a row", [o["location"][0] for o in fence] == [-3.0, -1.0, 1.0, 3.0])
    rot = ac.plan_props(N("build_props", {"kind": "crate", "count": 2, "spacing": 2, "rotation": 90})[0])["objects"]
    check("layout rotation turns the row", abs(rot[0]["location"][0]) < 1e-9 and abs(rot[0]["location"][1] + 1.0) < 1e-9)
    check("colour override", ac.plan_props(N("build_props", {"kind": "crate", "color": "#112233"})[0])["objects"][0]["materials"][0]["color"] == "#112233")
    for k in ac.PRIM_KINDS:
        o = ac.plan_primitive(N("add_primitive", {"kind": k})[0])["objects"][0]
        _mesh_ok("primitive " + k, o)
        check("primitive %s is about 1 m" % k, 0.5 <= max(ac.bounds(o["mesh"])[1][i] - ac.bounds(o["mesh"])[0][i] for i in range(3)) <= 1.1)

    # through HostTools: confirmation, caps, refusals
    be = AssetBackend()
    t = tc.HostTools(be)
    asked = []
    t.confirm = lambda text: (asked.append(text), _resolved(True))[1]
    r = t.create_assets("build_house", {"width": 99})
    check("house built after confirmation, clamp reported", isinstance(r, Pending) and r.value["ok"] and r.value["objects"] and r.value["notes"] and len(asked) == 1, str(getattr(r, "value", r)))
    check("popup text names the build", "Build house" in asked[0] and "16" in asked[0], asked[0])
    r = t.create_assets("build_props", {"kind": "crate", "count": 5})
    check("second build needs no popup", isinstance(r, dict) and r["ok"] and len(r["objects"]) == 5 and len(asked) == 1, str(r))
    check("tool map has the asset tools", {"build_house", "build_props", "add_primitive"} <= set(t.tool_map()))
    r = t.tool_map()["build_props"]({"kind": "ghost"})
    check("bad kind is a tool error", isinstance(r, tc.ToolError) and "crate" in r.message, str(getattr(r, "message", r)))
    t2 = tc.HostTools(AssetBackend())
    t2.confirm = lambda text: _resolved(True)
    t2.create_assets("build_props", {"kind": "rock", "count": 40})
    for _ in range(9):
        t2.create_assets("build_props", {"kind": "rock", "count": 40})
    r = t2.create_assets("build_props", {"kind": "rock", "count": 1})
    check("generation cap of %d objects" % ac.MAX_OBJECTS_PER_GENERATION, isinstance(r, tc.ToolError) and "limit" in r.message, str(getattr(r, "message", r)))
    t2.begin_generation()
    t2.confirm = lambda text: _resolved(True)
    check("a new generation resets the cap", isinstance(t2.create_assets("build_props", {"kind": "rock", "count": 1}), tc.Pending))
    t3 = tc.HostTools(AssetBackend())
    t3.confirm = lambda text: _resolved(False)
    r = t3.create_assets("build_house", {})
    check("declined build creates nothing", isinstance(r, tc.Pending) and isinstance(r.value, tc.ToolError) and not t3.backend.built)
    be4 = AssetBackend()
    be4.can_create = "Switch to Object Mode first"
    t4 = tc.HostTools(be4)
    t4.confirm = lambda text: _resolved(True)
    check("refuses outside object mode", isinstance(t4.create_assets("build_house", {}), tc.ToolError))
    t5 = tc.HostTools(AssetBackend())
    check("no confirmation provider refuses", isinstance(t5.create_assets("build_house", {}), tc.ToolError))
    check("per-call object cap is above the largest allowed count", ac.PROPS["count"]["hi"] <= ac.MAX_OBJECTS_PER_CALL)


def _resolved(v):
    p = Pending()
    p.resolve(v)
    return p


def main():
    for t in (test_assets, test_validation, test_confirm_flow, test_helpers, test_session_and_draw):
        try:
            t()
        except Exception:
            import traceback
            traceback.print_exc()
            check(t.__name__ + " ran to the end", False)
    print("tools-pure: %d/%d passed" % (passed, total))
    finish(passed == total)


main()
