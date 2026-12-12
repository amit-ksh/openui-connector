"""Blender glue: owns the single `Session`, the timer that pumps it and registration of the
slot pool, operators and panels. Everything that does not need bpy lives in session/draw/view."""
import bpy

from .. import preferences, tools
from . import operators, panels, session as session_mod, slots

_session = None
_timer_running = False


def get_session():
    return _session


def tag_redraw_all():
    wm = bpy.context.window_manager
    if wm is None:
        return
    for win in wm.windows:
        for area in win.screen.areas:
            if area.type in ('VIEW_3D', 'PROPERTIES'):
                area.tag_redraw()


def _set_prompt(text):
    st = getattr(bpy.context.window_manager, "openui", None)
    if st is not None:
        st.prompt = text


def _confirm_popup(text):
    if bpy.app.background:  # Blender would run the operator without asking: fail closed
        raise RuntimeError("no user interface to ask in background mode")
    bpy.ops.openui.confirm('INVOKE_DEFAULT', message=text)


def _timer():
    s = _session
    if s is None:
        return None
    try:
        busy = s.pump()
    except Exception:  # keep the timer alive; the traceback goes to the console
        import traceback
        traceback.print_exc()
        busy = False
    return 0.04 if busy else 0.25


def make_session():
    """A session wired to Blender (slot pool, preferences, selection, confirmation popup)."""
    store = slots.BpySlots()
    s = session_mod.Session(store)
    store.session = s
    s.set_backend(tools.BlenderBackend())
    s.settings = preferences.settings_dict
    s.redraw = tag_redraw_all
    s.set_prompt = _set_prompt
    s.confirm_provider = _confirm_popup
    s.idle_status()
    slots.set_session(s)
    return s


CLASSES = operators.CLASSES + panels.CLASSES


def register():
    global _session, _timer_running
    slots.register()
    tools.register()
    for c in CLASSES:
        bpy.utils.register_class(c)
    _session = make_session()
    if not _timer_running:
        bpy.app.timers.register(_timer, first_interval=0.1, persistent=True)
        _timer_running = True


def unregister():
    global _session, _timer_running
    if _timer_running:
        try:
            bpy.app.timers.unregister(_timer)
        except ValueError:
            pass
        _timer_running = False
    if _session is not None:
        _session.stop()
        if _session.rt is not None:
            _session.rt.dispose()
    slots.set_session(None)
    _session = None
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)
    tools.unregister()
    slots.unregister()
