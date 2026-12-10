# 04: Library and Dependency Management

"Library" means two different things here, and the docs keep them apart:
- **Component library**: the OpenUI `LibrarySpec` that tells the model and the core which components exist (section A).
- **Code dependencies**: third-party code, the shared core across hosts, licenses and packaging (section B).

---

## A. Component libraries

### A1. Format: `LibrarySpec` JSON is the single source of truth

OpenUI's JS libraries are written with Zod (`defineComponent`/`createLibrary`), but the portable form is `library.toSpec()`, a JSON document (prompt.md §2):

```jsonc
{
  "id": "openui-godot", "version": "0.1.0", "root": "Stack",
  "schema": { "properties": {...}, "$defs": {...}, "functions": {...}, "actions": {...} },
  "components": { "Name": { "signature": "...", "description": "..." } },
  "componentGroups": [ { "name": "Layout", "components": [...], "notes": [...] } ],
  "functions": {...}, "actions": {...}
}
```

We author our host libraries **directly as LibrarySpec JSON** in `libraries/`. That gives us:
- Core: positional order (key order of `$defs.X.properties`), `required`, defaults, enum checks, slot types (`$ref`)
- Prompt: the generator reads `components[*].signature` and `description`, plus groups
- Renderer: the library also lists which widget factory draws each component (in a sidecar map, not in the spec)

Because signatures duplicate the schema, a dev tool (`tools/check-library`) **checks that every signature matches its schema** (prop order, optionality, binding markers). Bindable props show only as `$binding<T>` in the signature. That is the only place this information exists.

### A2. Component set: start from the official vocabulary

Reuse the names and prop orders from the official default library (`@openuidev/react-ui` `openuiLibrary`) wherever they exist. Models have seen those names, the cookbook uses them, and judges will try them. Then add host-native extras.

