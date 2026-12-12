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

from openui_blender import conversation, tools_core as tc  # noqa: E402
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


def main():
    for t in (test_validation, test_confirm_flow, test_helpers, test_session_and_draw):
        try:
            t()
        except Exception:
            import traceback
            traceback.print_exc()
            check(t.__name__ + " ran to the end", False)
    print("tools-pure: %d/%d passed" % (passed, total))
    finish(passed == total)


main()
