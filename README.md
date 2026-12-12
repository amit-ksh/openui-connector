# OpenUI for Godot

**A pure-GDScript renderer that turns OpenUI Lang (generative UI from an LLM) into native Godot Controls, live while the answer streams.** No binaries, no GDExtension, no C#, no Node at runtime. Copy one folder into your project.

[![CI](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml/badge.svg)](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml)
![Conformance](https://img.shields.io/badge/OpenUI%20conformance-59%2F59%20%C2%B7%2012%2F12-brightgreen)
![Godot](https://img.shields.io/badge/Godot-4.4%2B%20(tested%20on%204.7.2)-478cbf)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<!-- TODO: GIF of a stream building the UI in the editor dock -->
<!-- TODO: demo video link -->

> Unofficial. Not affiliated with Thesys. It ports the logic of the MIT-licensed [OpenUI](https://github.com/thesysdev/openui) language runtime to GDScript. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Built for the Burn The Chat buildathon, Renderer track.

**User guide (Godot, Blender, PowerShell):** [docs/guide.html](docs/guide.html), one page covering install, first UI, tools, safety and connecting a model. Download it or clone the repo and open it in a browser (GitHub shows HTML files as source).

Two products in one addon:

- **Editor dock**: type a prompt, watch real Controls stream into the dock, tweak sliders and press buttons. Host tools let the answer read the selected node and (after you confirm) change it, undoably.
- **Runtime SDK**: `OpenUISurface`, a Control you drop into a game. A themed in-game shop demo shows it.

## Install in under 2 minutes

1. Download `openui-godot-<version>.zip` from the repo's Releases page (or build it: `bash tools/package.sh`, output in `dist/`).
2. Unzip it into your project root so you get `res://addons/openui/`.
3. **Project > Project Settings > Plugins**, tick **OpenUI**.
4. Open the **OpenUI** dock (right side, next to the Inspector), type anything, press **Send**. **Offline mode is on by default**: it replays recorded streams, so no API key and no network are needed.

Requires Godot **4.4 or newer** (standard build). Tested only on 4.7.2; see [Minimum version](#minimum-godot-version).

## Run the examples

Open `godot/project.godot` in Godot 4.7 (the addon is already enabled in it).

| What | How |
|------|-----|
| Render demo (streams a sample program into native Controls) | Press **F5**, pick a sample, press **Replay stream** |
| In-game shop (runtime SDK, themed, keyboard/gamepad focus) | Click **Open shop game demo** in the render demo, or open `res://demo/shop/shop.tscn` and run it. Press **Talk to Brom**. No key needed, it replays `shop.stream.json` |
| Editor dock | Open any scene, select a node, use the OpenUI dock. Try "a tuning panel for this node" with Offline on |

## For judges

### Spec coverage

Official OpenUI 1.0 conformance fixtures, pinned and unedited in `spec-fixtures/1.0/` (see `spec-fixtures/PINNED.md`).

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

Known gaps, stated plainly:

- **Level 2 is run against headless fake renderers** (real runtime, fake Form/Input/Button), as the fixture README describes. The real-Control wiring is covered by our own `render` and `surface` tests, not by replaying the fixture interactions against real Controls.
- `localeCompare` (used by `@Sort` on strings) is an **approximation** of ICU root collation, not a full implementation.
- **`TextContent` is plain text.** Markdown is not rendered (deliberate: model text never goes into BBCode).
- **`@OpenUrl` only emits a host event** (`open_url`); the addon never opens a URL itself. The host decides.
- `Image` loads `res://` textures only unless you set a resolver (`reconciler.set_image_resolver`); remote URLs are not fetched.
- Resource limits from `docs/09-security.md` (source size, statement count, and so on) are **not all enforced**; only expression nesting depth is capped in the parser.
- Only OpenAI-compatible streaming endpoints are supported. Not yet verified against a live model (see `docs/HANDOFF.md`); the transport is tested against a local fake server and recorded streams.
- Tested on Godot 4.7.2 only. Not tested on older versions.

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
- Tested in `godot/tests/render_runner.gd` (32 checks): streams a program in small chunks and asserts the same Control instances survive later chunks, `reconcile_count <= frames + 1`, two-way state wiring and action dispatch. `surface_runner.gd` repeats the identity check on the offline shop stream.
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
| `net/` | OpenAI-compatible SSE client, replay client, prompt builder, messages | no |
| `runtime/` | `OpenUISurface` | no |
| `editor/` | Dock, settings, host tools (`OUIEditorTools`) | yes |
| `libraries/` | `openui-godot.library.json` (LibrarySpec), upstream `@openuidev/react-ui` spec for reference | no |
| `samples/` | Sample programs and recorded streams for offline mode | no |

Other top-level folders: `godot/demo/` (render demo, shop), `godot/tests/` (runners), `spec-fixtures/` (official fixtures), `tools/` (scripts), `docs/` (design notes and decisions).

| Test suite | Checks | What it covers |
|---|---:|---|
| `conformance_runner` | 59 | Official program fixtures (Level 1) |
| `interaction_runner` | 12 | Official interaction fixtures (Level 2) |
| `render_runner` | 32 | Reconciler: identity, once per frame, bindings, actions |
| `prompt_runner` | 5 | System prompt byte-equal to reference goldens |
| `transport_runner` | 63 | SSE parsing, partial UTF-8, errors, cancel, timeout, replay |
| `surface_runner` | 34 | `OpenUISurface`, tools, actions, offline stream, edit-merge |
| `editor_runner` | 77 | Host tools, whitelists, undo, settings, dock logic |
| shop scene, editor plugin | load check | Scene runs and the plugin loads in the real editor, headless, with no script errors |

CI (`.github/workflows/ci.yml`) downloads Godot 4.7.2, runs all of it headless and builds the release zips.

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

## Runtime SDK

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

## Editor host tools and safety

Tools exposed to answers in the dock (`editor/editor_tools.gd`): `get_selection`, `get_node_props`, `list_scene_nodes` (read), `set_node_property`, `create_node` (write).

What a model answer **can** do:

- Read names, classes and whitelisted properties of the edited scene (output capped: 40 properties, 100 nodes, depth 4).
- Set plain-value properties (bool, int, float, string, Vector2/3, Color) on nodes under the scene root, and add nodes from a fixed class whitelist (`Node`, `Label`, `Button`, `Sprite2D`, `Camera3D`, lights, ...).
- Only after you confirm in a dialog the dock builds itself (the first write of each generation), and every change goes through `EditorUndoRedoManager`, so Ctrl+Z reverts it.

What it **cannot** do: run code or `eval`, touch files or project settings, set `script`, `owner`, `name` and similar blocked properties, use absolute paths, `..` or sub-property paths, create classes outside the whitelist, or call any tool you did not register. An unknown tool fails closed with `tool-not-found`. Model text is shown as plain text in Labels, never BBCode.

Caveats: in the **runtime** SDK, tools are whatever you register and confirmation is up to your game (`tool_called` gives you a hook). Resource limits are only partly enforced (see gaps above).

## Using a real model

Any OpenAI-compatible `/chat/completions` streaming endpoint works. All three hosts share the same provider presets. A preset sets the base URL, the model, `max_tokens` 12000 and extra request fields:

| Preset | Model | Notes |
|---|---|---|
| **Nebius (DeepSeek V4.1 Flash, fast)** (default) | `deepseek-ai/DeepSeek-V4.1-Flash-1017-fast` | `chat_template_kwargs.thinking = false` |
| Nebius (DeepSeek V4 Pro) | `deepseek-ai/DeepSeek-V4-Pro-0813` | same flag, better quality, 3-14 s streams |
| OpenAI | `gpt-4o-mini` | |
| Custom | your endpoint and model | Ollama, LM Studio, OpenRouter, ... |

The API key is looked up in this order: the explicit setting, then `OPENUI_API_KEY`, then the preset's own variable (`NEBIUS_API_KEY` for the Nebius presets, `OPENAI_API_KEY` for OpenAI). Keys are never written to the repo or logged.

- **Godot dock**: click **Settings**, untick Offline mode, pick a provider (endpoint and model are editable for Custom only) and optionally a key. Stored in EditorSettings (per user, outside the project).
- **Godot runtime**: `OpenUISurface.provider` (`nebius_flash`, `nebius_pro`, `openai`, `custom`), or `OUIProviders.make_client(id)` for your own transport. The key is a plain `var`, never saved into a scene.
- **Blender**: Preferences, Add-ons, OpenUI: untick Offline mode and pick a provider. Blender stores a typed key unencrypted, so prefer the environment variables.
- **PowerShell**: `Set-OpenUIEndpoint -Provider Nebius|NebiusPro|OpenAI`, or `Show-OpenUI -Provider Nebius -Prompt '...'` for one window. With only `NEBIUS_API_KEY` set, Nebius is used without any setup. `-BaseUrl` and `-Model` still select a custom server.

Why the thinking flag matters: with reasoning on, the models spend thousands of hidden tokens (10 to 50 s before the first visible token) and a small `max_tokens` can end the reply empty. With it off, the first widget appears after about 1.5 s and the whole UI after 2 to 3.5 s. An error object inside a 200 event stream (some providers do this) is reported as a failure with the provider's message in all three hosts.

### Live results (Nebius Flash, 2 runs each)

`bash tools/live_test.sh [godot|blender|powershell|all] [runs]` is an opt-in end-to-end test (not part of CI). It loads `NEBIUS_API_KEY` from the gitignored `.env.local` and runs each host's real client, runtime and renderer against the model, then presses the generated buttons. Times are milliseconds from the request; the first control is the first rendered widget.

| Host, scenario | first token | first control | total | chunks | reconciles | what the run did |
|---|---|---|---|---|---|---|
| Godot shop (`OpenUISurface`) | 1449 / 1608 | 1704 / 1852 | 2029 / 2255 | 125 / 126 | 12 / 21 | Buy changed gold 250 to 70 (both) |
| Godot editor tuning panel | 1411 / 1501 | 1446 / 1748 | 3703 / 2550 | 518 / 227 | 66 / 39 | node written (run 1); run 2 had model slips |
| Blender cube tweak | 1510 / 1737 | 1815 / 2160 | 3285 / 4386 | 301 / 224 | 70 / 86 | cube changed through `add_modifier` (both) |
| PowerShell 5.1 process dashboard | 1973 / 2010 | 2232 / 2272 | 2731 / 2648 | 112 / 118 | 20 / 18 | Stop called `stop_process` (dry run) |
| PowerShell 7 process dashboard | 1500 / 1478 | 1752 / 2074 | 2269 / 4082 | 27 / 71 | 22 / 74 | Stop opened the model's own confirm step |

The real streams are recorded to `samples/live/` in each host (`*.stream.json` plus the final `*.oui`) only when the program has zero errors and the interaction worked; the offline tests parse every recording. Models still slip now and then (an enum value outside the signature, a redefined `root`); the runs report such errors instead of failing on them.

To keep models away from the mistakes the runs exposed (undeclared `$variables` as tool arguments, the `@Each` variable used outside its call, a Slider's array passed where a number belongs, shifted optional arguments) every host appends a few `additionalRules` lines to the system prompt when tools are registered (`OUIPromptBuilder.TOOL_USE_RULES`, `TOOL_USE_RULES` in Python, `PromptBuilder.ToolUseRules`). They are not part of the golden-tested default prompt. Effect on the Godot shop (Buy button really changes the gold): 0 of 2 runs without the rules, 0 of 4 with a first, weaker wording, 10 of 13 with the final wording.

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

Registering an existing name (say `"Button"`) replaces the built-in renderer. Custom tools and actions are `register_tool` and `register_action` on the surface (above). For a different LLM provider, set `transport_factory` or pass any `OUITransport` to `render_stream`.

## Minimum Godot version

Declared: **4.4+**. Nothing in the code uses an API newer than 4.4 that we could find (no `FoldableContainer`, `@abstract` or other 4.5+ additions), and the `.uid` files are the 4.4 format. This is reasoned from the APIs used, **not tested**: the only version run is 4.7.2.

## Docs

The user guide is [docs/guide.html](docs/guide.html). `docs/` also holds the design notes: [architecture](docs/02-architecture.md), [Godot adapter](docs/05-godot-adapter.md), [testing](docs/10-testing-and-conformance.md), [decisions](docs/12-decisions.md), [handoff](docs/HANDOFF.md).

## License

[MIT](LICENSE), Copyright (c) 2026 Amit Sharma. Third-party notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Unofficial; not affiliated with Thesys.
