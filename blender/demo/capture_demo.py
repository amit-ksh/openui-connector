"""Demo-only capture script for the Blender entry. Runs INSIDE a GUI Blender; not part of the extension.

    blender --window-geometry 0 0 1920 1080 --enable-event-simulate --python blender/demo/capture_demo.py

driven by tools/video/make_blender_demo.py through environment variables:
    OPENUI_DEMO_PHASE   install | offline | live
    OPENUI_DEMO_OUT     output folder: frames 00000.png ... and frames.json (wall-clock time of every frame)
    OPENUI_DEMO_PROMPT  the live prompt (live phase)

Every frame is `bpy.ops.screen.screenshot` of Blender's own window, taken from a bpy.app.timers callback,
with the wall-clock time recorded, so the clip can be rebuilt at real speed. Nothing outside Blender's
window is ever captured. The API key is only read from the environment by the add-on itself (never
printed, never typed into a field). event_simulate presses Enter on the add-on's own confirmation popup,
the click that a user would make on "Allow".
"""
import json
import math
import os
import sys
import time
import traceback

import bpy

PHASE = os.environ.get("OPENUI_DEMO_PHASE", "offline")
OUT = os.environ["OPENUI_DEMO_OUT"]
PROMPT_LIVE = os.environ.get("OPENUI_DEMO_PROMPT", "")
os.makedirs(OUT, exist_ok=True)

T0 = time.monotonic()
frames: list[dict] = []
events: list[dict] = []
LOG = open(os.path.join(OUT, "capture.log"), "w", encoding="utf-8")


PKG = "bl_ext.user_default.openui"  # the installed extension (from the release zip)


def mod(name):
    import importlib
    return importlib.import_module(PKG + "." + name)


def log(*a):
    print(*a, file=LOG)
    LOG.flush()


def win():
    return bpy.context.window_manager.windows[0]


def area3d():
    return next(a for a in win().screen.areas if a.type in ('VIEW_3D', 'PREFERENCES'))


def region_ui(area=None):
    return next(r for r in (area or area3d()).regions if r.type == 'UI')


def ov(region=None):
    a = area3d()
    kw = dict(window=win(), screen=win().screen, area=a)
    if region is not None:
        kw["region"] = region
    return bpy.context.temp_override(**kw)


def snap(note=""):
    name = "%05d.png" % len(frames)
    t = time.monotonic() - T0
    with bpy.context.temp_override(window=win(), screen=win().screen):
        bpy.ops.screen.screenshot(filepath=os.path.join(OUT, name))
    frames.append({"f": name, "t": round(t, 3), "note": note})


def mark(what):
    events.append({"t": round(time.monotonic() - T0, 3), "what": what})
    log("%.2f %s" % (time.monotonic() - T0, what))


def hold(seconds, note=""):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        snap(note)
        yield 0.01


def mouse(x, y):
    win().event_simulate(type='MOUSEMOVE', value='NOTHING', x=int(x), y=int(y))


def click(x, y):
    mouse(x, y)
    yield 0.2
    win().event_simulate(type='LEFTMOUSE', value='PRESS', x=int(x), y=int(y))
    yield 0.1
    win().event_simulate(type='LEFTMOUSE', value='RELEASE', x=int(x), y=int(y))
    yield 0.3


def wsize():
    w = win()
    return w.width, w.height


def common_prefs():
    p = bpy.context.preferences
    p.view.show_splash = False
    p.view.ui_scale = float(os.environ.get('OPENUI_DEMO_SCALE', '1.3'))
    p.system.use_region_overlap = False
    try:
        p.extensions.use_online_access_handled = True
    except Exception as e:
        log("online_access_handled:", e)
    try:
        for r in p.extensions.repos:
            if r.remote_url:  # no network use for the install footage
                r.enabled = False
    except Exception as e:
        log("repos:", e)
    try:
        p.system.use_online_access = False
    except Exception as e:
        log("use_online_access:", e)


# ------------------------------------------------------------------ install phase

def phase_install():
    common_prefs()
    yield 1.0
    with ov():
        bpy.ops.screen.screen_full_area()
    yield 0.8
    a = area3d()
    a.ui_type = 'PREFERENCES'
    bpy.context.preferences.active_section = 'EXTENSIONS'
    yield 1.0
    mark("preferences: Get Extensions, OpenUI installed")
    yield from hold(2.0, "extensions list")
    ex = json.loads(os.environ.get("OPENUI_DEMO_EXPAND", "[0,0]"))
    w, h = wsize()
    yield from click(ex[0], h - ex[1])
    mouse(w * 0.6, h * 0.8)
    yield 0.6
    mark("OpenUI expanded")
    yield from hold(2.5, "expanded")
    bpy.context.preferences.active_section = 'ADDONS'
    yield 0.8
    mark("Add-ons list: OpenUI ticked (collapsed row, no settings shown)")
    yield from hold(2.5, "addons list")


