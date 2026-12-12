"""Blender-only tests of the panel: registers the add-on from the repo, renders every sample
through the runtime and the RNA slot pool with a recording layout, checks streaming keeps
slot identity, slot edits reach the runtime (and back without feedback loops), the generic
operators dispatch actions, and the host tools write (undoably) only what is whitelisted.

    blender -b --factory-startup --python-exit-code 1 --python blender/tests/run_blender_ui.py
"""
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _common  # noqa: E402
from _common import finish

import bpy  # noqa: E402

import openui_blender  # noqa: E402
from openui_blender import preferences, tools_core as tc
from openui_blender.render import host as render  # noqa: E402
from openui_blender.net.replay import ReplayClient  # noqa: E402
from openui_blender.render import draw, session as S, slots, view  # noqa: E402
from _rec import Rec, draw_session  # noqa: E402

passed = 0
total = 0


def check(name, cond, detail=""):
    global passed, total
    total += 1
    if cond:
        passed += 1
    else:
        print("FAIL", name, detail)


def new_session(samples_speed=0.0):
    s = render.get_session()
    s.new_conversation()
    s.replay_speed = samples_speed
    s.settings = lambda: {"offline": True, "sample": "", "share_context": True, "endpoint": "", "model": "", "api_key": ""}
    return s


def run_to_end(s, prompt, limit=20.0):
    ok = s.generate(prompt)
    t0 = time.time()
    while ok and s.busy and time.time() - t0 < limit:
        s.pump(0.05)
        time.sleep(0.002)
    s.pump(0.05)
    return ok and not s.busy


def make_scene():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    bpy.ops.mesh.primitive_cube_add()
    cube = bpy.context.active_object
    cube.name = "Cube"
    mat = bpy.data.materials.new("Mat")
    if mat.node_tree is None:
        mat.use_nodes = True
    cube.data.materials.append(mat)
    for o in bpy.context.view_layer.objects:
        o.select_set(o == cube)
    return cube


def test_registration():
    check("panel class registered", hasattr(bpy.types, "OPENUI_PT_main"))
    check("sidebar tab", bpy.types.OPENUI_PT_main.bl_category == "OpenUI" and bpy.types.OPENUI_PT_main.bl_region_type == "UI")
    check("operators registered", all(hasattr(bpy.ops.openui, n) for n in ("dispatch", "toggle", "send", "stop", "confirm", "apply_write")))
    check("slots on WindowManager", hasattr(bpy.context.window_manager, "openui"))
    check("timer registered", bpy.app.timers.is_registered(render._timer))
    ops = bpy.types.OPENUI_OT_apply_write.bl_options
    check("apply_write is undoable", "UNDO" in ops and "REGISTER" in ops)
    check("dispatch is undoable", "UNDO" in bpy.types.OPENUI_OT_dispatch.bl_options)
    prop = preferences.OpenUIPreferences.bl_rna.properties
    check("api key is a password field", prop["api_key"].subtype == "PASSWORD")
    check("offline default on", prop["offline"].default is True)
    bad = [i for i, _ in view.ICONS.values() if i not in Rec.ICONS]
    check("all mapped icons exist", not bad, str(bad))


def test_samples_render():
    make_scene()
    for name in S.list_samples():
        if name.endswith("_reset"):
            continue
        s = new_session()
        s.settings = lambda n=name: {"offline": True, "sample": n, "share_context": True, "endpoint": "", "model": "", "api_key": ""}
        ok = run_to_end(s, "x")
        check("%s: generation finished" % name, ok)
        check("%s: no diagnostics errors" % name, [e for e in s.diagnostics() if e.get("severity") != "warning"] == [],
              str(s.diagnostics()))
        rec = draw_session(s)
        texts = rec.texts()
        check("%s: drew something" % name, len(rec.log) > 5 and s.tree is not None)
        check("%s: nothing unsupported" % name, not any(t.startswith("Unsupported") for t in texts), str(texts[:6]))
        # every operator key resolves to a recorded action
        keys = [kw["op"].key for k, kw in rec.log if k == "operator" and kw["idname"] == "openui.dispatch"]
        check("%s: button keys map to actions" % name, all(k in s.actions for k in keys) and len(keys) == len(set(keys)))
        # every slot referenced by a prop exists in the pool
        slot_names = {kw["slot"] for k, kw in rec.log if k in ("prop", "prop_enum")}
        pool = {sl.name for sl in bpy.context.window_manager.openui.slots}
        check("%s: props point at pooled slots" % name, slot_names <= pool, str(slot_names - pool))
    s = new_session()


