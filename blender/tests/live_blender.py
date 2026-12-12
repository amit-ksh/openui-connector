"""OPT-IN live end-to-end test against a real model. Not part of test.sh / CI.

    bash tools/live_test.sh blender
    NEBIUS_API_KEY=... blender -b --factory-startup --python blender/tests/live_blender.py

Registers the add-on, builds a cube scene and runs the real Session (LLMClient, runtime, slot
pool, draw) with the Nebius flash preset: "tweak the selected object: bevel width and segments,
subdivision level, base color, roughness, metallic". Then it edits a numeric slot, dispatches
the generated buttons (set_object_property / add_modifier through the confirmation path) and
checks that the cube changed. The stream is recorded to openui_blender/samples/live/ when the program has zero errors.

Hard failures: API error, nothing drawn, no button changed the cube. Program errors and slot
identity are measured and reported (they depend on the model). The key is never printed.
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
from openui_blender.core import source as oui_source  # noqa: E402
from openui_blender.net import providers  # noqa: E402
from openui_blender.render import host as render, view  # noqa: E402
from _rec import draw_session  # noqa: E402

PROMPT = "tweak the selected object: bevel width and segments, subdivision level, base color, roughness, metallic"
LIVE_DIR = os.path.join(_common.BLENDER_DIR, "openui_blender", "samples", "live")
TIMEOUT = 120.0

failures: list[str] = []


def fail(what: str) -> None:
    failures.append(what)
    print("  FAIL", what)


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


def snapshot(cube) -> str:
    mods = [(m.name, m.type, {p: str(getattr(m, p, None)) for p in ("width", "segments", "levels", "render_levels")}) for m in cube.modifiers]
    node = cube.active_material.node_tree.nodes.get("Principled BSDF") if cube.active_material and cube.active_material.node_tree else None
    mat = ()
    if node is not None:
        mat = (tuple(round(x, 4) for x in node.inputs["Base Color"].default_value), round(node.inputs["Roughness"].default_value, 4),
               round(node.inputs["Metallic"].default_value, 4))
    return json.dumps([tuple(round(x, 4) for x in cube.location), tuple(round(x, 4) for x in cube.rotation_euler),
                       tuple(round(x, 4) for x in cube.scale), mods, mat], default=str)


def errors_of(s) -> list:
    return [e for e in s.diagnostics() if e.get("severity") != "warning"]


def main() -> None:
    if providers.resolve_api_key("", providers.DEFAULT_ID) == "":
        print("SKIP live_blender: no API key (set NEBIUS_API_KEY or OPENUI_API_KEY)")
        finish(True)
    openui_blender.register()
    bpy.ops.ed.undo_push(message="init")
    m = {"scenario": "blender", "ttft_ms": -1, "first_control_ms": -1, "total_ms": -1, "chunks": 0, "reconciles": 0,
         "identity_kept": False, "errors": [], "interaction": "", "api_error": ""}
    try:
        cube = make_scene()
        s = render.get_session()
        s.new_conversation()
        s.settings = lambda: {"offline": False, "provider": "nebius_flash", "endpoint": "", "model": "", "api_key": "",
                              "share_context": True, "sample": ""}
        s.confirm_provider = lambda text: s.answer_confirm(True)  # stands in for the confirmation popup
        os.makedirs(LIVE_DIR, exist_ok=True)
        final_path = os.path.join(LIVE_DIR, "object_tuning.stream.json")
        rec_path = final_path + ".tmp"  # raw recording; becomes the sample only when the program is error free
        s.record_to = rec_path
        refreshes = [0]
        orig_refresh = s.refresh

        def counting_refresh():
            refreshes[0] += 1
            orig_refresh()
        s.refresh = counting_refresh

        t0 = time.monotonic()
        if not s.generate(PROMPT):
            fail("generate refused: %s" % (s.status,))
            raise SystemExit
        transport = s.transport
        early_slots: set = set()
        last_draw = 0.0
        while s.busy and time.monotonic() - t0 < TIMEOUT:
            s.pump(0.02)
            now = (time.monotonic() - t0) * 1000.0
            if m["ttft_ms"] < 0 and s.output != "":
                m["ttft_ms"] = int(now)
            if now - last_draw > 50:
                last_draw = now
                if s.tree is not None:
                    rec = draw_session(s)
                    if m["first_control_ms"] < 0 and len(rec.log) > 2:
                        m["first_control_ms"] = int(now)
                    if not early_slots and s.fields:
                        early_slots = set(s.fields)
            time.sleep(0.005)
        m["total_ms"] = int((time.monotonic() - t0) * 1000.0)
        s.pump(0.05)
        if s.busy:
            fail("timed out after %.0f s" % TIMEOUT)
        if s.status[1] == "error":
            m["api_error"] = s.status[0]
            fail("generation failed: " + s.status[0])
        m["chunks"] = len(transport.recording) if transport is not None else 0
        m["reconciles"] = refreshes[0]
        m["errors"] = errors_of(s)
        program_errors = list(m["errors"])
        rec = draw_session(s)
        if len(rec.log) < 5:
            fail("nothing was drawn")
        m["identity_kept"] = bool(early_slots) and early_slots <= set(s.fields)
        if not m["identity_kept"]:
            print("  slots that disappeared while streaming:", sorted(early_slots - set(s.fields))[:6], "first seen:", len(early_slots))
        # Interaction: edit every numeric slot, then press the generated buttons until the cube changes.
        before = snapshot(cube)
        pool = bpy.context.window_manager.openui.slots
        for key, spec in s.fields.items():
            if spec["type"] == view.NUM:
                i = pool.find(key)
                if i >= 0:
                    lo, hi = spec["lo"], spec["hi"]
                    if hi > lo:
                        pool[i].v = lo + (hi - lo) * 0.4
        s.pump(0.05)
        draw_session(s)
        pressed = []
        changed_by = ""
        for key, a in list(s.actions.items()):
            if a["label"].lower().startswith(("reset", "refresh", "revert", "cancel")):
                continue
            bpy.ops.openui.dispatch(key=key)
            s.pump(0.05)
            pressed.append(a["label"])
            draw_session(s)
            if snapshot(bpy.data.objects["Cube"]) != before:
                changed_by = a["label"]
                break
        cube = bpy.data.objects["Cube"]
        if changed_by == "":
            fail("no button changed the cube (pressed: %s; errors: %s)" % (pressed, str(errors_of(s))[:300]))
            m["interaction"] = "no change (pressed %s)" % pressed
        else:
            m["interaction"] = "slider edit + '%s': cube changed" % changed_by
        m["errors"] = errors_of(s)
        # Samples: recording shifted so the replay starts at once, plus the final program.
        if (program_errors or not changed_by) and os.path.exists(rec_path):
            os.remove(rec_path)  # the offline tests parse every recording: keep only error-free ones
            print("  (sample not saved: errors or no button changed the cube)")
        elif os.path.exists(rec_path):
            ev = json.load(open(rec_path, encoding="utf-8"))
            t_first = ev[0]["t"] if ev else 0
            for e in ev:
                e["t"] = int(e["t"] - t_first)
            with open(final_path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(ev, f, ensure_ascii=False, indent="\t")
            os.remove(rec_path)
            with open(os.path.join(LIVE_DIR, "object_tuning.oui"), "w", encoding="utf-8", newline="\n") as f:
                f.write(oui_source.strip_fences(s.conv.source).strip() + "\n")
    except SystemExit:
        pass
    finally:
        print("LIVE_RESULT", json.dumps(m, default=str))
        print("")
        print("%-8s %-9s %-9s %-9s %-7s %-10s %-9s %-6s %s" % ("blender", "ttft_ms", "ctrl_ms", "total_ms", "chunks", "refreshes",
                                                                 "identity", "errors", "interaction"))
        print("%-8s %-9d %-9d %-9d %-7d %-10d %-9s %-6d %s" % (m["scenario"], m["ttft_ms"], m["first_control_ms"], m["total_ms"],
                                                                m["chunks"], m["reconciles"], m["identity_kept"], len(m["errors"]), m["interaction"]))
        if m["errors"]:
            print("  program errors:", str(m["errors"])[:400])
        openui_blender.unregister()
    finish(not failures)


main()