# ------------------------------------------------------------------ 3D scene phases

def setup_scene():
    common_prefs()
    yield 1.0
    with ov():
        bpy.ops.screen.screen_full_area()
    yield 0.8
    a = area3d()
    sp = a.spaces.active
    sp.show_region_ui = True
    sp.shading.type = 'MATERIAL'
    sp.overlay.show_text = False  # no 'User Perspective' label, keeps the zoom crop clean
    cube = bpy.data.objects.get("Cube") or bpy.context.active_object
    for o in list(bpy.data.objects):  # clean viewport: only the cube
        if o.type in ('CAMERA', 'LIGHT'):
            bpy.data.objects.remove(o)
    bpy.ops.object.select_all(action='DESELECT') if bpy.context.mode == 'OBJECT' else None
    cube.select_set(True)
    bpy.context.view_layer.objects.active = cube
    if not cube.data.materials:
        m = bpy.data.materials.new("Material")
        m.use_nodes = True
        cube.data.materials.append(m)
    node = cube.active_material.node_tree.nodes.get("Principled BSDF")
    node.inputs["Base Color"].default_value = (0.30, 0.45, 0.65, 1.0)
    # a nicer angle, cube centred in the free viewport area
    r3d = sp.region_3d
    from mathutils import Euler
    r3d.view_perspective = 'PERSP'
    r3d.view_rotation = Euler((1.1, 0.0, 0.85), 'XYZ').to_quaternion()
    r3d.view_distance = 9.5
    r3d.view_location = (0.0, 0.0, 0.0)
    yield 1.0
    # widen the sidebar with a real drag of its edge
    ui = region_ui()
    target = int(os.environ.get("OPENUI_DEMO_SIDEBAR", "760"))
    x, y = ui.x + 1, ui.y + ui.height // 2
    mouse(x, y)
    yield 0.3
    win().event_simulate(type='LEFTMOUSE', value='PRESS', x=x, y=y)
    yield 0.2
    mouse(x - (target - ui.width), y)
    yield 0.2
    win().event_simulate(type='LEFTMOUSE', value='RELEASE', x=x - (target - ui.width), y=y)
    yield 0.5
    # click the OpenUI tab (vertical tab strip at the right edge of the sidebar)
    tab = json.loads(os.environ.get("OPENUI_DEMO_TAB", "[0,0]"))
    w, h = wsize()
    yield from click(tab[0], h - tab[1])
    mouse(w * 0.3, h * 0.6)
    yield 0.8


def typed(text, st):
    i = 0
    while i < len(text):
        i = min(len(text), i + 9)
        st.prompt = text[:i]
        snap("typing")
        yield 0.03
    yield from hold(0.6, "prompt ready")


def send_and_capture(prompt):
    host = mod('render.host')
    s = host.get_session()
    st = bpy.context.window_manager.openui
    yield from typed(prompt, st)
    with ov(region_ui()):
        bpy.ops.openui.send()
    mark("send pressed: " + prompt)
    t0 = time.monotonic()
    first = None
    while s.busy and time.monotonic() - t0 < 120:
        if first is None and s.output != "":
            first = time.monotonic() - t0
            mark("first token %.0f ms" % (first * 1000))
        snap("streaming")
        yield 0.01
    mark("stream finished in %.0f ms (status %s)" % ((time.monotonic() - t0) * 1000, s.status))
    with open(os.path.join(OUT, "stream.txt"), "w", encoding="utf-8") as f:
        f.write(s.output)
    yield from hold(1.8, "result")
    return s


def cube_state():
    c = bpy.data.objects["Cube"]
    n = c.active_material.node_tree.nodes.get("Principled BSDF") if c.active_material else None
    col = tuple(round(x, 3) for x in n.inputs["Base Color"].default_value) if n else ()
    return json.dumps([tuple(round(x, 3) for x in c.rotation_euler), tuple(round(x, 3) for x in c.scale),
                       [m.type for m in c.modifiers], col])


def natural_target(key, spec):
    """Varied, believable slider values chosen by what the field is called (live phase)."""
    k = key.lower()
    lo, hi = spec["lo"], spec["hi"]
    if "rot" in k:
        return 45.0 if hi > 6.5 else math.radians(45.0)
    if "scale" in k:
        return 1.6
    if "rough" in k:
        return 0.3
    if "metal" in k:
        return 0.15
    if "bevel" in k or "width" in k:
        return lo + (hi - lo) * 0.15
    if "subd" in k or "level" in k:
        return 2.0
    return lo + (hi - lo) * 0.4


