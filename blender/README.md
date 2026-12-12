# OpenUI for Blender

**Model-generated UI, streamed into native Blender panels.** A pure-Python extension (no wheels, no binaries) that renders OpenUI Lang with real `UILayout` widgets in the 3D Viewport sidebar while the answer streams, and lets the answer tune the scene through a small set of whitelisted, undoable tools.

[![CI](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml/badge.svg)](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml)
![Conformance](https://img.shields.io/badge/OpenUI%20conformance-59%2F59%20%C2%B7%2012%2F12-brightgreen)
![Blender](https://img.shields.io/badge/Blender-4.2%20LTS%2B%20(CI%204.2%2C%20local%205.2)-e87d0d)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](../LICENSE)

<!-- TODO: GIF of a stream building a panel in the 3D Viewport sidebar -->
<!-- TODO: demo video link -->

> Unofficial. Not affiliated with Thesys. The Python core ports the logic of the MIT-licensed [OpenUI](https://github.com/thesysdev/openui) language runtime. See [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Burn The Chat buildathon, Renderer track, entry 2 of 3. Same core design, three native hosts: [Godot](../godot/README.md), [Blender](../blender/) (this one), [PowerShell / WPF](../powershell/README.md). Overview: [root README](../README.md). User guide for all three: [docs/guide.html](../docs/guide.html).

## What is different here

This entry is the Blender face of one design that is checked against the same official fixtures in three languages, not a one-off port:

- **One conformance-proven core design, three hosts.** The Python core passes the official OpenUI 1.0 fixtures, 59/59 program and 12/12 interactions, and the same suite is what the GDScript (Godot) and C# (PowerShell) cores pass. The system prompt is byte-compared against reference goldens produced by the upstream generator.
- **Live LLM streaming into native `UILayout`.** Chunks arrive on a worker thread, are drained by a `bpy.app.timers` callback on the main thread, and the tree is evaluated and redrawn at most once per pump. Panels are real Blender widgets (`layout.prop`, `layout.operator`, `grid_flow`, `box`), not an image or a web view.
- **An RNA slot pool that keeps state across chunks.** `UILayout.prop()` needs RNA properties, but a generated UI is unknown at registration time. One `PropertyGroup` of typed slots lives on the WindowManager; every field claims a slot by a stable key, so a growing stream keeps the same slot (and what you typed or dragged) for the same field.
- **Undoable, whitelisted object, material and modifier tools with confirmation.** The model can read the selection and change a fixed set of properties and modifier types; the first write of each generation asks you to confirm, and every write goes through one `{'REGISTER', 'UNDO'}` operator, so Ctrl+Z reverts it.
- **Extension packaging tested end to end.** The release zip is installed with `blender --command extension install-file` into a throwaway profile and smoke-tested. CI uses Blender 4.2 LTS; I ran it locally on Blender 5.2.2.
- **Real-model recorded samples** (`samples/live/`), taken with a live model and replayed offline by the tests.

## Install

Needs Blender **4.2 LTS or newer**.

1. Download `openui_blender-0.1.0.zip` from the repo's Releases page (or build it: `bash tools/package_all.sh`, output in `dist/`). The zip has `blender_manifest.toml` and `__init__.py` at its root, which is what Blender expects.
2. In Blender: **Edit > Preferences > Get Extensions**, open the drop-down arrow at the top right, choose **Install from Disk...** and pick the zip. Accept the network-permission note (it is only used when you turn Offline mode off).
   Command-line alternative: `blender --command extension install-file -r user_default --enable openui_blender-0.1.0.zip`
3. In the 3D Viewport press **N**, open the **OpenUI** tab.

**Offline mode is on by default**: it replays recorded streams, so no API key and no network are needed.

## Run the example offline, no key

1. Open a scene with a cube (the default scene works) and select it.
2. N panel > **OpenUI**. Type `tune the selected object` (or pick a sample from the sample picker) and press **Send**.
3. A panel streams in: a rotation-around-Z slider, a uniform-scale slider, a base-colour field and an **Apply to object** button. Drag a slider, then press the button: the changes go through the undoable tool operator; confirm the popup. Press Ctrl+Z to revert.
4. Other prompts that match recorded streams: `show the dashboard`, `shop`, `modifier lab` (add and tune a Subdivision or Bevel modifier), `character movement`. A follow-up like `reset` after the object panel resets it.

Bundled samples (`openui_blender/samples/`): `dashboard`, `modifier_lab`, `object_tuning`, `object_tuning_reset`, `shop`, `tuning_panel`.

## Use it

- **Prompt box**: describe the UI or a change to it. Follow-ups are merged into the existing program by statement id; the state of widgets is kept.
- **Share selection with the model** (preference, on by default): the selected object's name, type and editable properties are sent with the prompt so the UI can be about your object.
- **Host tools** the answer may call (below) let the generated panel read and change the scene. The first write of each generation needs your confirmation.
- Optional copy of the panel in **Properties editor > Scene** (preference).

## Connect a live model

Any OpenAI-compatible `/chat/completions` streaming endpoint. **Edit > Preferences > Add-ons > OpenUI**: untick **Offline mode**, pick a provider.

| Preset | Model | Notes |
|---|---|---|
| **Nebius (DeepSeek V4.1 Flash, fast)** (default) | `deepseek-ai/DeepSeek-V4.1-Flash-1017-fast` | reasoning off (`chat_template_kwargs.thinking = false`), `max_tokens` 12000 |
| Nebius (DeepSeek V4 Pro) | `deepseek-ai/DeepSeek-V4-Pro-0813` | same flag, better quality, slower |
| OpenAI | `gpt-4o-mini` | |
| Custom | your endpoint and model | Ollama, LM Studio, OpenRouter, ... |

Key order: the API key field, then `OPENUI_API_KEY`, then `NEBIUS_API_KEY` / `OPENAI_API_KEY`. **Blender stores a typed key unencrypted in `userpref.blend`**, so prefer the environment variables (start Blender from a shell that has them).

**Live result, Nebius Flash, 2 runs, measured on the author's machine** (`bash tools/live_test.sh blender 2`, opt-in, not in CI; ms from the request):

| Scenario | first token | first control | total | chunks | reconciles | what the run did |
|---|---|---|---|---|---|---|
| Cube tweak | 1510 / 1737 | 1815 / 2160 | 3285 / 4386 | 301 / 224 | 70 / 86 | cube changed through `add_modifier` (both) |

Only error-free runs are recorded (`openui_blender/samples/live/object_tuning.*`). Models still slip occasionally; the live run reports such errors rather than failing on them. When tools are registered the prompt gets a few extra rules (`TOOL_USE_RULES` in `net/prompt_builder.py`).

## For judges

### Spec coverage

Official OpenUI 1.0 fixtures, pinned and unedited in `../spec-fixtures/1.0/`. Observed here with Python 3.13.1 and again inside Blender 5.2.2's bundled Python:

```
python blender/tests/run_conformance.py            # prints "program 59/59" and "interactions 12/12"
bash blender/tools/test.sh                         # everything below (finds Blender, or set BLENDER=...)
bash blender/tools/test.sh --no-blender            # pure-Python suites only, any Python 3.11+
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

The language support is the same as the other two hosts: statements, forward references and implicit closing while streaming, the JavaScript-semantics expression language, built-ins (`Count`, `Sum`, `Sort`, `Filter`, `@Each`, ...), reactive `$state` and two-way bindings, `Query` / `Mutation`, actions (`@Run`, `@Set`, `@Reset`, `@ToAssistant`, `@OpenUrl`, custom), edit-merge, validation, and the prompt generator.

### Streaming

```
LLM worker thread (urllib, SSE)     net/llm_client.py, net/transport.py   -> queue.Queue
bpy.app.timers callback (main thread)  render/host.py  -> Session.pump()
  -> Runtime.push_chunk(all queued text as one chunk)   core/runtime.py (streaming parser)
  -> evaluate tree once, BpySlots.sync() creates/updates slots OUTSIDE draw   render/slots.py
  -> area.tag_redraw()
draw(): draw_tree() walks the tree and emits UILayout calls, never writes Blender data   render/draw.py
```

- The network thread never touches `bpy`; only the timer callback moves chunks into the runtime.
- Slots are keyed (binding target or form+name), never positional: streaming more source keeps the same slot for the same field. Runtime-to-slot writes run under a guard so `update` callbacks cannot loop, and a slot is only written when the value really differs.
- Tested in `run_blender_ui.py` (Blender only) and `run_tools_pure.py` (any Python, in-memory slot store): streaming keeps slot identity across chunks, a slot edit reaches the runtime and back without feedback loops, the confirmation is asked once per generation, edit follow-ups keep slot identity. (The once-per-pump evaluation and redraw is how `Session.pump()` is built; the Godot and PowerShell hosts assert their once-per-frame equivalent in tests, this host does not have a dedicated test for it.)

### Code quality

```
blender/openui_blender/        the extension: blender_manifest.toml + __init__.py at the zip root
  core/       lexer, parser (batch + streaming), evaluator, store, query manager, runtime (no bpy)
  net/        SSE client, replay client, prompt builder, provider presets, messages (no bpy)
  render/     session.py (no bpy), draw.py (no bpy; drives any UILayout-like object), view.py,
              slots.py + host.py + panels.py + operators.py (the only bpy-facing render files)
  tools_core.py   host tools: validation, whitelists, confirm-then-write (no bpy)
  tools.py        Blender backend and the undoable apply_write operator
  preferences.py  offline mode, provider, key
  libraries/  openui-blender.library.json (generated by tools/gen_blender_library.py)
  samples/    recorded streams (samples/live/ = real-model recordings)
blender/tests/  conformance, prompt, net, tools-pure, blender-ui, install smoke
blender/tools/  test.sh, package.sh, library and sample sync scripts
```

- **Pure platform**: Python standard library plus `bpy`. No wheels, no pip dependencies, no compiled code. Everything that does not need Blender is bpy-free and runs in plain Python, so streaming, the draw walk and the tool flow are tested in CI without a Blender install.
- `draw.py` takes any object with the `UILayout` surface, so tests drive it with a recording fake layout.
- Immediate-mode rule: `draw()` only reads; slots and state are written after evaluation, outside draw.

Test suites (all green here; counts as observed):

| Suite | Checks | What it covers |
|---|---:|---|
| `run_conformance.py` | 59 + 12 | Official program and interaction fixtures (system Python and Blender Python) |
| `run_prompt.py` | 5 | System prompt byte-equal to the reference goldens |
| `run_net.py` | 75 | SSE parsing (split mid-line and mid-code-point), URL/body building, replay, a loopback HTTP streaming request |
| `run_tools_pure.py` | 209 | Tool validation and whitelists, asset schemas, clamping and geometry, confirm-then-write, offline sample matching, session and draw with fake slots and layout |
| `run_blender_ui.py` | 272 | Inside Blender: registration, every sample through the real slot pool, streaming identity, slot round trips, operators, undoable writes, real asset creation (collection, materials, caps, undo) |
| `install_smoke.py` | ok / FAILED | Installs the built zip into a throwaway profile, enables it, registers the panel, replays an offline sample |

CI runs the pure-Python suites on Python 3.11 and 3.13 and the Blender suites plus the packaged-extension install on Blender 4.2.23 in background mode. Locally I ran everything on Blender 5.2.2 LTS and Python 3.13.1; the 4.2 job is configured in `.github/workflows/ci.yml` but I did not run 4.2 myself for this page.

## Components

39 library entries (`libraries/openui-blender.library.json`). The model only sees what this host can draw.

| OpenUI component | Blender `UILayout` |
|---|---|
| `Stack` (column / row / wrap) | `layout.column()` / `layout.row()` / `layout.grid_flow()` |
| `Card`, `CardHeader` | `layout.box()` (variant `clear`: plain column), header labels |
| `TextContent`, `Label` | `layout.label()` (plain text, wrapped to the sidebar width) |
| `Callout` | box with icon; `alert` for warning / error |
| `Separator` | `layout.separator(type='LINE')` |
| `Tag`, `TagBlock` | boxed labels with icon |
| `Table`, `Col` | `layout.grid_flow(columns=n)` with a boxed header row |
| `Form`, `FormControl` | column, caption label, the field, dimmed hint |
| `Input`, `TextArea` | `layout.prop(slot, "s")` (`Input` password type: slot `p`) |
| `Select`, `SelectItem`, `RadioGroup`, `RadioItem` | enum slot `e`: dropdown / `expand=True` |
| `Slider` | float slot `n` with `slider=True` plus numeric field |
| `CheckBoxGroup`, `SwitchGroup` (+ items) | bool slot `b` per item (switch: toggle button) |
| `Button`, `Buttons` | `layout.operator("openui.dispatch")` |
| `Tabs`, `Accordion` (+ items) | `layout.operator("openui.toggle")` rows plus the selected content |
| `Steps`, `StepsItem` | numbered labels |
| `ProgressBar`, `Metric` | `layout.progress(...)`, boxed labels |
| `BarChart`, `LineChart`, `PieChart`, `Series` | `layout.progress` bars per label and series |
| `Icon` | `layout.label(icon=...)` |

Data-only helpers (`Col`, `Series`, `*Item`) are consumed by their parent.

## Host tools and safety

Tools the generated UI can call (`tools_core.py`): `get_selection`, `get_object_props`, `list_scene_objects` (read), `set_object_property`, `add_modifier` (write), and three asset tools: `build_house`, `build_props`, `add_primitive`.

What a model answer **can** do:

- Read names, types and whitelisted properties of up to 100 scene objects and 5 selected objects.
- Set `location`, `rotation_euler` (degrees), `scale`, `hide_viewport`, `material.base_color`, `material.roughness`, `material.metallic`, and parameters of modifiers of these types only: Subdivision, Bevel, Solidify, Decimate, Wireframe, Displace, Array. Values are bounded (for example location within 100000, scale 0.001 to 1000, subdivision levels 0 to 6).
- Writes happen only after you confirm (the first write of each generation; an unanswered popup counts as declined after 120 s), and run through `bpy.ops.openui.apply_write` with `{'REGISTER', 'UNDO'}`, so Ctrl+Z reverts them. The operator re-validates its payload with the same pure functions.

- Build assets: `build_house` (procedural low-poly house: walls per floor, gable, hip or flat roof, windows, door, chimney, as one mesh), `build_props` (crate, barrel, lamp post, bench, fence, rock; row or grid, seeded) and `add_primitive` (cube, cylinder, cone, UV sphere, ico sphere, plane, torus). Geometry is planned in pure Python (`assets_core.py`), everything lands in an `OpenUI Assets` collection with `OUI_`-prefixed names, numbers are clamped into documented ranges (the result lists what was clamped), and there are caps of 60 objects per call and 400 per generation. Same confirm-first rule and one undo step per call.

What it **cannot** do: run code or `eval`, touch files, the preferences, or other data blocks, use object names that fail validation, set anything off the whitelist, or call a tool that is not registered. Model text is shown as plain labels.

The network is only used when Offline mode is off, and only for the configured endpoint (declared in the manifest's `permissions`).

## Extending

- A new component: add its name to the `KEEP` list in `tools/gen_blender_library.py` (signatures come from the pinned upstream spec), regenerate (`python blender/tools/gen_blender_library.py`), and register a handler in `render/draw.py` with the `@handles("Name")` decorator that emits `UILayout` calls for the evaluated element.
- A new tool or modifier type: add the spec to `tools_core.py` (`MODIFIERS`, `_OBJECT_PROPS`, `specs()`), and the pure tests in `tests/run_tools_pure.py` will show what a bad value does.
- Samples: put a `.oui` plus `.stream.json` in `openui_blender/samples/` (`tools/sync_samples.py` keeps the shared recordings in step with the Godot project).

## Known gaps

- **Charts are progress bars.** `BarChart`, `LineChart` and `PieChart` are drawn as `layout.progress` rows per label and series; there is no plotted chart. `AreaChart`, `HorizontalBarChart`, `RadarChart`, `Image`, `ImageGallery`, `Carousel`, `Modal`, `DatePicker`, `IconButton`, `CodeBlock` and `MarkDownRenderer` are not in this host's library (Godot and PowerShell have them); an unknown component would show an "Unsupported" label.
- **Level 2 is run against headless fake renderers**, as the fixture README describes, not against real `UILayout`.
- Blender panels do not wrap text by themselves; the host estimates the sidebar width in characters and wraps to that.
- Slot keys switch from `f:form:name#Type` to `b:$var#Type` when a streamed Slider's binding argument arrives late, so one slot is recreated mid-stream (found by the live test, still open).
- `localeCompare` (`@Sort` on strings) approximates ICU root collation.
- Live-tested only against Nebius, one scenario (numbers above). 4.2 LTS is covered by the CI job, not by my local runs; no Blender older than 4.2 is supported.
- No GIF or video yet (placeholders at the top).

## License

[MIT](../LICENSE), Copyright (c) 2026 Amit Sharma. Third-party notices: [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md). Unofficial; not affiliated with Thesys.
