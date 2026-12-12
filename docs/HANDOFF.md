# Handoff prompt: continue the OpenUI Godot renderer

Copy everything below the line into the next agent.

---

You are continuing work on **openui-connector**, a native **OpenUI Lang renderer for Godot 4**, built for the Burn The Chat buildathon, **Renderer track**. Submissions close **Sun 2026-12-20 11:59 PM PT**. Plan to submit on Dec 19. Judges score three things equally: **spec coverage** (official conformance fixtures), **streaming** (native UI renders while the model streams), and **code quality** ("native to the platform and easy to pick up"). Someone else must be able to install the addon and run the example.

## Where things are

- Repo: `D:\personal\apps\burn-out\openui-connector`, branch `main`, private GitHub remote `amit-ksh/openui-connector`. License: MIT (`LICENSE`).
- Read first: `README.md`, `docs/README.md` (index), `docs/02-architecture.md`, `docs/05-godot-adapter.md`, `docs/10-testing-and-conformance.md`, `docs/11-submission-checklist.md`, `docs/12-decisions.md`.
- Godot **4.7.2-stable**, standard build. `tools/godot.sh` uses `$GODOT`, then `godot4`/`godot` on PATH, then the author's Windows download.
- Official fixtures (pinned, never edit): `spec-fixtures/1.0/`. Reference implementation (MIT): `thesysdev/openui`, `packages/lang-core/src`.

## Done so far

- `core/`: pure GDScript port of lang-core (lexer, parser incl. streaming, evaluator, store, merge, serialize, validation, query manager, host-agnostic `OUIRuntime`). Conformance **59/59** program and **12/12** interactions (`bash tools/conformance.sh`).
- `render/`: `OUIReconciler` (stable keys, once-per-frame, in-place updates), `OUIComponent` extension API, component renderers, `OUITheme`, markdown (escaped), animated charts. LibrarySpec `libraries/openui-godot.library.json` (50 entries).
- `net/`: OpenAI-compatible SSE client (`HTTPClient`, polled), replay client, prompt builder (golden-tested), messages.
- `runtime/openui_surface.gd`: `OpenUISurface` Control; `demo/shop/` themed in-game shop; `demo/render_demo.tscn`.
- `editor/` and `plugin.gd`: dock (prompt, live UI, source, diagnostics, history, offline samples, settings), `OUIEditorTools` host tools with whitelists, confirm dialog and `EditorUndoRedoManager`.
- Tests: `bash tools/test_all.sh` is green (program 59, interactions 12, render 32, prompt 5, transport 63, surface 34, editor 77, shop scene, editor plugin).
- CI: `.github/workflows/ci.yml` (Godot 4.7.2 linux, cached, SHA-512 checked; tests; packaging artifact). Written but **not yet seen running** on GitHub.
- Packaging: `bash tools/package.sh` writes `dist/openui-godot-<ver>.zip` (addon only), `dist/openui-godot-demo-<ver>.zip` and `SHA256SUMS.txt`.
- README with install, examples, "For judges", component table, SDK, safety, extension guide.
- MIT license chosen and added.

## Next tasks

1. Confirm CI is green on GitHub (first run), fix any Linux-only surprise.
2. ~~Real-model smoke test~~ Done for Nebius (see "Live tests and provider presets" below). Still to do: click through the dock with a live model in the real editor.
3. Live editor click-through (dock in the real editor: send, drag slider, confirm dialog, Ctrl+Z). Headless tests load the plugin but do not click.
4. Record the GIF and the 60 to 90 s demo video; fill the TODO markers in `README.md`.
5. Make the repo public, tag `v0.1.0`, create a release with the two zips and `SHA256SUMS.txt`.
6. Fresh-machine install test (new project, copy addon, enable, offline Send). Test on an older Godot (4.4) to confirm the declared minimum.
7. Submission form and public post (see `docs/11-submission-checklist.md`).
8. Optional: Godot Asset Library listing; enforce the remaining `docs/09-security.md` resource limits; markdown in `TextContent`; run Level 2 against real Controls.

## Rules and gotchas learned so far

- Pure GDScript only. No GDExtension, C#, or Node at runtime. Nothing under `core/ render/ net/ runtime/` may reference editor-only classes.
- **Do not copy code from competing entries** (other community renderers in this track). Porting the MIT reference `thesysdev/openui` is fine, with attribution in `THIRD_PARTY_NOTICES.md`.
- Numbers are always `float` in the core. Never use `str()` on numbers. Use `OUIEcma.number_to_string` and `to_js_string`.
- JS `Map.set` keeps the original position of a duplicate key, and so does Godot Dictionary assignment. **Don't erase and re-insert.**
- Never use a Dictionary as a Dictionary key (keys hash by value, and mutation breaks lookup). Use arrays with `is_same`.
- Compare containers by identity with `OUIAst.same` / `is_same`. GDScript `==` on Array/Dictionary compares by value. Check sentinels with `OUIAst.is_invalid` / `is_undefined`.
- Godot's `round()` rounds halves away from zero and `sort_custom` is not stable. Use `OUIEcma.math_round` and index-decorated sorts.
- At exit Godot may report a couple of resources still in use (the editor-plugin run); tests are unaffected.
- Keep docs in `docs/` current when decisions change (`docs/12-decisions.md`).
- Commit at each working checkpoint, and only when the tests pass. End commit messages with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- Ask before pushing, creating a remote or publishing anything. The license is MIT (`LICENSE`).

Start by reading the docs listed above, run `tools/conformance.sh` to confirm 59/59, then begin task 1.

