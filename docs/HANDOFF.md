# Handoff prompt: continue the OpenUI Godot renderer

Copy everything below the line into the next agent.

---

You are continuing work on **openui-connector**, a native **OpenUI Lang renderer for Godot 4**, built for the Burn The Chat buildathon, **Renderer track**. Submissions close **Sun 2026-12-20 11:59 PM PT**. Plan to submit on Dec 19. Judges score three things equally: **spec coverage** (official conformance fixtures), **streaming** (native UI renders while the model streams), and **code quality** ("native to the platform and easy to pick up"). Someone else must be able to install the addon and run the example.

## Where things are

- Repo: `D:\personal\apps\burn-out\openui-connector`, git branch `main`, last commit `044ed8b`. Nothing is pushed and there is no remote.
- Read first: `docs/README.md` (index), then `docs/01-scope-and-roadmap.md` (day-by-day plan and cut lines), `docs/02-architecture.md`, `docs/05-godot-adapter.md`, `docs/10-testing-and-conformance.md`, `docs/12-decisions.md`.
- Godot: **4.7.2-stable, standard build** at `C:\Users\ksami\Downloads\Godot_v4.7.2-stable_win64.exe`. `tools/godot.sh` uses it unless the `GODOT` env var is set. Export templates are not installed yet.
- Godot project: `godot/` (`project.godot`). Addon: `godot/addons/openui/`. Only `core/` has code. `plugin.gd` is a stub. `render/`, `net/`, `editor/`, `runtime/`, `samples/` and `libraries/` are empty.
- Official fixtures (pinned, never edit): `spec-fixtures/1.0/` (README.md explains the format), plus `library.json` (the test library).
- Reference implementation, MIT, the source of truth when the spec is ambiguous: `thesysdev/openui`, `packages/lang-core/src` (parser in `parser/`, runtime in `runtime/`) and `packages/react-lang`. Get it with a sparse clone into a temp folder. In Git Bash, set `MSYS_NO_PATHCONV=1` for `git sparse-checkout set --no-cone /spec/ /packages/lang-core/src/ /packages/react-lang/src/`. The spec is `spec/language.md`, and `spec/prompt.md` covers the LibrarySpec, the system prompt and stored messages.

## Done so far

The pure GDScript port of lang-core is in `godot/addons/openui/core/`. Class names have an `OUI` prefix:
`ecma.gd` (JS ToNumber, loose equality, Number::toString via `String.num_scientific`, Math.round, an approximation of localeCompare), `lexer.gd`, `expr_parser.gd` (Pratt parser), `source.gd` (fences, comments, auto_close, statement split), `library.gd` (LibrarySpec → params, call registry, bindable props from `$binding<` signatures, host `functions`), `ast.gd` (helpers and the `INVALID`/`UNDEFINED`/`OWN_STEP` sentinels), `validation.gd`, `materialize.gd`, `parser.gd` (`OUIParser.parse()` and the streaming `OUIParser.Stream` with `push(chunk, complete)` and `result(complete)`), `evaluator.gd` (`OUIEval.evaluate`, `evaluate_element`, action plans, `@Each`), `store.gd`, `merge.gd`, `serialize.gd`, `rules.gd`.

**Conformance Level 1 passes: 59/59.** Run `tools/conformance.sh` (add `--case <substr>` and `--verbose` as needed). It imports the project, then runs `godot --headless --path godot --script res://tests/conformance_runner.gd`. If class_name lookups fail, run `tools/godot.sh --headless --path godot --import` once first.

## Next tasks, in order (see roadmap Days 4 to 9)

