# 06: Blender Adapter (second host)

**Status:** after Godot ships. Start before Dec 20 only if the Godot definition of done is met by about Dec 17.

## Competition reality

Two strong Blender renderers already exist (`himanshu748/openui-blender`, `Marc-Dvci/blender-lang`). Both claim 59/59 + 12/12 conformance, both have demo films, and one has CI and Blender 4.2 to 5.2 support. A third entry needs a clear difference to be worth a separate submission. Candidate differences:
- "One protocol, two native hosts": the same prompt renders in Godot and Blender from one shared library vocabulary and one test suite.
- Node-editor-centric UI (Geometry Nodes or shader parameter panels), not sidebar-only.
- Otherwise ship it as part of the project after the hackathon, not as a competing entry.

## Shape

- Blender **4.2+ Extension** (`blender_manifest.toml`), pure Python, no wheels. Locally installed: Blender 5.2.
- 3D Viewport **N-panel** (`bpy.types.Panel`, `UILayout`) plus a Properties-editor panel option.
- Core: Python port of the GDScript core, same module boundaries (`lexer.py parser.py streaming.py evaluator.py runtime.py ecma.py merge.py`), same fixtures.

## The hard part: UILayout is immediate-mode

Blender panels redraw by calling `draw(self, context)`, and widgets must be backed by **RNA properties**. Fixed `PropertyGroup`s cannot be declared per generated UI. Plan:
- Keep the evaluated tree in Python memory. `draw()` walks it and emits `layout.label/row/column/box/split/prop/operator` calls.
- Values: one dynamic `PropertyGroup` collection of typed slots (`StringProperty`, `FloatProperty`, `BoolProperty`, `EnumProperty` with dynamic items callback) keyed by binding name, synced with the runtime state store in `update` callbacks.
- Buttons: one generic operator `openui.dispatch(key=...)` looking up the action plan by node key.
- Tables: `split`/`grid_flow` rows. Charts: `gpu` module draw handler in an overlay, or a `bpy.types.UIList`. Keep it simple.
- Streaming: network on a `threading.Thread` writes chunks to a `queue.Queue`. A `bpy.app.timers` callback on the main thread drains the queue, parses and calls `area.tag_redraw()`. **Never touch `bpy` from the network thread.**
- Undo: mutations run as operators with `bl_options = {'REGISTER', 'UNDO'}`.

## Host tools

`get_selection`, `get_object_props`, `set_object_property` (bounded and whitelisted: location, rotation, scale, modifier params, material base color, roughness, metallic), `add_modifier` (whitelist). Check mode and context in `poll()`.

## Packaging

`openui_blender/` containing `__init__.py`, `blender_manifest.toml`, `core/`, `render/`, `net/`, `operators/`, `preferences.py`. The manifest declares `permissions = { network = "Calls the configured LLM endpoint" }`. Install from disk via a zip.

## Estimate

About 4 to 6 days. The core port takes 2 to 3 days with fixtures as the guide, and the renderer, timers and properties take 2 to 3 days.