## Live tests and provider presets (added after the three hosts existed)

- Presets (Nebius flash = default, Nebius Pro, OpenAI, Custom): `godot/addons/openui/net/providers.gd` (`OUIProviders`), `blender/openui_blender/net/providers.py`, `$script:Providers` in `powershell/OpenUI/Public/Endpoint.ps1` (`Set-OpenUIEndpoint -Provider`, `Show-OpenUI -Provider`). Key order: explicit, `OPENUI_API_KEY`, provider variable. Nebius needs `chat_template_kwargs.thinking=false` and `max_tokens` 12000 (thinking models otherwise answer empty or take 10-50 s).
- In-stream SSE error objects (HTTP 200) fail the request with the provider's message; each host has a test (transport_runner, run_net.py, Run-Wpf.ps1 with `FakeLlm.RawReplies`).
- Opt-in live suite, never in CI: `bash tools/live_test.sh [godot|blender|powershell|all] [runs]`. It reads only `NEBIUS_API_KEY` from the gitignored `.env.local` (never print or copy it). Runners: `godot/tests/live_runner.gd`, `blender/tests/live_blender.py`, `powershell/tests/Live-Wpf.ps1`. Hard failures: API error, nothing rendered, the generated button does not work. Program errors and node identity are reported, not failed (model dependent). Recordings go to `*/samples/live/` only when error free; the offline tests (editor_runner, run_blender_ui, Run-Wpf) parse them.
- Model-misuse rules: `OUIPromptBuilder.TOOL_USE_RULES` (Godot), `prompt_builder.TOOL_USE_RULES` (Blender), `PromptBuilder.ToolUseRules` (PowerShell) go in via `additionalRules` (surface, editor conversation, Blender conversation, PowerShell conversation) when tools exist. The golden prompt output is unchanged.
- Known model slips seen live: enum values outside the signature (Metric variant "info"), `@Haggle(it)` where a string is expected, Cards with shifted arguments, a Modal confirmation flow (the Modal is a separate window; the live test only checks that state changed).
- Findings left open: Blender slot keys switch from `f:form:name#Type` to `b:$var#Type` when a streamed Slider's binding argument arrives late (one slot is recreated mid-stream); editor `set_node_property` on `Sprite2D.frame` beyond the frame count logs an engine error (harmless); PowerShell time-to-first-token is slightly higher on 5.1 (HttpClient start-up) than on 7.


## Three submission entries (added on 2026-12-12)

The repo is now submitted as three Renderer-track entries, each with its own landing page: `godot/README.md`, `blender/README.md`, `powershell/README.md`. The root `README.md` is only an index. Checklist per entry: `docs/11-submission-checklist.md`.

- Packaging: `bash tools/package_all.sh` builds `dist/openui-godot-<v>.zip`, `openui-godot-demo-<v>.zip`, `openui_blender-<v>.zip` (Blender's own `extension build` when Blender is found, else a python zip with the same layout), `openui-powershell-<v>.zip` (`powershell/tools/package.ps1`, run with pwsh or powershell; module folder `OpenUI/` plus LICENSE, THIRD_PARTY_NOTICES.md, LICENSE-openui, no tests) and one combined `SHA256SUMS.txt`. CI job `package` runs it on ubuntu (pwsh is preinstalled there) and uploads the artifact `openui-release`.
- Install of each zip was verified from `dist/`: Godot (unzipped into an empty project, script loads, editor with the plugin enabled starts with no script errors), Blender (`extension install-file` into a throwaway profile, then `install_smoke.py`, on Blender 5.2.2), PowerShell (Expand-Archive to a temp folder, `Import-Module`, `Show-OpenUI -Source ... -Offscreen`, on 5.1 and 7.7.1).
- Test counts observed on 2026-12-12: Godot program 59, interactions 12, render 32, render extra 78, prompt 5, transport 72, surface 34, editor 83, duel 56, shop scene, duel scene and editor plugin ok. Blender (Python 3.13.1 and Blender 5.2.2): program 59, interactions 12, prompt 5, net 75, tools-pure 209, blender-ui 272, install smoke ok. PowerShell 5.1.26100 and 7.7.1: ascii ok, program 59, interactions 12, prompt 5, net 37, wpf 152. READMEs quote these; re-run and update them when a suite changes.
- Open items: GIF and video placeholders in all three READMEs; CI first run on GitHub (the Blender 4.2 and PowerShell jobs have not been seen green by me); the Blender zip has no LICENSE file inside (the manifest declares SPDX:MIT); `docs/06-blender-adapter.md` and `docs/00-track-fit-and-plan-review.md` still name other people's renderers, so they are deliberately not linked from the READMEs (consider trimming them before the repo goes public); Blender README documents that charts are progress bars and that several components (Image, Carousel, Modal, DatePicker, more charts) are not in the Blender library.
- Known problems to fix if time allows: Blender slot key switch when a streamed Slider's binding arrives late; unsigned scripts need `RemoteSigned` on Windows PowerShell 5.1 (documented in the PowerShell README).


## Blender asset tools (added 2026-12-13)

`blender/openui_blender/assets_core.py` (pure: schemas, clamping, low-poly geometry plans) plus `tools.py` (`create_assets`, bpy.data only, inside `openui.apply_write`) add `build_house`, `build_props` and `add_primitive` host tools. Caps: 60 objects per call, 400 per generation; output goes to the `OpenUI Assets` collection. Demo video: `python -I tools/video/make_blender_demo.py --auto 5` (install frames, a live Nebius run that builds a house and props, ElevenLabs narration).
