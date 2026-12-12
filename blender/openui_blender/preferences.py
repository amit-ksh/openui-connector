"""Add-on preferences. Offline mode (recorded samples, no network) is the default.

The API key is a PASSWORD-style field, but Blender saves add-on preferences in plain text in
userpref.blend. For anything you care about, leave the field empty and set the OPENUI_API_KEY
environment variable before starting Blender; the env var is used when the field is empty.
"""
import bpy
from bpy.props import BoolProperty, EnumProperty, StringProperty
from bpy.types import AddonPreferences

from .net import providers

ADDON_ID = __package__  # "openui_blender" from disk, "bl_ext.<repo>.openui" as an extension


class OpenUIPreferences(AddonPreferences):
    bl_idname = ADDON_ID

    offline: BoolProperty(
        name="Offline mode", default=True,
        description="Play recorded sample streams instead of calling a model (no network use)")
    provider: EnumProperty(
        name="Provider", default=providers.DEFAULT_ID,
        items=[(p.id, p.label, "Endpoint, model and request options of this preset") for p in providers.PRESETS],
        description="Preset for the model endpoint. Custom uses the endpoint and model fields below")
    endpoint: StringProperty(
        name="Endpoint", default="https://api.openai.com/v1",
        description="Base URL of an OpenAI-compatible chat completions API (Custom provider)")
    model: StringProperty(name="Model", default="gpt-4o-mini", description="Model name (Custom provider)")
    api_key: StringProperty(
        name="API key", subtype='PASSWORD', default="",
        description="Stored unencrypted in your Blender user preferences. Leave empty to use the OPENUI_API_KEY environment variable")
    share_context: BoolProperty(
        name="Share selection with the model", default=True,
        description="Send the selected object's name, type and editable properties along with the prompt")
    show_properties_panel: BoolProperty(
        name="Also show in the Properties editor (Scene tab)", default=False)

    def draw(self, context):
        col = self.layout.column()
        col.prop(self, "offline")
        sub = col.column()
        sub.active = not self.offline
        sub.prop(self, "provider")
        if self.provider == "custom":
            sub.prop(self, "endpoint")
            sub.prop(self, "model")
        else:
            sub.label(text="%s  (%s)" % (providers.get(self.provider).model, providers.get(self.provider).base_url))
        sub.prop(self, "api_key")
        note = sub.box().column(align=True)
        note.label(text="Blender stores this key unencrypted in userpref.blend.", icon='ERROR')
        note.label(text="Safer: leave it empty; OPENUI_API_KEY, NEBIUS_API_KEY or OPENAI_API_KEY are used.")
        col.separator()
        col.prop(self, "share_context")
        col.prop(self, "show_properties_panel")


def get():
    """The add-on's preferences, or None when the add-on is not registered under ADDON_ID."""
    a = bpy.context.preferences.addons.get(ADDON_ID)
    return a.preferences if a is not None else None


def settings_dict():
    """What the session needs, as plain data (the key is read here, never logged)."""
    p = get()
    st = getattr(bpy.context.window_manager, "openui", None)
    sample = st.sample if st is not None else "AUTO"
    base = {"offline": True, "provider": "custom", "endpoint": "", "model": "", "api_key": "", "share_context": True}
    if p is not None:
        base.update(offline=p.offline, provider=p.provider, endpoint=p.endpoint, model=p.model, api_key=p.api_key, share_context=p.share_context)
    base["sample"] = "" if sample in ("AUTO", "") else sample
    return base
