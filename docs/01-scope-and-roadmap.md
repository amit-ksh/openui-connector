# 01: Scope and Roadmap

Today: Thu 2026-12-10. Hard deadline: **Sun 2026-12-20, 11:59 PM PT** (Mon Dec 21, about 13:29 IST). Plan to submit on **Dec 19** and keep Dec 20 as buffer. Edits are allowed until the deadline, but changing the repo link or the demo needs a new post and review.

## Definition of done (submission)

- [x] `addons/openui/` Godot 4.x addon, installable from a release ZIP (Asset Library submission is a bonus, not required)
- [x] Pure GDScript: no GDExtension binaries, no C#, no Node at runtime
- [x] OpenUI Lang 1.0 parser, streaming parser, evaluator, state store, query/mutation runtime, edit merge
- [x] **Official conformance: 59/59 program cases and 12/12 interaction cases**, run headless in CI with a badge (conformance done; CI workflow written, first GitHub run pending)
- [x] Godot component library (target 20 to 25 components) authored as a `LibrarySpec` JSON, with the system prompt generated from it
- [ ] Streaming from a real OpenAI-compatible endpoint, progressive native render, stable node reuse (no full rebuild per chunk)
- [x] **Editor dock**: prompt box, endpoint settings, generated UI, source view, diagnostics, offline samples
- [x] **Runtime SDK**: `OpenUISurface` Control node usable in a game, plus a sample game scene
- [x] Host tools: 3 to 5 typed query/mutation tools (read selected node, set a property with UndoRedo, list scene nodes...)
- [x] Offline replay mode: recorded streams play back with realistic timing, so the example works with no API key
- [x] README with install steps, a "For judges" section, a component table and conformance figures
- [ ] Demo video of about 60 to 90 s, the public post, and the form submission

## Day-by-day plan

| Day | Date | Goal | Exit check |
|-----|------|------|------------|
| 0 | Thu 10 | Docs (this), repo init, install Godot 4.x stable, vendor fixtures, spike | Godot runs headless: `godot --headless --script` prints JSON |
| 1 | Fri 11 | Lexer + batch parser + statement classification + entry/root rules | `grammar/` and `entry/` fixtures pass |
| 2 | Sat 12 | Evaluator: expressions, ECMAScript semantics, built-ins, `@Each`, refs, orphans, errors and schema validation | `evaluation/` and `errors/` pass |
| 3 | Sun 13 | Streaming parser (pending tail, implicit closing), state store, edit merge | `streaming/`, `state/` (program), `editing/` pass. **Level 1: 59/59** |
| 4 | Mon 14 | Renderer: node-to-Control reconciler, core components (layout, text, button, input, select, table), interaction runtime | **Level 2: 12/12** interaction fixtures, via a headless renderer harness |
| 5 | Tue 15 | Transport (streaming SSE via `HTTPClient`), system prompt generator, editor dock v1 | Real model answer streams into the dock |
| 6 | Wed 16 | Full Godot library (charts, tabs, progress, image, color picker, sliders...), queries/mutations wired to host tools, UndoRedo | Editor demo scenario works end to end |
| 7 | Thu 17 | Runtime SDK + sample game scene (e.g. in-game shop or character panel), offline replay recordings | Exported build of the sample runs |
| 8 | Fri 18 | Polish: theme, focus and keyboard, errors fed back to the model, README, CI, release ZIP; **decide on Blender** | Fresh-machine install test passes |
| 9 | Sat 19 | Record and edit the demo video, publish the release, post, **submit** | Submission shows in /submissions/ |
| 10 | Sun 20 | Buffer only: fixes, README edits. No new features. | |

**Cut lines if behind** (cut from the bottom first):
1. Blender second entry
2. Runtime SDK sample game (keep the `OpenUISurface` node, drop the polished game)
3. Charts and less common components
4. Edit-merge UX (keep the merge in core, because fixtures need it)

**Never cut:** conformance, streaming, install path, offline example, video.

## Post-hackathon phases (direction only)

| Phase | Content |
|-------|---------|
| P1 Blender | Port the core to Python (same architecture and fixture harness), N-panel `UILayout` renderer, Blender Extension packaging. Differentiate from the existing two entries. See [06](06-blender-adapter.md). |
| P2 PowerShell | PowerShell 7 module. Preferred: WPF window renderer (Windows-native UI). Optional: a console renderer. See [07](07-powershell-adapter.md). |
| P3 Unity | UPM package, C# core (or reuse the community .NET `OpenUI.Lang.Core` after a license and conformance check), UI Toolkit renderer |
| P4 Hardening | Adapter template, shared fixture runner across languages, signed releases, Asset Library and Blender Extensions listings, docs site |

## Team split (if more than one person)

- A: core (lexer, parser, evaluator, streaming, conformance harness): days 1 to 4
- B: Godot renderer, dock, runtime SDK, library: days 3 to 8
- C: transport, prompt generator, host tools, recordings, README, video: days 4 to 9