| Group | Components (Godot target) | Godot widget |
|-------|---------------------------|--------------|
| Layout | Stack, Card, CardHeader, Tabs/TabItem, Separator, ScrollArea | VBox/HBox/FlowContainer, PanelContainer, TabContainer, HSeparator, ScrollContainer |
| Text | TextContent, Header, Tag, Callout | Label/RichTextLabel, Label + StyleBox |
| Data | Metric/Stat, Table/Col, List, ProgressBar, BarChart, LineChart, PieChart | Label pairs, Tree (columns), ItemList, ProgressBar, custom `_draw` Controls |
| Input | Form, FormControl, Input, TextArea, Select/SelectItem, Checkbox, Switch, Slider, ColorPicker, Buttons, Button | LineEdit, TextEdit, OptionButton, CheckBox, CheckButton, HSlider + SpinBox, ColorPickerButton, Button |
| Media | Image (res:// or URL), Icon | TextureRect |
| Godot-native extras | NodeRef (shows a scene node), Vector3Input | Button with icon, 3 SpinBoxes |

**Day 0 task:** generate the official library's exact signatures (`npx @openuidev/cli generate --spec`, or `openuiLibrary.toSpec()` in a scratch Node script) and save them as `libraries/upstream/openui-react-ui.spec.json`. Mirror its names and prop order for every component we share. Record the upstream package version.

### A3. Library variants

| Library | Used by | Notes |
|---------|---------|-------|
| `fixtures` (official `library.json`) | Conformance runner only | Never edited. Vendored. |
| `openui-godot-editor` | Editor dock | Full set + editor host tools (inspect node, set property, create node) |
| `openui-godot-runtime` | `OpenUISurface` in games | Same components; tools are supplied **by the game developer**. No editor tools ever. |
| Game-defined | Developers | `OpenUILibrary.extend()` in GDScript: add, override or remove components (mirrors `library.extend`) |

### A4. Versioning

Five independent version numbers (from the spec, kept):
1. **Protocol**: OpenUI Lang `1.0`, plus the fixture commit SHA
2. **Core**: `openui-godot` addon semver
3. **Library**: `id@version` in each LibrarySpec. Stored messages carry `]]>openui:content?library=openui-godot%400.1.0`
4. **Adapter/host**: supported Godot range (target 4.3+. Verify the lowest version that has the APIs we use, and test on the latest stable)
5. **Prompt**: hash of the generated system prompt, logged with each generation

Backward-compatibility rules for libraries (prompt.md): **add props only at the end, never reorder or remove, a new required prop needs a default.** CI fails a library change that breaks this, by diffing against the last released spec.

---

## B. Code dependencies and the shared core

### B1. Decision: one native core per language, conformance as the contract (ADR-002)

| Option | Pros | Cons | Verdict |
|--------|------|------|---------|
| Rust core (`wenod/openui-lang`, MIT) + GDExtension + PyO3 | One implementation, already conformant | Per-platform binaries for Godot (Win/Mac/Linux, x86/arm), Blender wheels, build toolchain; judges score "native to the platform and easy to pick up"; it is someone else's core | No for the hackathon |
| Sidecar process (Node running `lang-core`) | Official parser | Requires Node; IPC; not native; fails "install and run" simplicity | No |
| **Pure GDScript core, later pure Python, later C#** | Drop-in install, no binaries, idiomatic, readable by host devs, fully ours | Three implementations to keep in sync | **Yes**, kept in sync by shared fixtures + shared golden tests |

Drift control: all ports run the **same official fixtures** and the **same extra golden tests** (`tests/golden/*.oui` with expected canonical JSON, shared across languages in the repo root). A port is "done" only at 59/59 + 12/12.

### B2. Third-party code policy

- **Runtime dependencies: zero** for the Godot addon (Godot built-ins only: `HTTPClient`, `JSON`, `RegEx`, `Control` nodes). The same applies to Blender (stdlib + `bpy`) and PowerShell (PowerShell 7 + .NET BCL).
- **Dev-only tools** (Node scripts for prompt goldens, fixture sync) live in `tools/` with a lockfile and never ship.
- **Reading other implementations is fine; copying needs a license check.** `thesysdev/openui` is MIT, so porting logic from `lang-core` is allowed with attribution in `THIRD_PARTY_NOTICES.md`. Competitor entries (MIT) may be read for reference. **Do not copy their code** into our entry. Originality matters to judges, and it avoids any dispute.
- Vendored fixtures: copy `spec/fixtures/1.0/` with its LICENSE notice. Pin the commit SHA in `spec-fixtures/PINNED.md`. `tools/sync-fixtures` re-pulls and shows a diff.
- Fonts and icons: only CC0 or OFL, listed in notices. Prefer Godot's built-in editor icons in the dock.

### B3. Packaging and distribution per host

| Host | Package | Install path for judges | Notes |
|------|---------|-------------------------|-------|
| Godot | `openui-godot-vX.Y.Z.zip` containing `addons/openui/` + a separate demo project zip | Copy the folder, then Project Settings → Plugins → enable. Or open the demo project directly. | Asset Library submission optional (review takes days) |
| Blender (P1) | Extension zip with `blender_manifest.toml` | Edit → Preferences → Get Extensions → Install from Disk | Blender 4.2+ extensions; no wheels needed if pure Python |
| PowerShell (P2) | Module `OpenUI` (`.psd1/.psm1`) | `Install-Module OpenUI -Scope CurrentUser` (PSGallery) or zip | PowerShell 7.4+ first |

Releases: GitHub Releases with tags, a CHANGELOG, and SHA-256 checksums. No auto-update.

### B4. Secrets and config

- API keys are never stored in the project folder (it gets committed). Godot: store them in `EditorSettings` (per user, editor dock) or read an environment variable (`OPENUI_API_KEY`). Runtime SDK: the game supplies the key or its own backend URL. Shipping a key inside an exported game is documented as unsafe.
- Generated `.oui` sources and recordings may be saved in the project. They never contain keys.
