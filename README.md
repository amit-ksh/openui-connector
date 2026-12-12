# OpenUI connector

**One OpenUI Lang design, three native renderers: Godot, Blender and PowerShell (WPF).** Each host reads OpenUI Lang (generative UI from an LLM), draws real native widgets, and renders them live while the answer streams. Each is a self-contained, installable entry with its own README.

[![CI](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml/badge.svg)](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml)
![Conformance](https://img.shields.io/badge/OpenUI%20conformance-59%2F59%20%C2%B7%2012%2F12-brightgreen)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

> Unofficial. Not affiliated with Thesys. The cores port the logic of the MIT-licensed [OpenUI](https://github.com/thesysdev/openui) language runtime. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Built for the Burn The Chat buildathon, Renderer track, as three entries from one repository.

## The three entries

| Entry | Platform and core | What you get | Install in one line | |
|---|---|---|---|---|
| **[Godot](godot/README.md)** | Godot 4.4+ (tested on 4.7.2), pure GDScript | Editor dock that streams UI into real Controls, plus the `OpenUISurface` runtime SDK and a themed in-game shop demo | Unzip `openui-godot-0.1.0.zip` into your project, enable the plugin | [godot/](godot/README.md) |
| **[Blender](blender/README.md)** | Blender 4.2 LTS+ extension, pure Python | Sidebar panel in the 3D Viewport that streams into `UILayout`, with undoable whitelisted object, material and modifier tools | Preferences > Get Extensions > Install from Disk > `openui_blender-0.1.0.zip` | [blender/](blender/README.md) |
| **[PowerShell](powershell/README.md)** | Windows PowerShell 5.1 and PowerShell 7, C# core compiled at import, WPF windows | `Show-OpenUI`: native WPF windows from a prompt or from pipeline objects, `Register-OpenUITool` for safe tools | `Expand-Archive openui-powershell-0.1.0.zip`, then `Import-Module .\OpenUI\OpenUI.psd1` | [powershell/](powershell/README.md) |

Every entry has an offline mode (recorded streams, no key, no network) so you can try it straight after installing, and live presets for OpenAI-compatible endpoints (Nebius DeepSeek V4.1 Flash is the default preset).

**User guide for all three:** [docs/guide.html](docs/guide.html), one page covering install, first UI, tools, safety and connecting a model. Download it or clone the repo and open it in a browser (GitHub shows HTML files as source).

## Shared conformance

All three cores run the same official OpenUI 1.0 fixtures, pinned and unedited in [`spec-fixtures/1.0/`](spec-fixtures/PINNED.md), and the system prompt of each is byte-compared against reference output (`godot/tests/golden/`). Observed in this repository:

| Core | Language | Level 1, program | Level 2, interactions | Prompt goldens |
|---|---|---:|---:|---:|
| Godot | GDScript | 59/59 | 12/12 | 5/5 |
| Blender | Python | 59/59 | 12/12 | 5/5 |
| PowerShell | C# | 59/59 | 12/12 | 5/5 |

Level 2 runs against headless fake renderers, as the fixture README describes; each host's real widget wiring has its own tests (counts are in each README). Per-area results and the known gaps are in each entry's "For judges" section.

## Run the tests

```
bash tools/test_all.sh                                  # Godot (needs a Godot 4 binary: GODOT=/path/to/godot)
bash blender/tools/test.sh                              # Blender (system Python, then Blender's Python when found)
powershell -NoProfile -File powershell\tools\test.ps1   # Windows PowerShell 5.1
pwsh -NoProfile -File powershell\tools\test.ps1         # PowerShell 7
```

## Release archives

```
bash tools/package_all.sh        # dist/ gets all four zips and one SHA256SUMS.txt
```

| Archive | Contents |
|---|---|
| `openui-godot-<v>.zip` | `addons/openui/` (unzip into a project root) |
| `openui-godot-demo-<v>.zip` | the complete `godot/` project (addon, demo, tests) |
| `openui_blender-<v>.zip` | the Blender extension (`blender_manifest.toml` and `__init__.py` at the root) |
| `openui-powershell-<v>.zip` | the `OpenUI/` module folder (no tests) |

## Repository layout

| Folder | What is in it |
|---|---|
| `godot/` | Godot project: `addons/openui/` (the addon), `demo/`, `tests/` |
| `blender/` | `openui_blender/` (the extension), `tests/`, `tools/` |
| `powershell/` | `OpenUI/` (the module), `tests/`, `tools/` |
| `spec-fixtures/` | Official OpenUI conformance fixtures, never edited |
| `tools/` | Cross-host scripts: tests, packaging, opt-in live tests |
| `docs/` | The user guide, design notes, decisions and handoff |
| `.github/workflows/ci.yml` | Godot, Blender (4.2 LTS) and PowerShell (5.1 and 7) tests, plus packaging |

Design notes: [architecture](docs/02-architecture.md), [Godot](docs/05-godot-adapter.md), [PowerShell](docs/07-powershell-adapter.md), [security](docs/09-security.md), [testing](docs/10-testing-and-conformance.md), [decisions](docs/12-decisions.md), [submission checklist](docs/11-submission-checklist.md), [handoff](docs/HANDOFF.md).

## License

[MIT](LICENSE), Copyright (c) 2026 Amit Sharma. Third-party notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Unofficial; not affiliated with Thesys.