1. **Level 2 interaction conformance (12 cases with `interactions.json`).** Build `core/runtime.gd`, a host-agnostic runtime. It holds the parse result, the store, form state (`{value, componentType}` per field inside a `Form`, page-level otherwise), and dispatches action plans. Plans run in order, a failed mutation stops the rest, and `@Set` evaluates its value at click time. It runs queries after stream end, with dependency/state re-runs, waitFor, and dropping stale results. Mutations go through `@Run` with `{status, data, error}`. Host events have the shape `{type, humanFriendlyMessage, params, formName?, formState}`. A Button with no action sends its label as a `continue_conversation`. Add `godot/tests/interaction_runner.gd`, which uses headless fake renderers for Form, Input and Button and follows the fixture README rules (`click`, `type`, `tool`; compare events on listed keys only, state key by key, and optional `toolCalls`). Port behaviour from `lang-core/src/runtime/renderer/*` and `runtime/queryManager.ts`, and check against `packages/react-lang/src/__tests__/conformance.interactions.test.tsx`. Target **12/12**, and keep 59/59.
2. **Reconciler + Godot components** (`render/`). Map the evaluated tree `{type, props, statementId/componentId}` to native Controls with stable keys (statement id + path). Update in place, reorder with `move_child`, keep focus and caret, apply once per frame, and wire two-way bindings to the runtime. Build the component library as LibrarySpec JSON in `addons/openui/libraries/openui-godot.library.json`. Mirror official `@openuidev/react-ui` names and prop order (generate their spec with `npx @openuidev/cli generate --spec`). The target component table is in docs/04 and docs/05.
3. **Transport and prompt** (`net/`): an OpenAI-compatible streaming SSE client on `HTTPClient` polled in `_process`, with partial UTF-8 handling, cancel and session ids. Add a system prompt generator from the LibrarySpec (prompt.md §4), golden-tested against lang-core output. The API key goes in EditorSettings or the `OPENUI_API_KEY` env var, never in `res://`.
4. **Editor dock** (prompt, settings, live UI, source, diagnostics, offline replay of recorded `samples/*.stream.json`) and host tools (`get_selection`, `set_node_property` via `EditorUndoRedoManager` with a confirm dialog).
5. **Runtime SDK**: an `OpenUISurface` Control (class_name), with no editor APIs, plus a demo game scene (an in-game shop).
6. CI workflow (headless Godot, both conformance levels, badge), README with a "For judges" section, release zip, demo video.

## Rules and gotchas learned so far

- Pure GDScript only. No GDExtension, C#, or Node at runtime. Nothing under `core/ render/ net/ runtime/` may reference editor-only classes.
- **Do not copy code from competing entries** (e.g. `himanshu748/openui-blender`, `Marc-Dvci/blender-lang`, `NgDG24/openui-tui`). Porting the MIT reference `thesysdev/openui` is fine, with attribution in `THIRD_PARTY_NOTICES.md`.
- Numbers are always `float` in the core. Never use `str()` on numbers. Use `OUIEcma.number_to_string` and `to_js_string`.
- JS `Map.set` keeps the original position of a duplicate key, and so does Godot Dictionary assignment. **Don't erase and re-insert.**
- Never use a Dictionary as a Dictionary key (keys hash by value, and mutation breaks lookup). Use arrays with `is_same`.
- Compare containers by identity with `OUIAst.same` / `is_same`. GDScript `==` on Array/Dictionary compares by value. Check sentinels with `OUIAst.is_invalid` / `is_undefined`.
- Godot's `round()` rounds halves away from zero and `sort_custom` is not stable. Use `OUIEcma.math_round` and index-decorated sorts.
- Known issue: about 133 ObjectDB instances leak at exit, probably lambdas captured in static vars or cyclic refs. Fix it before CI.
- Keep docs in `docs/` current when decisions change (`docs/12-decisions.md`).
- Commit at each working checkpoint, and only when the tests pass. End commit messages with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- Ask before pushing, creating a remote or publishing anything. No LICENSE file has been chosen yet (the docs assume MIT), so ask the owner.

Start by reading the docs listed above, run `tools/conformance.sh` to confirm 59/59, then begin task 1.