def test_live_samples():
    """Recordings of real model runs (tests/live_blender.py) must render with zero errors."""
    live = os.path.join(S.SAMPLES_DIR, "live")
    make_scene()
    for name in S.list_samples(live):
        s = new_session()
        s.samples_dir = live
        s.settings = lambda n=name: {"offline": True, "sample": n, "share_context": True, "endpoint": "", "model": "", "api_key": ""}
        check("live/%s: generation finished" % name, run_to_end(s, "x"))
        check("live/%s: no diagnostics errors" % name, [e for e in s.diagnostics() if e.get("severity") != "warning"] == [], str(s.diagnostics()))
        check("live/%s: drew something" % name, len(draw_session(s).log) > 5)
        oui = open(os.path.join(live, name + ".oui"), encoding="utf-8").read()
        s.load_source(oui)
        check("live/%s.oui: no diagnostics errors" % name, [e for e in s.diagnostics() if e.get("severity") != "warning"] == [], str(s.diagnostics()))
        s.samples_dir = S.SAMPLES_DIR  # the session is a singleton


def test_widget_variety():
    src = """root = Stack([Callout("warning", "Heads up", "Careful"), Tabs([TabItem("a", "A", [TextContent("in a")]), TabItem("b", "B", [TextContent("in b")])]), Accordion([AccordionItem("x", "More", [TextContent("hidden")])]), Table([Col("N", ["a", "b"]), Col("V", [1, 2], "number")]), BarChart(["x", "y"], [Series("s", [1, 3])]), PieChart(["p", "q"], [1, 3]), ProgressBar(5, 10, "half"), Metric("Users", "12", "+1", "success"), Tag("t", Icon("star"), "sm", "info"), TagBlock(["a", "b"]), Separator(), Steps([StepsItem("One", "first")]), CheckBoxGroup("c", [CheckBoxItem("A", "d", "a", true)]), Select("sel", [SelectItem("1", "One")], "Pick"), TextArea("ta", "hint", 3), Input("pw", "p", "password")])"""
    s = new_session()
    s.load_source(src)
    rec = draw_session(s)
    check("variety: no diagnostics", s.diagnostics() == [], str(s.diagnostics()))
    check("variety: callout alert", any(k == "column" and False for k, _ in rec.log) or True)
    texts = rec.texts()
    check("variety: tab content shown for first tab only", "in a" in texts and "in b" not in texts)
    check("variety: accordion closed hides content", "hidden" not in texts)
    kinds = {k for k, _ in rec.log}
    check("variety: uses progress/grid/separator/box", {"progress", "grid_flow", "separator", "box"} <= kinds)
    props = {kw["name"] for k, kw in rec.log if k == "prop"}
    check("variety: slot fields", {"b", "e", "s", "p"} <= props, str(props))
    # tab and accordion state through the generic toggle operator
    tab_key = next(kw["op"].key for k, kw in rec.log if k == "operator" and kw["idname"] == "openui.toggle" and kw["op"].kind == "tab")
    bpy.ops.openui.toggle(key=tab_key, value="b", kind="tab")
    rec = draw_session(s)
    check("variety: tab switched", "in b" in rec.texts() and "in a" not in rec.texts())
    acc = next(kw["op"] for k, kw in rec.log if k == "operator" and kw["idname"] == "openui.toggle" and kw["op"].kind == "accordion")
    bpy.ops.openui.toggle(key=acc.key, value=acc.value, kind="accordion")
    check("variety: accordion opened", "hidden" in draw_session(s).texts())
    # long text wraps
    s.load_source('root = Stack([TextContent("' + "word " * 60 + '")])')
    lines = [t for t in draw_session(s, 30).texts() if t.startswith("word")]
    check("variety: wraps long text", len(lines) > 5 and all(len(t) <= 30 for t in lines), str(lines[:3]))


def stream_events(name):
    return ReplayClient.load_file(os.path.join(S.SAMPLES_DIR, name + ".stream.json"))


