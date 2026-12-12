"""Operators of the panel. Every button of the generated UI goes through the two generic
ones, `openui.dispatch` (action plan by key) and `openui.toggle` (tab / accordion state).
No `from __future__ import annotations`: Blender reads real annotation objects."""
import bpy
from bpy.props import StringProperty
from bpy.types import Operator

from .. import preferences


def _session():
    from .host import get_session
    return get_session()


class OPENUI_OT_dispatch(Operator):
    """Run the action of this button of the generated UI"""
    bl_idname = "openui.dispatch"
    bl_label = "OpenUI Button"
    # UNDO: scene changes the action makes (set_object_property ...) are part of this step.
    bl_options = {'REGISTER', 'UNDO', 'INTERNAL'}

    key: StringProperty(options={'SKIP_SAVE'})

    @classmethod
    def description(cls, context, properties):
        a = _session().actions.get(properties.key)
        return ("Runs: %s" % a["label"]) if a else "Run this button's action"

    def execute(self, context):
        s = _session()
        if not s.dispatch(self.key):
            self.report({'WARNING'}, "Button is not available right now")
            return {'CANCELLED'}
        return {'FINISHED'}


class OPENUI_OT_toggle(Operator):
    """Switch tab or open / close an accordion section"""
    bl_idname = "openui.toggle"
    bl_label = "OpenUI Toggle"
    bl_options = {'INTERNAL'}

    key: StringProperty(options={'SKIP_SAVE'})
    value: StringProperty(options={'SKIP_SAVE'})
    kind: StringProperty(options={'SKIP_SAVE'})

    def execute(self, context):
        s = _session()
        s.ui[self.key] = bool(self.value) if self.kind == "accordion" else self.value
        s.redraw()
        return {'FINISHED'}


class OPENUI_OT_send(Operator):
    """Generate a UI from the prompt (offline mode replays a recorded sample)"""
    bl_idname = "openui.send"
    bl_label = "Send"
    bl_options = {'INTERNAL'}

    def execute(self, context):
        s = _session()
        st = context.window_manager.openui
        prompt = st.prompt.strip()
        sample = preferences.settings_dict()["sample"]
        if prompt == "" and sample != "" and preferences.settings_dict()["offline"]:
            prompt = "Show the %s sample" % sample
        if prompt == "":
            self.report({'INFO'}, "Type what you want first")
            return {'CANCELLED'}
        if s.busy:
            self.report({'INFO'}, "Already generating")
            return {'CANCELLED'}
        if s.generate(prompt):
            st.prompt = ""
            s.redraw()
        else:
            self.report({'WARNING'}, s.status[0])
            s.redraw()
        return {'FINISHED'}


class OPENUI_OT_stop(Operator):
    """Stop the running generation and keep what has arrived"""
    bl_idname = "openui.stop"
    bl_label = "Stop"
    bl_options = {'INTERNAL'}

    def execute(self, context):
        _session().stop()
        _session().redraw()
        return {'FINISHED'}


class OPENUI_OT_new_conversation(Operator):
    """Forget the conversation and clear the panel"""
    bl_idname = "openui.new_conversation"
    bl_label = "New"
    bl_options = {'INTERNAL'}

    def execute(self, context):
        s = _session()
        s.new_conversation()
        s.redraw()
        return {'FINISHED'}


class OPENUI_OT_fix_errors(Operator):
    """Ask the model to correct the problems listed under Diagnostics"""
    bl_idname = "openui.fix_errors"
    bl_label = "Ask the model to fix these"
    bl_options = {'INTERNAL'}

    def execute(self, context):
        s = _session()
        if not s.send_fixes():
            self.report({'INFO'}, "Nothing to fix, or a generation is running")
            return {'CANCELLED'}
        s.redraw()
        return {'FINISHED'}


class OPENUI_OT_copy_source(Operator):
    """Copy the OpenUI Lang source to the clipboard"""
    bl_idname = "openui.copy_source"
    bl_label = "Copy source"
    bl_options = {'INTERNAL'}

    def execute(self, context):
        context.window_manager.clipboard = _session().source()
        return {'FINISHED'}


class OPENUI_OT_confirm(Operator):
    """Ask before the generated UI changes your scene (modal, drawn by the add-on, not by the model)"""
    bl_idname = "openui.confirm"
    bl_label = "OpenUI wants to change the scene"
    bl_options = {'INTERNAL', 'UNDO'}  # the changes that follow run inside this undo step

    message: StringProperty(options={'SKIP_SAVE'})

    def invoke(self, context, event):
        return context.window_manager.invoke_confirm(
            self, event, title="OpenUI wants to change the scene",
            message=self.message + "\nCtrl+Z undoes it. Later changes in this generation are applied without asking.",
            confirm_text="Allow", icon='QUESTION')

    def execute(self, context):
        _session().answer_confirm(True)
        return {'FINISHED'}

    def cancel(self, context):
        _session().answer_confirm(False)


class OPENUI_OT_open_url(Operator):
    """Open the link the generated UI asked for (http and https only)"""
    bl_idname = "openui.open_url"
    bl_label = "Open link"
    bl_options = {'INTERNAL'}

    url: StringProperty(options={'SKIP_SAVE'})
    dismiss: bpy.props.BoolProperty(options={'SKIP_SAVE'})

    def execute(self, context):
        s = _session()
        url = s.pending_url
        s.pending_url = ""
        if not self.dismiss and url.startswith(("http://", "https://")):
            bpy.ops.wm.url_open(url=url)
        s.redraw()
        return {'FINISHED'}


CLASSES = (OPENUI_OT_dispatch, OPENUI_OT_toggle, OPENUI_OT_send, OPENUI_OT_stop, OPENUI_OT_new_conversation,
           OPENUI_OT_fix_errors, OPENUI_OT_copy_source, OPENUI_OT_confirm, OPENUI_OT_open_url)
