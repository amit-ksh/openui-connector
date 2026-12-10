# 02: Architecture

## Principles

1. **Conformance-first core, host-agnostic.** The core never touches host UI. It takes text in and emits an evaluated tree, state, errors and effects. This is what the fixtures test.
2. **Same architecture per language, not a shared binary** (for now). Godot uses GDScript, Blender uses Python, PowerShell uses C#/.NET or PowerShell classes. Every port runs the same official fixtures. See [ADR-002](12-decisions.md).
3. **The runtime never acts by itself.** It returns effects (run this tool, emit this host event, redraw). The adapter carries them out. This keeps the security boundary in one place.
4. **Native widgets, reconciled.** Each evaluated node maps to a native widget with a stable key. Chunks patch widgets in place. They do not rebuild the tree.
5. **The library spec is the contract** between model, core and renderer.

## Layers

```
  Model endpoint (OpenAI-compatible, streaming)
        │ SSE text deltas
  ┌─────▼──────────────────────────────────────────────┐
  │ Transport          HTTP stream, cancel, timeout    │  adapter-specific (HTTPClient / urllib / HttpClient)
  ├────────────────────────────────────────────────────┤
  │ Message layer      ]]>openui: markers, fences,     │
  │                    history, error feedback         │
  ├────────────────────────────────────────────────────┤  ┐
  │ Lexer → Parser     statements, expressions         │  │
  │ StreamingParser    completed prefix + pending tail │  │ CORE
  │ Validator          LibrarySpec schema, positional  │  │ (one per language,
  │ Evaluator          refs, ops, built-ins, @Each     │  │  same fixtures)
  │ Runtime            state store, forms, validation, │  │
  │                    queries, mutations, actions,    │  │
  │                    edit merge                      │  │
  └─────┬──────────────────────────────────────────────┘  ┘
        │ EvaluatedTree {type, props, key} + state + errors + effects
  ┌─────▼──────────────────────────────────────────────┐
  │ Reconciler         keyed diff → create/update/     │  adapter-specific
  │                    move/free native widgets        │
  │ Component library  name → native widget factory    │
  │ Host bridge        tools (Query/Mutation), custom  │
  │                    actions, confirm, undo          │
  │ Shell UI           dock / panel / window / surface │
  └────────────────────────────────────────────────────┘
```

## Core API (language-neutral)

```text
LibrarySpec.load(json) -> Library            # ordered props, root, functions, actions

Parser(library).parse(text) -> ParseResult    # batch
StreamingParser(library)
  .push(chunk) -> ParseResult                 # valid result after every chunk
  .end() -> ParseResult                       # must equal batch parse of full text

ParseResult {
  statements: ordered map name -> Statement
  root: Statement | null
  errors: [Error{code, statementId, component, path, message, hint, severity}]
  unresolved: set<string>, orphans: set<string>, incomplete: bool
}

Runtime(library, functions, host)
  .load(parse_result)                         # init state defaults, never overwrite user values
  .tree() -> Node | null                      # evaluated {type, props, key}
  .set_field(form, name, value)               # from widgets
  .dispatch(action_plan)                      # Set/Reset/Run/ToAssistant/OpenUrl/custom
  .on_stream_end()                            # starts queries
  .merge_edit(patch_text)                     # edit mode
  signals: changed(), host_event(event), tool_call(name, args, callback)
```

`Node` is the canonical fixture shape plus a `key`: `{type, props, key}`. Keys are derived from the **statement id plus the path within the statement** (e.g. `card1/children/2`), so a node keeps its widget across chunks and re-evaluations. `@Each` items use the template key plus the index.

## Streaming pipeline

```
chunk → message layer (hold back partial marker lines)
      → StreamingParser.push
          completed statements: parsed once, cached forever
          pending tail: implicit close (strings, brackets) → parse → never overrides completed
      → Runtime.load (new defaults only)  → tree()
      → Reconciler.apply(tree)  (debounced to once per frame)
end   → StreamingParser.end → Runtime.on_stream_end (queries start) → final apply
      → errors (not warnings) available to send back to the model
```

Rules:
- Transport chunks are not statement boundaries. Never assume they are.
- Parse and evaluate synchronously in GDScript on the main thread at first. Inputs are small (a few KB) and we coalesce to one apply per frame. Move to a `WorkerThreadPool` task only if profiling shows frame spikes. Blender requires main-thread UI anyway.
- Errors are held until stream end (matching the React renderer). Mid-stream, the diagnostics panel shows a "streaming…" state.

## Reconciler

- Input: previous tree and new tree. Output: minimal widget operations.
- Match by `key`, then by `type`. Same key and type means update props in place. A type change means replace the widget.
- Children are reordered with `move_child` and never freed and recreated when only order changed.
- Focus and caret position survive updates. Never set a `LineEdit.text` that the user is typing into unless the value really changed from outside.
- Two-way bindings: widget signal → `runtime.set_field` → state change → re-evaluate → reconcile (the bound widget is skipped when its value already matches).

## Adapter contract

The spec's `ForgeAdapter` interface, trimmed to what we need:

```text
Adapter
  library_spec() -> LibrarySpec JSON          # the capability profile
  functions() -> {name: callable}             # custom @functions
  tools() -> {name: Tool{description, input_schema, output_schema, risk, run(args)}}
  create_surface(parent) -> Surface
  Surface.apply(tree, state)                   # via reconciler
  confirm(request) -> bool                     # trusted host chrome, never model UI
  undo_scope(label, fn)                        # host undo where it exists
```

Capability profile: the `LibrarySpec` is the profile. A component the host cannot draw is left out of the library, so the model never sees it. An unknown component from the model gets `unknown-component` from the core and a visible diagnostic. Nothing is dropped silently.

## Repository layout (monorepo)

```
openui-connector/
  docs/                         this folder
  spec-fixtures/1.0/            vendored official fixtures (pinned commit, MIT notice)
  libraries/                    shared component-library sources (see doc 04)
    openui-godot.library.json
  godot/                        Godot project = dev host + sample + tests
    project.godot
    addons/openui/
      plugin.cfg  plugin.gd     editor plugin entry
      core/                     lexer.gd parser.gd streaming_parser.gd evaluator.gd
                                runtime.gd library.gd ecma.gd merge.gd errors.gd
      render/                   reconciler.gd components/*.gd theme/
      net/                      sse_client.gd chat_client.gd prompt.gd messages.gd
      editor/                   dock.tscn dock.gd settings.gd host_tools.gd
      runtime/                  openui_surface.gd (class_name OpenUISurface)
      samples/                  *.oui and recorded *.stream.json
      LICENSE  README.md
    tests/                      conformance_runner.gd interaction_runner.gd unit/
    demo/                       sample game scene
  blender/                      (P1) openui_blender/ extension
  powershell/                   (P2) OpenUI module
  tools/                        prompt golden generator (Node, dev-only), recording tool
  .github/workflows/ci.yml      headless Godot conformance
```

The addon folder is self-contained: copying `addons/openui/` into any Godot project is the whole install. The editor code lives in `editor/`, and nothing under `core/`, `render/`, `net/` or `runtime/` may reference `EditorInterface` or other editor-only classes, so exported games work.
