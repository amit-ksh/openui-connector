# 05: Godot Adapter (the submission)

## Target

- Godot **4.x stable** (install the latest stable. Set the minimum to the oldest 4.x where the addon loads and tests pass, likely 4.3+).
- GDScript only, typed where practical (`var x: int`), `class_name` for public types.
- Two products in one addon: an **editor dock** (editor tools for game devs) and a **runtime SDK** (`OpenUISurface` node for in-game UI).

## Editor dock

Registered by `plugin.gd` (`EditorPlugin.add_control_to_dock`, right dock by default, movable to the bottom panel).

```
┌ OpenUI ─────────────────── ● connected  ⚙ ┐
│ [Prompt……………………………………………] [Send] [■ Stop] │
│ Context: Player (CharacterBody3D) ▾  [x] share │
├───────────────────────────────────────────┤
│  generated native UI (ScrollContainer)     │
│  … live while streaming …                  │
├───────────────────────────────────────────┤
│ [UI] [Source] [Diagnostics 2] [History]    │
└───────────────────────────────────────────┘
```

- Settings (gear): endpoint URL, model, API key (EditorSettings), library choice, **Offline mode** (replay recorded samples, no key needed).
- Source tab: live OpenUI Lang with statement status (completed, pending, error).
- Diagnostics tab: errors with codes and hints. A "Send fixes to model" button sends the structured errors back (warnings are excluded).
- Context strip: the selected node's name, type, path and a whitelist of properties, sent as JSON with the user message. A toggle turns it off.
- History: previous generations, re-renderable. Edit-mode follow-ups ("make the slider go to 200") merge statements.

## Runtime SDK

```gdscript
@onready var ui: OpenUISurface = $OpenUISurface

func _ready():
    ui.library = preload("res://addons/openui/libraries/openui-godot-runtime.library.json")
    ui.register_tool("get_inventory", _get_inventory, {...schema...})
    ui.register_tool("buy_item", _buy_item, {...}, OpenUISurface.RISK_MEDIUM)
    ui.register_action("EquipItem", _on_equip)          # custom @EquipItem
    ui.host_event.connect(_on_host_event)              # ToAssistant, OpenUrl...

func _on_shopkeeper_talk():
    ui.generate("Show the shop for a level %d ranger" % level)  # via configured endpoint
    # or: ui.render_source(text) / ui.render_stream(stream_source)
```

- `OpenUISurface extends Control` uses the same core and reconciler as the dock, and no editor APIs.
- Follows the game's `Theme` (it inherits theme from parents), so generated UI matches the game's look. This is the "native" point to stress in the demo.
- Controller and keyboard navigation: set `focus_mode`, and grab focus on the first interactive control after stream end.

## Component mapping notes

| Component | Widget | Notes |
|-----------|--------|-------|
| Stack | `VBoxContainer`/`HBoxContainer`; `HFlowContainer` when wrap | gap via `theme_override_constants/separation` |
| Card | `PanelContainer` + `VBoxContainer`, title `Label` | variant → StyleBox |
| TextContent | `Label` (autowrap) or `RichTextLabel` when markdown-ish | never use BBCode from model text without escaping (`[` injection) |
| Button | `Button` | action → `runtime.dispatch(plan)` on `pressed` |
| Input | `LineEdit` | `text_changed` → set_field; `secret` for type=password |
| TextArea | `TextEdit` | |
| Select | `OptionButton` | items from SelectItem children |
| Checkbox/Switch | `CheckBox`/`CheckButton` | |
| Slider | `HSlider` + value `Label`/`SpinBox` | |
| Table | `GridContainer` (header row + cells) | cells can hold components such as Buttons, which a `Tree` cannot |
| Tabs | `TabContainer` | keep the current tab on reconcile |
| Metric | `VBoxContainer` (label + big value) | |
| ProgressBar | `ProgressBar` | |
| Charts | custom `Control` with `_draw()` | bar, line, pie; animate on data change |
| Image | `TextureRect` | `res://` paths only by default; URLs via `HTTPRequest` with a size cap |
| ColorPicker | `ColorPickerButton` | Godot-native extra |

## Host tools (editor library)

| Tool | Kind | Risk | Behaviour |
|------|------|------|-----------|
| `get_selection` | Query | read | Selected nodes: name, class, path, whitelisted props |
| `get_node_props` | Query | read | Props of one node path, whitelisted types only |
| `list_scene_nodes` | Query | read | Tree of the edited scene, depth- and size-capped |
| `set_node_property` | Mutation | low | Via `EditorUndoRedoManager`. Confirm dialog in dock chrome. Undo with Ctrl+Z. |
| `create_node` | Mutation | medium | Whitelisted classes only, confirm, undoable |

Never: arbitrary GDScript, `Expression.execute`, file writes outside `res://openui/`, or project settings changes.

## Threading and lifecycle

- `HTTPClient` is polled in `_process` (non-blocking), so no thread is needed. Parsing runs per chunk on the main thread, coalesced to one reconcile per frame.
- On plugin disable: stop the stream, free the dock, disconnect signals. No leftover autoloads.
- Exported games: `OpenUISurface` must work in export (CI exports the demo for Windows and Linux and runs a headless smoke test).

## Demo scenarios

1. **Editor:** select the player node. "Make a tuning panel for this character: speed, jump height, gravity scale, color." Sliders stream in. Dragging one changes the property live with undo. "Add a reset button." The UI updates by edit merge without losing slider values.
2. **Runtime:** in the sample game, talk to an NPC. A shop UI streams in, themed like the game, with a controller-navigable list. Buying calls the `buy_item` mutation and gold updates through a query refresh.
3. Show the conformance run: `59/59, 12/12`.
