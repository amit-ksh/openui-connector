"""The N-panel (3D Viewport sidebar, tab "OpenUI") and its sub-panels, plus an optional
Properties editor > Scene copy. The chrome (prompt, Send/Stop, status, sample picker) is
drawn here; the generated UI is `draw.draw_tree`.
No `from __future__ import annotations`: Blender reads real annotation objects."""
import bpy
from bpy.types import Panel

from .. import preferences
from . import draw, view


def _session():
    from .host import get_session
    return get_session()


def width_chars(context):
    """Approximate characters that fit the sidebar (labels do not wrap by themselves)."""
    region = context.region
    scale = context.preferences.system.ui_scale
    if region is None:
        return 40
    return max(16, int((region.width / max(scale, 0.1) - 36) / 6.8))


def draw_chrome(layout, context):
    s = _session()
    wm = context.window_manager
    st = wm.openui
    prefs = preferences.get()
    text, level = s.status

    row = layout.row()
    if level == "error":
        row.alert = True
    row.label(text=text, icon={"ok": "CHECKMARK", "busy": "SORTTIME", "error": "ERROR"}.get(level, "INFO"))

    col = layout.column(align=True)
    col.enabled = not s.busy
    col.prop(st, "prompt", text="", placeholder="Describe the UI, or a change to it...")
    if prefs is not None and prefs.offline:
        col.prop(st, "sample", text="")
    row = layout.row(align=True)
    row.operator("openui.send", text="Send", icon='PLAY')
    sub = row.row(align=True)
    sub.enabled = s.busy
    sub.operator("openui.stop", text="Stop", icon='PAUSE')
    row.operator("openui.new_conversation", text="", icon='FILE_NEW')
    if prefs is not None:
        layout.prop(prefs, "offline", text="Offline mode (recorded samples)")

    if s.pending_url:
        box = layout.box()
        box.label(text="The UI wants to open a link:", icon='URL')
        for line in view.wrap(s.pending_url, width_chars(context)):
            box.label(text=line)
        r = box.row()
        r.operator("openui.open_url", text="Open").dismiss = False
        r.operator("openui.open_url", text="Dismiss").dismiss = True

    sel = s.tools.get_selection() if s.tools is not None else None
    if sel and sel.get("count"):
        o = sel["objects"][0]
        r = layout.row()
        r.active = False
        r.label(text="Context: %s (%s)" % (o["name"], o["type"]), icon='OBJECT_DATA')


def draw_body(layout, context):
    s = _session()
    draw_chrome(layout, context)
    layout.separator()
    draw.draw_tree(layout, s, width_chars(context))


class OPENUI_PT_main(Panel):
    bl_label = "OpenUI"
    bl_idname = "OPENUI_PT_main"
    bl_space_type = 'VIEW_3D'
    bl_region_type = 'UI'
    bl_category = "OpenUI"

    def draw(self, context):
        draw_body(self.layout, context)


class OPENUI_PT_source(Panel):
    bl_label = "Source"
    bl_idname = "OPENUI_PT_source"
    bl_space_type = 'VIEW_3D'
    bl_region_type = 'UI'
    bl_category = "OpenUI"
    bl_parent_id = "OPENUI_PT_main"
    bl_options = {'DEFAULT_CLOSED'}

    def draw(self, context):
        s = _session()
        src = s.source()
        layout = self.layout
        if src == "":
            layout.label(text="No program yet")
            return
        layout.operator("openui.copy_source", icon='COPYDOWN')
        col = layout.box().column(align=True)
        w = width_chars(context)
        shown = src.split("\n")
        for line in shown[:60]:
            col.label(text=(line if len(line) <= w else line[:w - 1] + "…"))
        if len(shown) > 60:
            col.label(text="... %d more lines" % (len(shown) - 60))


class OPENUI_PT_diagnostics(Panel):
    bl_label = "Diagnostics"
    bl_idname = "OPENUI_PT_diagnostics"
    bl_space_type = 'VIEW_3D'
    bl_region_type = 'UI'
    bl_category = "OpenUI"
    bl_parent_id = "OPENUI_PT_main"
    bl_options = {'DEFAULT_CLOSED'}

    def draw_header(self, context):
        n = len([e for e in _session().diagnostics() if e.get("severity") != "warning"])
        if n:
            self.layout.label(text=str(n), icon='ERROR')

    def draw(self, context):
        s = _session()
        errs = s.diagnostics()
        layout = self.layout
        if not errs:
            layout.label(text="No problems", icon='CHECKMARK')
            return
        w = width_chars(context)
        for e in errs[:30]:
            box = layout.box().column(align=True)
            warn = e.get("severity") == "warning"
            head = "%s%s" % (e.get("code", e.get("source", "error")), (" in " + e["statementId"]) if e.get("statementId") else "")
            box.label(text=head, icon='INFO' if warn else 'ERROR')
            for line in view.wrap(str(e.get("message", "")), w):
                box.label(text=line)
            if e.get("hint"):
                for line in view.wrap(str(e["hint"]), w):
                    r = box.row()
                    r.active = False
                    r.label(text=line)
        layout.operator("openui.fix_errors", icon='FILE_REFRESH')


class OPENUI_PT_properties(Panel):
    """The same panel in Properties editor > Scene, when enabled in the add-on preferences."""
    bl_label = "OpenUI"
    bl_idname = "OPENUI_PT_properties"
    bl_space_type = 'PROPERTIES'
    bl_region_type = 'WINDOW'
    bl_context = "scene"
    bl_options = {'DEFAULT_CLOSED'}

    @classmethod
    def poll(cls, context):
        p = preferences.get()
        return p is not None and p.show_properties_panel

    def draw(self, context):
        draw_body(self.layout, context)


CLASSES = (OPENUI_PT_main, OPENUI_PT_source, OPENUI_PT_diagnostics, OPENUI_PT_properties)
