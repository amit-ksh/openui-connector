# 09: Security (hackathon scope)

The spec's threat model is right. This is the subset we implement now. The rest is marked *later*.

## Rules (must hold in every adapter)

1. **OpenUI Lang describes UI. It never executes code.** No `Expression`, `eval`, `exec`, `Invoke-Expression`, `load()`, or generated scripts in any host.
2. **Only registered tools and actions run.** Unknown tool → `tool-not-found`. Unknown `@function` → `unknown-function`. Both fail closed.
3. **Mutations need confirmation in trusted chrome.** The dialog is built by the adapter, not by model output. It shows the tool, target, arguments and before/after where known. Model-generated UI cannot render something that looks like it (dialogs use a distinct style and are modal).
4. **Undo** for every editor mutation (Godot `EditorUndoRedoManager`, Blender operator `UNDO`).
5. **Model output and project metadata are untrusted data.** Node names, asset names and tool results go to the model as delimited JSON data. In widgets, text is rendered as plain text: escape BBCode in `RichTextLabel` and never pass raw text to rich-text parsers.
6. **Resource limits** in the core: source ≤ 256 KB, statements ≤ 2,000, nesting depth ≤ 64, components per tree ≤ 5,000, `@Each` output ≤ 2,000, string ≤ 64 KB, query timeout 10 s, ≤ 4 concurrent queries, refresh interval ≥ 1 s. Exceeding a limit gives a diagnostic, not a crash.
7. **Secrets:** keys only in per-user settings or env vars. Never in `res://`, recordings, logs or the context sent to the model.
8. **`@OpenUrl`** asks before opening, and only for `http(s)` URLs.
9. **Images** from URLs are off by default in the editor library. When on: https only, size cap, image formats only.

## Permission tiers (simplified)

| Tier | Examples | Default |
|------|----------|---------|
| read | `get_selection`, `list_scene_nodes` | allowed, capped output |
| ui state | `@Set`, form typing | allowed |
| low mutation | `set_node_property` on whitelisted props | confirm (option "don't ask again this session") |
| medium | `create_node` | always confirm |
| high / prohibited | delete, file writes, project settings, scripts | **not offered as tools** |

*Later:* audit log, per-project policy files, opt-in diagnostics upload, signed releases.
