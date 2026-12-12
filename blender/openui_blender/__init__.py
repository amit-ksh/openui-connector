"""OpenUI for Blender: native OpenUI Lang panels in the 3D Viewport sidebar.

Part of openui-connector (one OpenUI protocol, three native hosts: Godot, Blender, PowerShell).
The package imports no bpy at module level, so the pure-Python core and tests can import it
from a plain interpreter; Blender calls register()/unregister().
"""

bl_info = {  # used when installed as a legacy add-on; extensions read blender_manifest.toml
    "name": "OpenUI",
    "author": "openui-connector",
    "version": (0, 1, 0),
    "blender": (4, 2, 0),
    "location": "3D Viewport > Sidebar > OpenUI",
    "description": "Render OpenUI Lang (streaming, model-generated UI) as a native Blender panel",
    "category": "Interface",
}


def register():
    from . import preferences
    from .render import host
    import bpy
    bpy.utils.register_class(preferences.OpenUIPreferences)
    host.register()


def unregister():
    from . import preferences
    from .render import host
    import bpy
    host.unregister()
    bpy.utils.unregister_class(preferences.OpenUIPreferences)
