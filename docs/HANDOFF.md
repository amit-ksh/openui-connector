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
2. Real-model smoke test (OpenAI-compatible endpoint, `OPENUI_API_KEY`): dock and shop. The transport has only been tested against a fake server.
3. Live editor click-through (dock in the real editor: send, drag slider, confirm dialog, Ctrl+Z). Headless tests load the plugin but do not click.
4. Record the GIF and the 60 to 90 s demo video; fill the TODO markers in `README.md`.
5. Make the repo public, tag `v0.1.0`, create a release with the two zips and `SHA256SUMS.txt`.
6. Fresh-machine install test (new project, copy addon, enable, offline Send). Test on an older Godot (4.4) to confirm the declared minimum.
7. Submission form and public post (see `docs/11-submission-checklist.md`).
8. Optional: Godot Asset Library listing; enforce the remaining `docs/09-security.md` resource limits; markdown in `TextContent`; run Level 2 against real Controls.

## Rules and gotchas learned so far

- Pure GDScript only. No GDExtension, C#, or Node at runtime. Nothing under `core/ render/ net/ runtime/` may reference editor-only classes.
- **Do not copy code from competing entries** (e.g. `himanshu748/openui-blender`, `Marc-Dvci/blender-lang`, `NgDG24/openui-tui`). Porting the MIT reference `thesysdev/openui` is fine, with attribution in `THIRD_PARTY_NOTICES.md`.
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