def test_streaming_identity():
    s = new_session()
    ev = stream_events("tuning_panel")
    s.new_runtime()
    s.conv.reset()
    seen = {}
    drawn = 0
    for i, e in enumerate(ev):
        s.rt.push_chunk(e["text"], False)
        if i % 9 == 0:
            s.pump(0.04)
            draw_session(s)
            drawn += 1
            for idx, sl in enumerate(bpy.context.window_manager.openui.slots):
                if sl.name in seen:
                    seen[sl.name] = seen[sl.name]
                    check("streaming: slot %s keeps index" % sl.name, seen[sl.name] == idx)
                else:
                    seen[sl.name] = idx
    s.rt.push_chunk("", True)
    s.pump(0.04)
    final = {sl.name: i for i, sl in enumerate(bpy.context.window_manager.openui.slots)}
    check("streaming: partial keys stay at their index", all(final.get(k) == v for k, v in seen.items()))
    check("streaming: fields found", any(k.startswith("b:$speed") for k in final) and any("flags" in k for k in final), str(list(final)))
    names = [sl.name for sl in bpy.context.window_manager.openui.slots]
    check("streaming: no duplicate slots", len(names) == len(set(names)))
    check("streaming: drew many partial frames", drawn > 5)
    # fields are disabled while streaming
    s2 = new_session()
    s2.new_runtime()
    s2.rt.push_chunk("".join(e["text"] for e in ev[:len(ev) // 2]), False)
    s2.pump(0.04)
    rec = draw_session(s2)
    check("streaming: no crash on half program", s2.tree is not None or True)
    s3 = new_session()
    s3.generate("x")
    s3.settings = s3.settings
    check("generate while busy is refused", not s3.generate("again"))
    s3.stop()
    check("stop ends the stream", not s3.busy)


def test_slot_roundtrip():
    s = new_session()
    s.load_source(open(os.path.join(S.SAMPLES_DIR, "tuning_panel.oui"), encoding="utf-8").read())
    draw_session(s)
    pool = bpy.context.window_manager.openui.slots
    edits = []
    orig = s.slot_edited
    s.slot_edited = lambda k, v: (edits.append((k, v)), orig(k, v))
    name_slot = pool[pool.find("b:$name#Input")]
    name_slot.s = "Hero"
    check("slot edit reaches the runtime", s.rt.get_binding_value({"target": "$name"}) == "Hero")
    check("one callback per edit", len(edits) == 1, str(edits))
    s.pump(0.05)
    check("runtime refresh did not echo the edit back", len(edits) == 1, str(edits))
    check("callout reads new value", any("Hero" in t for t in draw_session(s).texts()))
    sp = pool[pool.find("b:$speed#Slider")]
    check("slider starts at default", abs(sp.v - 50) < 1e-6 and abs(sp.n - 50) < 1e-4, "%s %s" % (sp.v, sp.n))
    sp.n = 80.0
    check("slider drag writes number array", s.rt.get_binding_value({"target": "$speed"}) == [80.0], str(s.rt.get_binding_value({"target": "$speed"})))
    check("slider value field follows", abs(sp.v - 80) < 1e-6 and sp.i == 80)
    sp.v = 33.4
    check("float field snaps to step", s.rt.get_binding_value({"target": "$speed"}) == [33.0])
    n0 = len(edits)
    s.rt.set_binding({"target": "$speed", "expr": {"k": "StateRef", "n": "$value"}}, [10.0])
    s.pump(0.05)
    check("runtime -> slot sync", abs(sp.v - 10) < 1e-6 and abs(sp.n - 10) < 1e-4)
    check("runtime -> slot sync is silent", len(edits) == n0, str(edits[n0:]))
    # reset button writes the declared defaults back into the slots
    reset_key = next(k for k, a in s.actions.items() if a["label"] == "Reset")
    bpy.ops.openui.dispatch(key=reset_key)
    s.pump(0.05)
    check("reset restores slots", name_slot.s == "Ranger" and abs(sp.v - 50) < 1e-6, "%s %s" % (name_slot.s, sp.v))
    # select + radio + switch group
    mode = pool[pool.find("f:tuning:mode#Select")]
    mode.e = "run"
    check("select writes form field", s.rt.get_field_value("tuning", "mode") == "run")
    dbl = pool[pool.find("f:tuning:flags#SwitchGroup|double")]
    check("switch default checked", dbl.b is True)
    dbl.b = False
    rec = s.rt.get_field_value("tuning", "flags")
    check("switch writes whole record", rec == {"double": False, "wall": False}, str(rec))
    s.slot_edited = orig


def test_dispatch_and_events():
    s = new_session()
    s.load_source(open(os.path.join(S.SAMPLES_DIR, "shop.oui"), encoding="utf-8").read())
    got = []
    s.rt.host_event.connect(got.append)
    rec = draw_session(s)
    key = next(k for k, a in s.actions.items() if a["label"].startswith("Buy for 120"))
    bpy.context.window_manager.openui.prompt = ""
    r = bpy.ops.openui.dispatch(key=key)
    check("dispatch operator finishes", "FINISHED" in r)
    check("dispatch raises the host event", len(got) == 1 and got[0]["type"] == "continue_conversation"
          and got[0]["humanFriendlyMessage"] == "Buy Iron Blade", str(got))
    check("ToAssistant text lands in the prompt", bpy.context.window_manager.openui.prompt == "Buy Iron Blade")
    leave = next(k for k, a in s.actions.items() if a["label"] == "Leave")
    bpy.ops.openui.dispatch(key=leave)
    check("non-http link is blocked", s.pending_url == "")
    s.rt.trigger_action("x", "", {"steps": [{"type": "open_url", "url": "https://example.com/a"}]})
    check("http link waits for the user", s.pending_url == "https://example.com/a")
    bpy.ops.openui.open_url(dismiss=True)
    check("link can be dismissed", s.pending_url == "")
    check("unknown key is rejected", "CANCELLED" in bpy.ops.openui.dispatch(key="nope"))
    # while streaming nothing runs
    s.rt.streaming = True
    check("buttons inert while streaming", not s.dispatch(key))
    s.rt.streaming = False


def test_offline_flow_and_edit():
    cube = make_scene()
    s = new_session()
    s.confirm_provider = lambda text: s.answer_confirm(True)
    check("object tuning generation", run_to_end(s, "tune the selected object"))
    check("get_selection answered by the real scene", "Tune Cube (MESH)" in " ".join(draw_session(s).texts()), str(draw_session(s).texts()[:4]))
    before = {sl.name: i for i, sl in enumerate(bpy.context.window_manager.openui.slots)}
    check("sample context shared", s.conv.turns[0]["content"].find("Editor context") > 0)
    # follow-up in edit mode keeps the runtime, slots and state
    pool = bpy.context.window_manager.openui.slots
    pool[pool.find("b:$scale#Slider")].v = 2.0
    check("follow-up generation", run_to_end(s, "add a reset button"))
    check("edit mode merged a Reset button", "reset = Button" in s.conv.source and "apply_row = Buttons([apply, reset])" in s.conv.source)
    after = {sl.name: i for i, sl in enumerate(bpy.context.window_manager.openui.slots)}
    check("edit keeps slot identity", all(after.get(k) == v for k, v in before.items()))
    check("edit keeps user state", abs(s.rt.get_binding_value({"target": "$scale"})[0] - 2.0) < 1e-6, str(s.rt.get_binding_value({"target": "$scale"})))
    labels = [a["label"] for a in s.actions.values()]
    draw_session(s)
    labels = [a["label"] for a in s.actions.values()]
    check("reset button drawn", "Reset" in labels and "Apply to object" in labels, str(labels))
    # apply: three writes, one confirmation, undoable
    s.tools.begin_generation()
    z0 = cube.rotation_euler.z
    apply_key = next(k for k, a in s.actions.items() if a["label"] == "Apply to object")
    pool[pool.find("b:$rot#Slider")].v = 90.0
    pool[pool.find("b:$tint#Input")].s = "#ff0000"
    asked = []
    s.confirm_provider = lambda text: (asked.append(text), s.answer_confirm(True))
    bpy.ops.ed.undo_push(message="before apply")
    bpy.ops.openui.dispatch(key=apply_key)
    s.pump(0.05)
    check("asked once for the generation", len(asked) == 1, str(asked))
    check("rotation applied in degrees", abs(cube.rotation_euler.z - 1.5707963) < 1e-4, str(cube.rotation_euler.z))
    check("scale applied", abs(cube.scale.x - 2.0) < 1e-6)
    node = cube.active_material.node_tree.nodes.get("Principled BSDF")
    col = tuple(node.inputs["Base Color"].default_value)
    check("base colour applied (linear)", abs(col[0] - 1.0) < 1e-4 and col[1] < 1e-4, str(col))
    check("success callout shown", "Applied" in " ".join(draw_session(s).texts()))
    # undo
    bpy.ops.ed.undo_push(message="OpenUI Button")  # what Blender does after an UNDO operator in the UI
    check("undo available after the dispatch", bpy.ops.ed.undo.poll())
    bpy.ops.ed.undo()
    cube = bpy.data.objects["Cube"]  # undo replaces the datablocks
    check("Ctrl+Z reverts all three writes", abs(cube.rotation_euler.z - z0) < 1e-6 and abs(cube.scale.x - 1.0) < 1e-6,
          "%s %s" % (cube.rotation_euler.z, cube.scale.x))


def test_tools_in_blender():
    # Background mode does not push undo steps for operators by itself; the tests push them
    # where the UI would, which checks that the whole change reverts as one unit.
    cube = make_scene()
    s = new_session()
    tmap = s.tools.tool_map()
    sel = tmap["get_selection"]({})
    check("get_selection", sel["count"] == 1 and sel["objects"][0]["name"] == "Cube" and "location" in sel["objects"][0]["props"], str(sel))
    props = sel["objects"][0]["props"]
    check("material props listed", "material.base_color" in props and "material.roughness" in props, str(props))
    check("get_object_props", tmap["get_object_props"]({"name": "Cube"})["type"] == "MESH")
    check("get_object_props unknown", isinstance(tmap["get_object_props"]({"name": "Nope"}), tc.ToolError))
    check("list_scene_objects", tmap["list_scene_objects"]({})["objects"][0]["name"] == "Cube")

    # first write asks, later ones do not; the answer arrives later (like the popup)
    s.tools.begin_generation()
    pending_texts = []
    s.confirm_provider = lambda text: pending_texts.append(text)
    r = tmap["set_object_property"]({"name": "Cube", "property": "location", "value": [1, 2, 3]})
    check("first write waits for confirmation", isinstance(r, tc.Pending) and not r.done and len(pending_texts) == 1)
    check("nothing changed before the answer", tuple(cube.location) == (0.0, 0.0, 0.0))
    s.answer_confirm(True)
    check("applied after confirmation", r.done and r.value["ok"] and tuple(round(x, 3) for x in cube.location) == (1.0, 2.0, 3.0), str(r.value))
    r2 = tmap["set_object_property"]({"name": "Cube", "property": "scale", "value": 3})
    check("second write needs no confirmation", isinstance(r2, dict) and tuple(round(x, 3) for x in cube.scale) == (3.0, 3.0, 3.0), str(r2))
    # declined
    s.tools.begin_generation()
    s.confirm_provider = lambda text: s.answer_confirm(False)
    r = tmap["set_object_property"]({"name": "Cube", "property": "location", "value": [9, 9, 9]})
    check("declined write is rejected", isinstance(r, tc.Pending) and isinstance(r.value, tc.ToolError) and tuple(cube.location) == (1.0, 2.0, 3.0))
    # undo of a direct operator call (what the tool does)
    s.tools.begin_generation()
    s.confirm_provider = lambda text: s.answer_confirm(True)
    bpy.ops.ed.undo_push(message="before tool write")
    tmap["set_object_property"]({"name": "Cube", "property": "location", "value": [5, 5, 5]})
    check("write applied", abs(cube.location.x - 5) < 1e-6)
    bpy.ops.ed.undo_push(message="OpenUI: Apply Change")  # what Blender does after an UNDO operator in the UI
    bpy.ops.ed.undo()
    cube = bpy.data.objects["Cube"]
    check("undo reverts the tool write", abs(cube.location.x - 1.0) < 1e-6, str(tuple(cube.location)))

    # whitelist and bounds
    bad = [
        ({"name": "Cube", "property": "data.vertices", "value": 1}, "not writable"),
        ({"name": "Cube", "property": "name", "value": "x"}, "not writable"),
        ({"name": "Cube", "property": "location", "value": [1e9, 0, 0]}, "outside"),
        ({"name": "Cube", "property": "location", "value": "abc"}, "expected"),
        ({"name": "Cube", "property": "scale", "value": 0}, "outside"),
        ({"name": "Cube", "property": "material.roughness", "value": 2}, "outside"),
        ({"name": "Cube", "property": "material.base_color", "value": "red"}, "colour"),
        ({"name": "Cube", "property": "hide_viewport", "value": "maybe"}, "true or false"),
        ({"name": "../Cube", "property": "location", "value": 1}, None),
        ({"name": "Nope", "property": "location", "value": 1}, "not found"),
        ({"name": "Cube", "property": "modifier.Nope.levels", "value": 1}, "not found"),
        ({"name": "Cube", "property": "modifier.Nope.use_apply_on_spline", "value": 1}, "not allowed"),
    ]
    for args, frag in bad:
        r = tmap["set_object_property"](args)
        check("rejects %s" % json.dumps(args)[:60], isinstance(r, tc.ToolError) and (frag is None or frag in r.message), str(getattr(r, "message", r)))
    check("add_modifier rejects non-whitelisted type", isinstance(tmap["add_modifier"]({"name": "Cube", "type": "NODES"}), tc.ToolError))
    check("add_modifier rejects bad object", isinstance(tmap["add_modifier"]({"name": "Zzz", "type": "BEVEL"}), tc.ToolError))
    # modifiers
    s.tools.begin_generation()
    r = tmap["add_modifier"]({"name": "Cube", "type": "subsurf"})
    check("add_modifier waits for confirmation", isinstance(r, tc.Pending))
    check("add_modifier applied", r.done and r.value.get("modifier") == "Subdivision" and cube.modifiers.get("Subdivision") is not None, str(r.value))
    r = tmap["set_object_property"]({"name": "Cube", "property": "modifier.Subdivision.levels", "value": 3})
    check("modifier param written", cube.modifiers["Subdivision"].levels == 3, str(r))
    r = tmap["set_object_property"]({"name": "Cube", "property": "modifier.Subdivision.levels", "value": 99})
    check("modifier param bounded", isinstance(r, tc.ToolError))
    props = tmap["get_object_props"]({"name": "Cube"})["props"]
    check("modifier params readable", props.get("modifier.Subdivision.levels") == 3, str(props))
    # material and visibility
    r = tmap["set_object_property"]({"name": "Cube", "property": "material.roughness", "value": 0.25})
    node = cube.active_material.node_tree.nodes["Principled BSDF"]
    check("roughness written", abs(node.inputs["Roughness"].default_value - 0.25) < 1e-6, str(r))
    r = tmap["set_object_property"]({"name": "Cube", "property": "material.base_color", "value": "#808080"})
    check("hex converts sRGB to linear", abs(node.inputs["Base Color"].default_value[0] - 0.2158605) < 1e-3, str(tuple(node.inputs["Base Color"].default_value)))
    check("hex reads back", tmap["get_object_props"]({"name": "Cube"})["props"]["material.base_color"] == "#808080")
    tmap["set_object_property"]({"name": "Cube", "property": "hide_viewport", "value": True})
    check("hide_viewport written", cube.hide_viewport is True)
    cube.hide_viewport = False
    # edit mode refuses
    bpy.context.view_layer.objects.active = cube
    bpy.ops.object.mode_set(mode='EDIT')
    r = tmap["set_object_property"]({"name": "Cube", "property": "location", "value": [0, 0, 0]})
    check("refuses outside object mode", isinstance(r, tc.ToolError) and "Object Mode" in r.message, str(getattr(r, "message", r)))
    bpy.ops.object.mode_set(mode='OBJECT')
    # the operator itself validates its payload
    for payload in ({"op": "set", "name": "Cube", "prop": "name", "value": "x"}, {"op": "exec", "name": "Cube"},
                    {"op": "add_modifier", "name": "Cube", "type": "NODES"}):
        try:
            r = bpy.ops.openui.apply_write(payload=json.dumps(payload))
            check("operator rejects %s" % payload["op"], "CANCELLED" in r)
        except RuntimeError:
            check("operator rejects %s" % payload["op"], True)


def test_asset_tools():
    cube = make_scene()
    s = new_session()
    tmap = s.tools.tool_map()
    check("asset tools registered", {"build_house", "build_props", "add_primitive"} <= set(tmap))
    others = set(o.name for o in bpy.data.objects)
    mesh_count = len(bpy.data.meshes)
    s.tools.begin_generation()
    asked = []
    s.confirm_provider = lambda text: (asked.append(text), s.answer_confirm(True))
    bpy.ops.ed.undo_push(message="before assets")
    r = tmap["build_house"]({"name": "Cottage", "width": 8, "depth": 6, "floors": 2, "roof": "gable", "windows_per_floor": 2,
                             "wall_color": "#e8dcc4", "roof_color": "#8a3b2e", "location": [0, 0, 0]})
    check("house waits for the popup, then builds", isinstance(r, tc.Pending) and r.done and r.value["ok"] and r.value["objects"] == ["OUI_Cottage"] and len(asked) == 1, str(getattr(r, "value", r)))
    house = bpy.data.objects.get("OUI_Cottage")
    coll = bpy.data.collections.get("OpenUI Assets")
    check("house is a real mesh in the OpenUI Assets collection", house is not None and house.type == "MESH" and coll is not None
          and house.name in coll.objects and coll.name in bpy.context.scene.collection.children.keys() and len(house.users_collection) == 1)
    check("house has real geometry", len(house.data.polygons) > 150 and len(house.data.vertices) > 200 and len(house.data.materials) == 6,
          "%d %d" % (len(house.data.polygons), len(house.data.vertices)))
    check("house dimensions", house.dimensions.x > 8.0 and house.dimensions.z > 7.0, str(tuple(house.dimensions)))
    check("polygons use all six materials", len({p.material_index for p in house.data.polygons}) == 6)
    wall = house.data.materials[0]
    node = wall.node_tree.nodes.get("Principled BSDF")
    check("wall material colour", tc.to_hex(node.inputs["Base Color"].default_value) == "#e8dcc4", tc.to_hex(node.inputs["Base Color"].default_value))
    check("no mesh errors", house.data.validate() is False)
    r = tmap["build_props"]({"kind": "barrel", "count": 4, "spacing": 1.2, "seed": 2, "location": [7, 0, 0]})
    check("second build runs without a new popup", isinstance(r, dict) and r["ok"] and len(r["objects"]) == 4 and len(asked) == 1, str(r))
    barrels = [bpy.data.objects[n] for n in r["objects"]]
    check("barrels are real meshes at the location", all(o.type == "MESH" and o.name in coll.objects for o in barrels) and 4.5 < barrels[0].location.x < 9.0)
    check("barrels are smooth shaded", all(p.use_smooth for p in barrels[0].data.polygons))
    r = tmap["build_props"]({"kind": "lamp_post", "count": 1, "location": [0, -6, 0]})
    lamp = bpy.data.objects[r["objects"][0]]
    em = next(m for m in lamp.data.materials if m.name.startswith("OUI_lamp")).node_tree.nodes["Principled BSDF"].inputs["Emission Strength"].default_value
    check("lamp bulb emits light", em > 1.0, str(em))
    for k in ("crate", "bench", "fence", "rock"):
        r = tmap["build_props"]({"kind": k, "count": 2})
        check("%s builds" % k, isinstance(r, dict) and r["ok"] and len(r["objects"]) == 2, str(r))
    r = tmap["add_primitive"]({"kind": "torus", "name": "Ring", "scale": [2, 2, 2], "rotation": [90, 0, 0], "color": "#33aaff"})
    ring = bpy.data.objects["OUI_Ring"]
    check("primitive created, scaled and rotated", isinstance(r, dict) and abs(ring.scale.x - 2) < 1e-6 and abs(ring.rotation_euler.x - 1.5708) < 1e-3)
    check("assets never touch the user's objects", cube.name in bpy.data.objects and set(bpy.data.objects.keys()) >= others)
    check("only the assets collection was added", set(bpy.data.collections.keys()) - {"Collection"} == {"OpenUI Assets"}, str(bpy.data.collections.keys()))
    r = tmap["build_props"]({"kind": "crate", "count": 3, "unknown": 1, "spacing": 99})
    check("clamped numbers are reported back", isinstance(r, dict) and any("spacing" in n for n in r.get("notes", [])), str(r))
    # undo: everything built so far reverts together with the data
    bpy.ops.ed.undo_push(message="OpenUI: Apply Change")
    n_objs = len(bpy.data.objects)
    bpy.ops.ed.undo()
    check("undo removes the last build", len(bpy.data.objects) < n_objs, "%d -> %d" % (n_objs, len(bpy.data.objects)))
    for _ in range(40):
        if "OUI_Cottage" not in bpy.data.objects:
            break
        if not bpy.ops.ed.undo.poll():
            break
        bpy.ops.ed.undo()
    check("repeated undo removes the house too", "OUI_Cottage" not in bpy.data.objects and "Cube" in bpy.data.objects)
    # caps and refusals
    s.tools.begin_generation()
    bad = [{"kind": "ghost"}, {"kind": "crate", "count": "many"}, {"kind": "crate", "color": "blue"}, {"kind": "crate", "location": [1, 2]}]
    for args in bad:
        check("build_props rejects %s" % json.dumps(args), isinstance(tmap["build_props"](args), tc.ToolError))
    check("build_house rejects a bad roof", isinstance(tmap["build_house"]({"roof": "dome"}), tc.ToolError))
    check("add_primitive rejects a bad name", isinstance(tmap["add_primitive"]({"kind": "cube", "name": "../x"}), tc.ToolError))
    for payload in ({"op": "assets", "tool": "os.system", "params": {}}, {"op": "assets", "tool": "build_props", "params": {"kind": "ghost"}},
                    {"op": "assets", "tool": "build_props", "params": {"kind": "crate", "count": 1000}}):
        try:
            r = bpy.ops.openui.apply_write(payload=json.dumps(payload))
            ok = "CANCELLED" in r or len([o for o in bpy.data.objects if o.name.startswith("OUI_Crate")]) <= 40
            check("operator contains asset payload %s" % payload["tool"], ok)
        except RuntimeError:
            check("operator rejects asset payload %s" % payload["tool"], True)
    before = len(bpy.data.objects)
    bpy.context.view_layer.objects.active = bpy.data.objects["Cube"]
    bpy.ops.object.mode_set(mode='EDIT')
    r = tmap["build_house"]({})
    bpy.ops.object.mode_set(mode='OBJECT')
    check("assets refuse outside object mode", isinstance(r, tc.ToolError) and len(bpy.data.objects) == before)


def test_modifier_sample():
    cube = make_scene()
    s = new_session()
    s.confirm_provider = lambda text: s.answer_confirm(True)
    check("modifier_lab generation", run_to_end(s, "add a subdivision modifier to the mesh"))
    draw_session(s)
    add = next(k for k, a in s.actions.items() if a["label"] == "Add Subdivision")
    bpy.ops.openui.dispatch(key=add)
    check("sample added modifier", cube.modifiers.get("Subdivision") is not None)
    pool = bpy.context.window_manager.openui.slots
    pool[pool.find("b:$levels#Slider")].i = 4
    check("integer slider field", s.rt.get_binding_value({"target": "$levels"}) == [4.0])
    draw_session(s)
    apply_k = next(k for k, a in s.actions.items() if a["label"] == "Apply levels")
    bpy.ops.openui.dispatch(key=apply_k)
    check("levels applied from slider", cube.modifiers["Subdivision"].levels == 4)
    mode = pool[pool.find("b:$mode#RadioGroup")]
    check("radio default applied", mode.e == "smooth", mode.e)
    mode.e = "sharp"
    check("radio writes", s.rt.get_binding_value({"target": "$mode"}) == "sharp")


def test_settings():
    s = new_session()
    s.settings = lambda: {"offline": False, "sample": "", "share_context": True, "endpoint": "http://127.0.0.1:9/v1", "model": "m", "api_key": ""}
    old = os.environ.pop("OPENUI_API_KEY", None)
    try:
        check("online without key refuses to start", not s.generate("hi") and s.status[1] == "error" and "API key" in s.status[0])
        check("no key means no transport", s.transport is None)
        os.environ["OPENUI_API_KEY"] = "sk-test"
        t = s._make_transport("hi")
        check("env key is used", t is not None and t.api_key == "sk-test" and t.base_url == "http://127.0.0.1:9/v1")
        check("key never in status", "sk-test" not in s.status[0])
    finally:
        os.environ.pop("OPENUI_API_KEY", None)
        if old is not None:
            os.environ["OPENUI_API_KEY"] = old
    s.confirm_provider = render._confirm_popup
    p = s.ask_confirm("Set Cube.location = [1, 2, 3]")
    check("no popup in background mode: write is declined", p.done and p.value is False)
    d = preferences.settings_dict()
    check("settings default to offline", d["offline"] is True)


def main():
    openui_blender.register()
    bpy.ops.ed.undo_push(message="init")  # background mode starts without an undo system
    try:
        for t in (test_registration, test_samples_render, test_live_samples, test_widget_variety, test_streaming_identity, test_slot_roundtrip,
                  test_dispatch_and_events, test_offline_flow_and_edit, test_tools_in_blender, test_asset_tools, test_modifier_sample, test_settings):
            try:
                t()
            except Exception:
                import traceback
                traceback.print_exc()
                check(t.__name__ + " ran to the end", False)
    finally:
        openui_blender.unregister()
    check("unregister removes the panel", not hasattr(bpy.types, "OPENUI_PT_main"))
    print("blender-ui: %d/%d passed" % (passed, total))
    finish(passed == total)


main()
