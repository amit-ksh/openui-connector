# OpenUI for Godot

**A pure-GDScript renderer that turns OpenUI Lang (generative UI from an LLM) into native Godot Controls, live while the answer streams.** No binaries, no GDExtension, no C#, no Node at runtime. Copy one folder into your project.

[![CI](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml/badge.svg)](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml)
![Conformance](https://img.shields.io/badge/OpenUI%20conformance-59%2F59%20%C2%B7%2012%2F12-brightgreen)
![Godot](https://img.shields.io/badge/Godot-4.4%2B%20(tested%20on%204.7.2)-478cbf)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](../LICENSE)

<!-- TODO: GIF of a stream building the UI in the editor dock -->
<!-- TODO: demo video link -->

> Unofficial. Not affiliated with Thesys. It ports the logic of the MIT-licensed [OpenUI](https://github.com/thesysdev/openui) language runtime to GDScript. See [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Burn The Chat buildathon, Renderer track, entry 1 of 3. Same core design, three native hosts: [Godot](../godot/) (this one), [Blender](../blender/README.md), [PowerShell / WPF](../powershell/README.md). Overview: [root README](../README.md). User guide for all three: [docs/guide.html](../docs/guide.html) (download it or clone the repo and open it in a browser; GitHub shows HTML as source).

Two products in one addon:

- **Editor dock**: type a prompt, watch real Controls stream into the dock, tweak sliders and press buttons. Host tools let the answer read the selected node and (after you confirm) change it, undoably.
- **Runtime SDK**: `OpenUISurface`, a Control you drop into a game. Two themed in-game demos show it: a shop, and *Ridgeline Duel*, a turn-based tank game whose battle HUD the model writes.

## Install in under 2 minutes

1. Download `openui-godot-0.1.0.zip` from the repo's Releases page (or build it: `bash tools/package_all.sh`, output in `dist/`).
2. Unzip it into your project root. The archive holds `addons/openui/...` (plus `LICENSE`, `LICENSE-openui` and `THIRD_PARTY_NOTICES.md` inside that folder), so you end up with `res://addons/openui/`.
3. **Project > Project Settings > Plugins**, tick **OpenUI**.
4. Open the **OpenUI** dock (right side, next to the Inspector), type anything, press **Send**. **Offline mode is on by default**: it replays recorded streams, so no API key and no network are needed.

Requires Godot **4.4 or newer** (standard build, no .NET). Tested only on 4.7.2; see [Minimum version](#minimum-godot-version).

## Run the example offline, no key

Download `openui-godot-demo-0.1.0.zip` (the complete project: addon, demo, tests) and open the unzipped `openui-godot-demo-0.1.0/project.godot` in Godot 4.7. Or, from a clone, open `godot/project.godot`. The addon is already enabled in it.

| What | How |
|------|-----|
| Render demo (streams a sample program into native Controls) | Press **F5**, pick a sample, press **Replay stream** |
| Ridgeline Duel (artillery game, HUD written by the model) | Open `res://demo/artillery/duel.tscn` and run it. Press **Ask** (offline replays a recorded HUD), or with a key let the model write it, set Angle and Power with the generated sliders, pick a weapon and press **Fire**. The opponent answers on its turn |
| In-game shop (runtime SDK, themed, keyboard/gamepad focus) | Click **Open shop game demo** in the render demo, or open `res://demo/shop/shop.tscn` and run it. Press **Talk to Brom**. No key needed, it replays `shop.stream.json` |
| Editor dock | Open any scene, select a node, use the OpenUI dock. Try "a tuning panel for this node" with Offline on |

## Use it

**In the editor.** Type a prompt in the dock and press Send. The UI builds as the answer streams. The Source and Diagnostics tabs show the program and its errors. A follow-up ("add a reset button") is merged into the existing program and the state is kept. Answers can call the host tools below; the first write of each generation asks you to confirm, and Ctrl+Z reverts it.

**In a game** (runtime SDK):

```gdscript
@onready var ui: OpenUISurface = $OpenUISurface

func _ready() -> void:
    ui.provider = "nebius_flash"                # preset; "custom" uses ui.base_url and ui.model
    # key: ui.api_key, else OPENUI_API_KEY, else the preset's variable (NEBIUS_API_KEY)
    ui.offline_stream = "res://demo/shop/shop.stream.json"  # replayed when there is no key
    ui.register_tool("get_inventory", _get_inventory, {"description": "List shop items"})
    ui.register_tool("buy_item", _buy_item, {"description": "Buy one item",
            "inputSchema": {"type": "object", "properties": {"item_id": {"type": "string"}},
            "required": ["item_id"]}}, OpenUISurface.RISK_MEDIUM)
    ui.register_action("EquipItem", _on_equip)  # the model may write @EquipItem("sword")
    ui.host_event.connect(_on_host_event)       # @ToAssistant, @OpenUrl, ...

func _on_npc_talk() -> void:
    ui.generate("Show the shop for a level 7 ranger")
    # later calls edit the existing UI and keep its state:
    ui.generate("Add a sell button")
```

Also: `render_source(text)` for a fixed program, `render_stream(transport)` for your own `OUITransport`, `stop()`, `clear()`, `get_errors()`, `focus_first()`, signals `generation_started/finished/failed` and `tool_called`. The surface inherits your Theme; define the `OUI*` type variations (see `OUITheme.make()`) to restyle it. `demo/shop/shop.gd` is a complete example.

## Connect a live model

Any OpenAI-compatible `/chat/completions` streaming endpoint works. All three hosts share the same provider presets. A preset sets the base URL, the model, `max_tokens` 12000 and extra request fields:

| Preset | Model | Notes |
|---|---|---|
| **Nebius (DeepSeek V4.1 Flash, fast)** (default) | `deepseek-ai/DeepSeek-V4.1-Flash-1017-fast` | `chat_template_kwargs.thinking = false` |
| Nebius (DeepSeek V4 Pro) | `deepseek-ai/DeepSeek-V4-Pro-0813` | same flag, better quality, 3-14 s streams |
| OpenAI | `gpt-4o-mini` | |
| Custom | your endpoint and model | Ollama, LM Studio, OpenRouter, ... |

The key is looked up in this order: the explicit setting, then `OPENUI_API_KEY`, then the preset's own variable (`NEBIUS_API_KEY`, `OPENAI_API_KEY`). Keys are never written to the repo or logged.

- **Dock**: click **Settings**, untick Offline mode, pick a provider (endpoint and model are editable for Custom only) and optionally a key. Stored in EditorSettings (per user, outside the project).
- **Runtime**: `OpenUISurface.provider` (`nebius_flash`, `nebius_pro`, `openai`, `custom`), or `OUIProviders.make_client(id)` for your own transport. The key is a plain `var`, never saved into a scene.

Why the thinking flag matters: with reasoning on, the models spend thousands of hidden tokens (10 to 50 s before the first visible token). With it off, the first widget appears after about 1.5 s. An error object inside a 200 event stream is reported as a failure with the provider's message.

**Live results, Nebius Flash, 2 runs each, measured on the author's machine** (`bash tools/live_test.sh godot 2`, opt-in, not part of CI; times in ms from the request):

| Scenario | first token | first control | total | chunks | reconciles | what the run did |
|---|---|---|---|---|---|---|
| Shop (`OpenUISurface`) | 1449 / 1608 | 1704 / 1852 | 2029 / 2255 | 125 / 126 | 12 / 21 | Buy changed gold 250 to 70 (both) |
| Editor tuning panel | 1411 / 1501 | 1446 / 1748 | 3703 / 2550 | 518 / 227 | 66 / 39 | node written (run 1); run 2 had model slips |

Real streams are recorded to `godot/addons/openui/samples/live/` only when the program has zero errors and the interaction worked; the offline tests parse every recording. Models still slip now and then (an enum value outside the signature, a redefined `root`); the live runs report such errors instead of failing on them. When tools are registered the prompt gets a few extra rules (`OUIPromptBuilder.TOOL_USE_RULES`) that keep models away from the mistakes the runs exposed; on the shop the Buy button really changed the gold in 10 of 13 runs with the final wording, 0 of 2 without them.

## For judges

### Spec coverage

Official OpenUI 1.0 conformance fixtures, pinned and unedited in `spec-fixtures/1.0/` (see `spec-fixtures/PINNED.md`). Observed on Godot 4.7.2 headless:

```
bash tools/conformance.sh              # Level 1 + Level 2, needs a Godot 4 binary (GODOT=/path/to/godot)
bash tools/conformance.sh --case streaming --verbose
bash tools/test_all.sh                 # everything below
```

| Area | Cases | Result |
|------|------:|--------|
| actions | 10 | pass |
| editing | 5 | pass |
| entry | 7 | pass |
| errors | 12 | pass |
| evaluation | 9 | pass |
| grammar | 7 | pass |
| state | 5 | pass |
| streaming | 4 | pass |
| **Level 1, program** | **59** | **59/59** |
| **Level 2, interactions** (9 in actions, 3 in state) | **12** | **12/12** |

Supported: the full language of the reference runtime as exercised by those fixtures: statements and references, forward references and implicit closing while streaming, the expression language with JavaScript semantics (number formatting, loose equality, `Math.round`), built-in functions (`Count`, `First`, `Last`, `Sum`, `Avg`, `Min`, `Max`, `Sort`, `Filter`, `Round`, `Abs`, `Floor`, `Ceil`, `@Each`), reactive `$state` with two-way bindings, form state, `Query` and `Mutation` with dependency re-runs, actions (`@Run`, `@Set`, `@Reset`, `@ToAssistant`, `@OpenUrl`, custom actions), edit-merge of follow-up patches, validation rules, and the system-prompt generator (byte-compared against reference output in `godot/tests/golden/`).

### Streaming

```
chunks (HTTP SSE or replay)
  -> OUITransport.delta(text)          net/llm_client.gd, net/replay_client.gd (polled in _process, no threads)
  -> OUIRuntime.push_chunk(text)       core/runtime.gd -> streaming parser, incomplete tail is pending, open brackets auto-closed
  -> tree_changed (just marks dirty)
  -> OUIReconciler, at most once per frame   render/reconciler.gd
  -> Controls updated in place, new ones appended
```

- Every Control is keyed by statement id plus path, so a growing stream **adds** nodes and never rebuilds. Existing Controls keep their instance, focus, caret and typed text.
- Reconciling is coalesced: many chunks in a frame cost one pass.
- Tested in `godot/tests/render_runner.gd` (32 checks): streams a program in small chunks and asserts the same Control instances survive later chunks, `reconcile_count <= frames + 1`, two-way state wiring and action dispatch. `render_extra_runner.gd` (69) covers the optional components, Markdown safety and chart animation, `surface_runner.gd` repeats the identity check on the offline shop stream.
- Edit follow-ups ("add a sell button") are collected, merged by statement id into the existing program, and re-rendered; state is kept.

### Code quality

Pure GDScript, typed, no binaries, one folder to copy.

```mermaid
flowchart LR
  LLM[LLM or recorded stream] --> NET[net/ transport, SSE, prompt]
  NET --> CORE[core/ parser, evaluator, store, runtime]
  CORE --> REC[render/ reconciler + components]
  REC --> UI[Godot Controls]
  UI -- input, actions --> CORE
  CORE -- Query / Mutation --> TOOLS[host tools you register]
  REC --> SURF[runtime/ OpenUISurface]
  REC --> DOCK[editor/ dock, only in the editor]
```

| Folder (`godot/addons/openui/`) | Role | Editor-only? |
|---|---|---|
| `core/` | Lexer, parser (batch and streaming), evaluator, store, query manager, `OUIRuntime`. No Node or Control classes. A port of `@openuidev/lang-core` | no |
| `render/` | `OUIReconciler`, `OUIComponent` base, component renderers for 50 library entries (incl. data-only helpers), default theme | no |
| `net/` | OpenAI-compatible SSE client, replay client, prompt builder, provider presets, messages | no |
| `runtime/` | `OpenUISurface` | no |
| `editor/` | Dock, settings, host tools (`OUIEditorTools`) | yes |
| `libraries/` | `openui-godot.library.json` (LibrarySpec), upstream `@openuidev/react-ui` spec for reference | no |
| `samples/` | Sample programs and recorded streams for offline mode (`samples/live/` holds real-model recordings) | no |

Other folders: `godot/demo/` (render demo, shop, artillery duel), `godot/tests/` (runners), `../spec-fixtures/` (official fixtures), `../tools/` (scripts), `../docs/` (design notes and decisions).

Test suites (`bash tools/test_all.sh`, all green on 4.7.2, counts as observed):

| Suite | Checks | What it covers |
|---|---:|---|
| `conformance_runner` | 59 | Official program fixtures (Level 1) |
| `interaction_runner` | 12 | Official interaction fixtures (Level 2) |
| `render_runner` | 32 | Reconciler: identity, once per frame, bindings, actions |
| `render_extra_runner` | 78 | Optional components (Steps, Carousel, Modal, DatePicker, charts, CodeBlock, MarkDownRenderer), Markdown safety, chart animation |
| `prompt_runner` | 5 | System prompt byte-equal to reference goldens |
| `transport_runner` | 72 | SSE parsing, partial UTF-8, errors, cancel, timeout, replay |
| `surface_runner` | 34 | `OpenUISurface`, tools, actions, offline stream, edit-merge |
| `editor_runner` | 83 | Host tools, whitelists, undo, settings, dock logic |
| `duel_runner` | 56 | Ridgeline Duel core: terrain carving, projectile and wind physics, turns, opponent, tool validation, and the scene end to end |
| shop scene, duel scene, editor plugin | load check | Scene runs and the plugin loads in the real editor, headless, with no script errors |

CI (`../.github/workflows/ci.yml`) downloads Godot 4.7.2 (checksum-pinned), runs all of it headless and builds the release zips.

## Components

The library (`libraries/openui-godot.library.json`) follows the official `@openuidev/react-ui` names and argument order, plus two Godot extras (`Metric`, `ProgressBar`).

| OpenUI component | Godot node |
|---|---|
| `Stack` | `BoxContainer` (`HFlowContainer`/`VFlowContainer` when `wrap`) |
| `Card` | `PanelContainer` (theme variation `OUICard`) |
| `Separator` | `HSeparator` / `VSeparator` |
| `Tabs`, `TabItem` | `TabContainer`, page `VBoxContainer` |
| `Accordion`, `AccordionItem` | `VBoxContainer` with a toggle `Button` header |
| `TextContent`, `Label` | `Label` (plain text, theme variations by size) |
| `CardHeader` | `VBoxContainer` of two `Label`s |
| `Callout` | `PanelContainer` with title and description (auto-dismiss via `visible` binding) |
| `Image` | `TextureRect` |
| `Tag`, `TagBlock` | `HBoxContainer` (icon + pill `Label`), `HFlowContainer` |
| `Metric` | `VBoxContainer` of `Label`s (extra) |
| `ProgressBar` | `ProgressBar` (extra) |
| `Table`, `Col` | `GridContainer`, cells hold text or components |
| `BarChart`, `LineChart`, `AreaChart`, `HorizontalBarChart`, `RadarChart`, `PieChart`, `Series`, `Slice` | `OUIChartView`, one `Control` drawing with `_draw()`; animated on data change, hover tooltips |
| `Form`, `FormControl` | `VBoxContainer` |
| `Input` | `LineEdit` |
| `TextArea` | `TextEdit` |
| `Select`, `SelectItem` | `OptionButton` |
| `Slider` | `HSlider` plus value label |
| `CheckBoxGroup`, `CheckBoxItem` | `CheckBox`es |
| `SwitchGroup`, `SwitchItem` | `CheckButton`s |
| `RadioGroup`, `RadioItem` | `CheckBox`es acting as a radio set |
| `Button`, `Buttons` | `Button`, `BoxContainer` |
| `IconButton`, `Icon` | `Button` + `OUIIconView` (built-in vector icons drawn with `_draw()`) |
| `Steps`, `StepsItem` | `VBoxContainer` of numbered rows |
| `Carousel` | paged `PanelContainer` with prev/next `Button`s |
| `Modal` | in-surface overlay (`top_level` dim + `PanelContainer`), `open` binding, Esc closes |
| `DatePicker` | `LineEdit` date field(s), single or range |
| `ImageGallery` | `HFlowContainer` of `TextureRect`s |
| `CodeBlock` | read-only `CodeEdit` |
| `MarkDownRenderer` | `RichTextLabel` with escaped, whitelisted BBCode only |

Data-only helper components (`Col`, `Series`, `SelectItem`, `*Item`) are consumed by their parent rather than drawn on their own.

## Editor host tools and safety

Tools exposed to answers in the dock (`editor/editor_tools.gd`): `get_selection`, `get_node_props`, `list_scene_nodes` (read), `set_node_property`, `create_node` (write).

What a model answer **can** do:

- Read names, classes and whitelisted properties of the edited scene (output capped: 40 properties, 100 nodes, depth 4).
- Set plain-value properties (bool, int, float, string, Vector2/3, Color) on nodes under the scene root, and add nodes from a fixed class whitelist (`Node`, `Label`, `Button`, `Sprite2D`, `Camera3D`, lights, ...).
- Only after you confirm in a dialog the dock builds itself (the first write of each generation), and every change goes through `EditorUndoRedoManager`, so Ctrl+Z reverts it.

What it **cannot** do: run code or `eval`, touch files or project settings, set `script`, `owner`, `name` and similar blocked properties, use absolute paths, `..` or sub-property paths, create classes outside the whitelist, or call any tool you did not register. An unknown tool fails closed with `tool-not-found`. Model text is shown as plain text in Labels, never BBCode.

Caveats: in the **runtime** SDK, tools are whatever you register and confirmation is up to your game (`tool_called` gives you a hook).

## Extending

A custom component, about 20 lines (the library also needs `HealthBar(value: number)` so the model knows it exists):

```gdscript
# res://my_game/ui/health_bar.gd
extends OUIComponent

func create(ctx: OUIRenderCtx, node: Dictionary) -> Control:
    var bar := ProgressBar.new()          # build the widget once
    bar.show_percentage = false
    return bar

func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
    var props: Dictionary = node["props"]  # may be incomplete while streaming
    (control as ProgressBar).value = ctx.num(props.get("value"), 0.0)
```

```gdscript
surface.reconciler.register("HealthBar", preload("res://my_game/ui/health_bar.gd").new())
```

Registering an existing name (say `"Button"`) replaces the built-in renderer. Custom tools and actions are `register_tool` and `register_action` on the surface. For a different LLM provider, set `transport_factory` or pass any `OUITransport` to `render_stream`.

## Minimum Godot version

Declared: **4.4+**. Nothing in the code uses an API newer than 4.4 that we could find (no `FoldableContainer`, `@abstract` or other 4.5+ additions), and the `.uid` files are the 4.4 format. This is reasoned from the APIs used, **not tested**: the only version run is 4.7.2.

## Known gaps

- **Level 2 is run against headless fake renderers** (real runtime, fake Form/Input/Button), as the fixture README describes. The real-Control wiring is covered by our own `render` and `surface` tests, not by replaying the fixture interactions against real Controls.
- `localeCompare` (used by `@Sort` on strings) is an **approximation** of ICU root collation, not a full implementation.
- **`TextContent` is plain text.** Markdown is not rendered there (deliberate: model text never goes into BBCode); `MarkDownRenderer` renders a whitelisted subset.
- **`@OpenUrl` only emits a host event** (`open_url`); the addon never opens a URL itself. The host decides.
- `Image` loads `res://` textures only unless you set a resolver (`reconciler.set_image_resolver`); remote URLs are not fetched.
- Resource limits from `docs/09-security.md` (source size, statement count, and so on) are **not all enforced**; only expression nesting depth is capped in the parser.
- Only OpenAI-compatible streaming endpoints are supported. Live-tested against Nebius only (numbers above); OpenAI and Custom presets are covered by the local fake-server transport tests, not by a live run.
- The editor dock has not been clicked through with a live model in the real editor (the headless suites load the plugin and drive the dock logic, not mouse input).
- Tested on Godot 4.7.2 only. Not tested on older versions.
- `set_node_property` on `Sprite2D.frame` beyond the frame count logs an engine error (harmless).

## License

[MIT](../LICENSE), Copyright (c) 2026 Amit Sharma. Third-party notices: [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md). Unofficial; not affiliated with Thesys.