def interact(s):
    view = mod('render.view')
    pool = bpy.context.window_manager.openui.slots
    frac = float(os.environ.get("OPENUI_DEMO_FRAC", "0.65"))
    cur = {}
    tgt = {}
    for key, spec in s.fields.items():
        if PHASE == "live" and spec["type"] == view.STR and "colo" in key.lower():
            j = pool.find(key)
            if j >= 0:
                pool[j].s = "#e07a3f"
        if spec["type"] == view.NUM and spec["hi"] > spec["lo"]:
            i = pool.find(key)
            if i >= 0:
                cur[key] = pool[i].v
                tgt[key] = spec["lo"] + (spec["hi"] - spec["lo"]) * frac
                if PHASE == "live":
                    t = natural_target(key, spec)
                    if t is not None:
                        tgt[key] = min(max(t, spec["lo"]), spec["hi"])
    log("fields:", [(k, sp_["type"]) for k, sp_ in s.fields.items()])
    mark("dragging %d sliders" % len(cur))
    steps = 14
    for n in range(1, steps + 1):
        for key in cur:
            i = pool.find(key)
            if i >= 0:
                pool[i].v = cur[key] + (tgt[key] - cur[key]) * n / steps
        snap("slider drag")
        yield 0.06
    yield from hold(0.8, "sliders set")
    # the generated panel is taller than the window: scroll the sidebar (mouse wheel over it) to the buttons
    ui = region_ui()
    wx, wy = ui.x + ui.width // 2, ui.y + ui.height // 2
    mouse(wx, wy)
    yield 0.2
    for _ in range(int(os.environ.get("OPENUI_DEMO_SCROLL", "10"))):
        win().event_simulate(type='WHEELDOWNMOUSE', value='PRESS', x=wx, y=wy)
        snap("scroll")
        yield 0.08
    yield from hold(0.6, "scrolled")
    before = cube_state()
    pressed = 0
    for key, a in list(s.actions.items()):
        if a["label"].lower().startswith(("reset", "refresh", "revert", "cancel")) or pressed >= 3:
            continue
        pressed += 1
        mark("press button: " + a["label"])
        with ov(region_ui()):
            bpy.ops.openui.dispatch(key=key)
        yield from hold(1.4, "button pressed / confirmation")
        if s._confirm is not None and not s._confirm.done:
            mark("confirmation popup open; Enter = Allow")
            w, h = wsize()
            win().event_simulate(type='RET', value='PRESS', x=int(w * 0.7), y=int(h * 0.5))
            yield 0.05
            win().event_simulate(type='RET', value='RELEASE', x=int(w * 0.7), y=int(h * 0.5))
        yield from hold(2.2, "after button")
        mark("state after '%s': %s" % (a["label"], cube_state()))
    mark("object state: %s -> %s" % (before, cube_state()))
    sp = area3d().spaces.active
    sp.region_3d.view_distance = 7.5  # frame the result: colour and modifier rounding clearly visible
    yield 0.5
    yield from hold(2.5, "final")


def phase_offline():
    host = mod('render.host')
    yield from setup_scene()
    yield from hold(1.5, "idle panel")
    s = yield from send_and_capture("tune the selected object")
    yield from interact(s)


def phase_live():
    host = mod('render.host')
    preferences = mod('preferences')
    yield from setup_scene()
    yield from hold(1.0, "idle panel, offline on")
    prefs = preferences.get()
    prefs.offline = False
    prefs.provider = "nebius_flash"
    mark("offline mode switched off, provider nebius_flash")
    yield from hold(1.5, "live mode")
    s = yield from send_and_capture(PROMPT_LIVE)
    yield from interact(s)


# ------------------------------------------------------------------ driver

GEN = None


def finish(ok=True):
    with open(os.path.join(OUT, "frames.json"), "w", encoding="utf-8") as f:
        json.dump({"phase": PHASE, "frames": frames, "events": events}, f, indent=1)
    log("done, %d frames, %.1f s" % (len(frames), time.monotonic() - T0))
    LOG.close()
    bpy.ops.wm.quit_blender()


def driver():
    global GEN
    try:
        if GEN is None:
            GEN = {"install": phase_install, "offline": phase_offline, "live": phase_live}[PHASE]()
        d = next(GEN)
        return d if d else 0.01
    except StopIteration:
        finish()
        return None
    except Exception:
        log(traceback.format_exc())
        finish(False)
        return None


bpy.app.timers.register(driver, first_interval=2.5)
