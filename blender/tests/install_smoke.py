"""Run by test.sh inside Blender after `extension install-file`: the installed extension
must enable, register its panel and preferences, and show an offline sample.

    blender -b --factory-startup --python-exit-code 1 --python blender/tests/install_smoke.py
(with BLENDER_USER_RESOURCES pointing at the profile the zip was installed into)
"""
import sys
import time
from importlib import import_module

import bpy

MOD = "bl_ext.user_default.openui"
bpy.ops.preferences.addon_enable(module=MOD)
ok = hasattr(bpy.types, "OPENUI_PT_main") and bpy.context.preferences.addons.get(MOD) is not None
host = import_module(MOD + ".render.host")
prefs = bpy.context.preferences.addons[MOD].preferences
ok = ok and prefs.offline is True
s = host.get_session()
s.replay_speed = 0.0
s.generate("show the dashboard")
t0 = time.time()
while s.busy and time.time() - t0 < 10:
    s.pump(0.05)
s.pump(0.05)
ok = ok and s.tree is not None and not s.busy
print("install-smoke: %s (%s)" % ("ok" if ok else "FAILED", MOD))
sys.exit(0 if ok else 1)
