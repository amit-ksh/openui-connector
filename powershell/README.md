# OpenUI for PowerShell

**Native Windows desktop UI (WPF) driven from PowerShell.** One cmdlet turns an OpenUI Lang answer, or the objects in your pipeline, into a real WPF window that fills in live while the model streams. Works on Windows PowerShell 5.1 and PowerShell 7, with no .NET SDK, no build step and no binaries in the package.

[![CI](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml/badge.svg)](https://github.com/amit-ksh/openui-connector/actions/workflows/ci.yml)
![Conformance](https://img.shields.io/badge/OpenUI%20conformance-59%2F59%20%C2%B7%2012%2F12-brightgreen)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207.x%20(Windows)-5391fe)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](../LICENSE)

<!-- TODO: GIF of a dashboard streaming into a WPF window from Get-Process | Show-OpenUI -->
<!-- TODO: demo video link -->

```powershell
Get-Process | ConvertTo-OpenUI -Property Name, Id, CPU, WS | Show-OpenUI -Prompt 'Dashboard of the heaviest processes'
```

> Unofficial. Not affiliated with Thesys. The C# core ports the logic of the MIT-licensed [OpenUI](https://github.com/thesysdev/openui) language runtime. See [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Burn The Chat buildathon, Renderer track, entry 3 of 3. Same core design, three native hosts: [Godot](../godot/README.md), [Blender](../blender/README.md), [PowerShell / WPF](../powershell/) (this one). Overview: [root README](../README.md). User guide for all three: [docs/guide.html](../docs/guide.html).

The stack is **native Windows desktop UI (WPF)**: real `Window`, `Grid`, `ComboBox`, `Slider`, `TabControl` and friends, hosted from PowerShell, not a console renderer.

## Install

Needs Windows with Windows PowerShell 5.1 (built in) or PowerShell 7. No .NET SDK: the C# core is compiled on first import by `Add-Type` (the built-in .NET Framework compiler on 5.1, Roslyn on 7) and the result is cached under `%LOCALAPPDATA%\OpenUI\cache`.

1. Download `openui-powershell-0.1.0.zip` from the repo's Releases page (or build it: `bash tools/package_all.sh`, output in `dist/`).
2. Unblock and extract it, anywhere (the archive holds one folder, `OpenUI/`, with `OpenUI.psd1`, `OpenUI.psm1`, `Public/`, `src/`, `libraries/`, `samples/`, `LICENSE`, `LICENSE-openui` and `THIRD_PARTY_NOTICES.md`):
   ```powershell
   Unblock-File .\openui-powershell-0.1.0.zip
   Expand-Archive .\openui-powershell-0.1.0.zip -DestinationPath $HOME\openui
   ```
3. Import it:
   ```powershell
   Import-Module $HOME\openui\OpenUI\OpenUI.psd1
   ```
   To have it available in every session, extract into a folder on `$env:PSModulePath` instead (for example `$HOME\Documents\PowerShell\Modules` for PowerShell 7, `$HOME\Documents\WindowsPowerShell\Modules` for 5.1) and use `Import-Module OpenUI`.

If Windows PowerShell refuses to load the module (default policy on Windows 10/11 client is `Restricted`), allow local scripts for your user once: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. The first import takes a few seconds to compile (I measured about 3.5 s on 5.1 and 4.4 s on 7 including opening a window, on the author's machine); later imports load the cached DLL (1.9 s and 1.7 s for the whole import plus window script, which includes a 500 ms wait).

## Run the example offline, no key

```powershell
Import-Module $HOME\openui\OpenUI\OpenUI.psd1
Show-OpenUI -Sample dashboard -Offline          # replays a recorded stream into a native window
Get-OpenUISample                                 # dashboard, node_tuning, node_tuning_reset, process_dashboard, shop, showcase, tuning_panel
Register-OpenUIDemoTools
Show-OpenUI -Sample process_dashboard -Wait     # tools, a confirm dialog (a safe fake: it only reports what it would do)
Get-Service | ConvertTo-OpenUI -Property Name, Status | Show-OpenUI -Offline   # dashboard built locally from your objects
```

The window has a prompt bar, the live UI, and Source and Diagnostics tabs. With `-Offline` the prompt picks a recorded sample by keyword.

## Use it

| Command | What it does |
|---|---|
| `Show-OpenUI -Prompt '...'` | Ask the configured model for a UI; it streams into the window |
| `Show-OpenUI -Source '...'` / `-Stream file.json` / `-Sample name` | Show a program you give, a recorded stream or a bundled sample |
| `... \| ConvertTo-OpenUI \| Show-OpenUI` | Pipeline objects become a data context: sent to the model as JSON, or turned into a metrics + chart + table dashboard locally with `-Offline` |
| `Show-OpenUI -Wait` | Block until the window closes and return a result with `.State`, `.HostEvents`, `.Source`, `.Diagnostics` and `.ToolCalls`; tools run in your own runspace |
| `Show-OpenUI -Wait -Offscreen -TimeoutSeconds 5 -AutoConfirm Allow` | For scripts and tests: no visible window, auto-close, auto-answer confirmations |
| `Set-OpenUIEndpoint` / `Get-OpenUIEndpoint` | Session-scoped model endpoint |
| `Register-OpenUITool` / `Unregister-OpenUITool` / `Get-OpenUITool` | The only things a generated UI can call |
| `Get-OpenUISample`, `Register-OpenUIDemoTools`, `Get-OpenUICoreInfo` | Samples, demo tools, loaded-core info |

Without `-Wait`, `Show-OpenUI` returns immediately with a handle (`.Close()`, `.Source`, `.StateJson`, `.HostEventsJson`, `.WaitForClose(ms)`); the window lives on its own STA thread and the console stays free. Follow-up prompts typed in the window edit the existing program and keep its state.

Register a tool the UI may call (a mutation always asks first):

```powershell
Register-OpenUITool -Name get_services -Description 'Running services' -ScriptBlock {
    param($a)
    @{ rows = @(Get-Service | Where-Object Status -eq Running | Select-Object -First 10 | ForEach-Object { @{ name = $_.Name } }) }
}
Register-OpenUITool -Name restart_service -Mutation -Description 'Restart a Windows service' `
    -InputSchema @{ type = 'object'; properties = @{ name = @{ type = 'string' } }; required = @('name') } `
    -ScriptBlock { param($a) Restart-Service -Name $a.name -ErrorAction Stop; @{ message = "restarted $($a.name)" } }
```

## Connect a live model

Any OpenAI-compatible `/chat/completions` streaming endpoint.

```powershell
$env:NEBIUS_API_KEY = '...'                      # with only this set, Nebius is used without any setup
Show-OpenUI -Provider Nebius -Prompt 'A settings form with a dark mode switch and a volume slider'
Set-OpenUIEndpoint -Provider Nebius              # or NebiusPro, OpenAI; stays for the session
Set-OpenUIEndpoint -BaseUrl http://localhost:11434/v1 -Model llama3.1   # any custom server
```

| Preset | Model | Notes |
|---|---|---|
| **Nebius** (default) | `deepseek-ai/DeepSeek-V4.1-Flash-1017-fast` | reasoning off (`chat_template_kwargs.thinking = false`), `max_tokens` 12000 |
| NebiusPro | `deepseek-ai/DeepSeek-V4-Pro-0813` | same flag, better quality, slower |
| OpenAI | `gpt-4o-mini` | |
| custom | `-BaseUrl` and `-Model` | Ollama, LM Studio, OpenRouter, ... |

Key order: `-ApiKey` (a `SecureString`, held in memory only), then `OPENUI_API_KEY`, then `NEBIUS_API_KEY` / `OPENAI_API_KEY`. Nothing is written to disk. `-Record file.json` saves the stream as a replayable recording.

**Live results, Nebius Flash, 2 runs each, measured on the author's machine** (`bash tools/live_test.sh powershell 2`, opt-in, not in CI; ms from the request), scenario: process dashboard with a Stop button:

| Host | first token | first control | total | chunks | reconciles | what the run did |
|---|---|---|---|---|---|---|
| Windows PowerShell 5.1 | 1973 / 2010 | 2232 / 2272 | 2731 / 2648 | 112 / 118 | 20 / 18 | Stop called `stop_process` (dry run) |
| PowerShell 7 | 1500 / 1478 | 1752 / 2074 | 2269 / 4082 | 27 / 71 | 22 / 74 | Stop opened the model's own confirm step |

Time to first token is slightly higher on 5.1 (`HttpClient` start-up). Only error-free runs are recorded (`OpenUI/samples/live/process_dashboard.*`); models still slip now and then and the live run reports that instead of failing. When tools are registered the prompt gets a few extra rules (`PromptBuilder.ToolUseRules`).

## For judges

### Spec coverage

Official OpenUI 1.0 fixtures, pinned and unedited in `../spec-fixtures/1.0/`, run by the C# core. Observed on Windows PowerShell 5.1.26100 and PowerShell 7.7.1:

```powershell
powershell -NoProfile -File powershell\tools\test.ps1      # 5.1
pwsh -NoProfile -File powershell\tools\test.ps1            # 7
powershell -NoProfile -File powershell\tests\Run-Conformance.ps1 -Case streaming -Verbose2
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

Same language support as the other two hosts: statements, forward references and implicit closing while streaming, the JavaScript-semantics expression language, built-ins, reactive `$state` and two-way bindings, `Query` / `Mutation`, actions, edit-merge, validation, and a prompt generator byte-compared with the upstream output.

### Streaming

```
HttpClient SSE on a worker thread        src/Wpf/Net.cs, src/SseParser.cs
  -> chunks posted to the UI Dispatcher   (one dedicated STA thread owns WPF)   src/Wpf/Host.cs
  -> Runtime.PushChunk(text)              src/Runtime.cs (streaming parser, open brackets auto-closed)
  -> TreeChanged marks dirty
  -> WpfReconciler, at most once per dispatcher frame   src/Wpf/Reconciler.cs
  -> controls updated in place, new ones appended
```

- Controls are keyed by component name plus statement or component id inside their parent slot, so a growing stream appends controls and never rebuilds the ones that exist. Update only assigns what differs, so focus, the caret in a `TextBox`, the selected tab and an open dropdown survive every pass. Form fields stay disabled until the stream ends.
- Design system: `OpenUI/design/tokens.json` (colour, type, spacing, radius, elevation, motion) and `OpenUI/design/README.md` (component rules, contrast pairs checked) are the source of truth; `Theme.cs` mirrors the colours and a test fails on drift. `-Theme Light` is the default, `-Theme Dark` the dark variant, `-Theme Auto` follows Windows.
- Motion (visual only): controls created while a program streams fade and slide in once (about 180 ms), and Metric numbers count up (about 300 ms) to the exact value. Set `OPENUI_NO_ANIMATION=1` (or `[OpenUI.Wpf.Motion]::Enabled = $false`) to turn it off; the tests do.
- Tested in `Run-Wpf.ps1` (155 checks, a single STA thread, windows far off screen): `TextBox` instance, caret and text survive other updates; Tabs keep the selected tab and control; a keyed reorder moves controls instead of rebuilding them; field values survive a reconcile; chunks coalesce into few reconcile passes (at most 2 per burst in the test); the window host against a fake LLM (`tests/src/FakeLlm.cs`), including an error object inside a 200 event stream.

### Code quality

```
powershell/OpenUI/              the module = the release zip's OpenUI/ folder
  OpenUI.psd1, OpenUI.psm1      manifest; the psm1 compiles src\*.cs once with Add-Type and caches the DLL
  Public/                       Show-OpenUI, ConvertTo-OpenUI, Endpoint (presets), Tools, Samples
  src/                          the core in C# (C# 5 subset, so 5.1's CodeDom compiler also builds it):
                                Lexer, Parser, Evaluator, Runtime, Store, QueryManager, Merge, Serialize,
                                Validation, Ecma (JS semantics), PromptBuilder, SseParser, Messages, Json ...
  src/Wpf/                      the WPF renderer: Reconciler, Components.Core / Forms / Extras, Charts,
                                FlowStack, Theme, Markdown, Host (window + STA thread), Net, Tools (broker)
  libraries/                    openui-wpf.library.json (50 entries)
  samples/                      recorded streams (samples/live/ = real-model recordings)
powershell/tests/               Run-Conformance, Run-Prompt, Run-Net, Run-Wpf + C# runners and a fake LLM
powershell/tools/               test.ps1, package.ps1, sample sync, library generator
```

- **Pure platform**: PowerShell plus the .NET and WPF assemblies already on every Windows machine (`PresentationFramework`, `System.Net.Http`). No NuGet packages, no pre-built DLL, no .NET SDK.
- Source files are pure ASCII (Windows PowerShell reads BOM-less files as ANSI); `test.ps1` checks this for every `.cs`, `.ps1`, `.psm1` and `.psd1`.
- Core and renderer are separate: `src/*.cs` has no WPF reference, `src/Wpf/*.cs` is the only part that touches UI, and `Public/*.ps1` is thin glue with comment-based help (`Get-Help Show-OpenUI -Full`).

| Suite (`powershell\tools\test.ps1`) | Checks | What it covers |
|---|---:|---|
| ascii | OK | every source file is pure ASCII |
| `Run-Conformance.ps1` | 59 + 12 | Official program and interaction fixtures |
| `Run-Prompt.ps1` | 5 | System prompt byte-equal to the reference goldens |
| `Run-Net.ps1` | 37 | SSE parsing (split mid-line and mid-code-point), event parsing, stored messages |
| `Run-Wpf.ps1` | 155 | Reconciler identity and coalescing, components (forms, Tabs, Table, charts, Modal), the tool broker and its confirmation policy, the design tokens (Theme.cs equals design/tokens.json, WCAG contrast pairs, default is Light), the themed host chrome and confirm dialog, motion switches, the window host and error-in-stream handling |

All suites passed on both 5.1 and 7 (same counts). CI (`../.github/workflows/ci.yml`) runs them on `windows-latest` under both editions.

## Components

50 library entries (`libraries/openui-wpf.library.json`), the same vocabulary as the Godot host.

| OpenUI component | WPF element |
|---|---|
| `Stack` | `FlowStack` panel (row/column, gap, justify, wrap) |
| `Card`, `CardHeader`, `Callout` | `Border` + content |
| `TextContent`, `Label` | `TextBlock` (plain `Run.Text`, never XAML) |
| `Separator` | thin `Border` |
| `Tag`, `TagBlock` | pill `Border`, wrapping stack |
| `Image`, `ImageGallery` | `Image` (`BitmapImage`) |
| `Metric`, `ProgressBar` | `TextBlock`s, `ProgressBar` |
| `Table`, `Col` | `Grid` with header row, cells hold text or components |
| `BarChart`, `HorizontalBarChart`, `LineChart`, `AreaChart`, `PieChart`, `RadarChart`, `Series`, `Slice` | chart `FrameworkElement` drawn with `DrawingContext`, legend, grid, hover tooltips |
| `Form`, `FormControl` | stack panel + caption and hint |
| `Input` | `TextBox` (`PasswordBox` for password) |
| `TextArea` | multi-line `TextBox` |
| `Select`, `SelectItem` | `ComboBox` |
| `Slider` | `Slider` plus value label |
| `CheckBoxGroup`, `CheckBoxItem` | `CheckBox` |
| `SwitchGroup`, `SwitchItem` | styled `ToggleButton` |
| `RadioGroup`, `RadioItem` | `RadioButton` |
| `Button`, `Buttons`, `IconButton` | `Button`, button row |
| `Icon` | `TextBlock` with a Segoe UI Symbol glyph |
| `Tabs`, `TabItem` | `TabControl` |
| `Accordion`, `AccordionItem` | `Expander` |
| `Steps`, `StepsItem` | numbered `Grid` rows |
| `Carousel` | paged `Border` with prev / next `Button`s |
| `Modal` | a separate `Window`, `open` binding |
| `DatePicker` | `DatePicker` (single or range) |
| `CodeBlock` | read-only monospace `TextBox` |
| `MarkDownRenderer` | `TextBlock.Inlines` from a small Markdown subset (headings, lists, quotes, code, bold, italic, links) |

## Tools and safety

- **A generated UI cannot run code.** Output is parsed as OpenUI Lang and rendered with native controls. It is never parsed as XAML and never executed as PowerShell.
- It can only call tools you registered with `Register-OpenUITool`, by name, with arguments that arrive as a hashtable. An unknown tool fails closed.
- A `-Mutation` tool shows a WPF confirmation dialog that names the exact tool and its arguments on every call; nothing runs unless you press **Run it**. `-AutoConfirm Allow|Deny` exists for tests and automation only.
- Where a tool runs: without `-Wait`, in a private runspace on a worker thread from the script text (default cmdlets only; closures and `$using:` are not available); with `-Wait`, in your own runspace while the window is open (closures, modules and variables work).
- `Register-OpenUIDemoTools` registers `get_processes` (read) and `stop_process`, which is a **safe fake** by default (it reports what it would do). `-AllowMutations` makes it really call `Stop-Process`, still after confirmation, and refuses critical system processes and the PowerShell host itself.
- Piped objects are reduced to a size-capped JSON context (default 50 rows, 12000 characters) before they can be sent to a model. With `-Offline` nothing leaves the machine.
- The API key lives only as a `SecureString` in session memory; the endpoint is session-scoped and nothing is persisted.

## Extending

- A **tool**: `Register-OpenUITool` as above; the model learns its name, description and `-InputSchema` / `-OutputSchema` from the system prompt.
- A **sample**: drop `name.oui` and optionally `name.stream.json` (`[{"t": ms, "text": chunk}]`, record one with `Show-OpenUI -Record`) into `OpenUI/samples/`; `Get-OpenUISample` finds it.
- A **component**: add its signature to `libraries/openui-wpf.library.json` (see `powershell/tools/gen_wpf_library.py`) and register a `Reg(ctx, "Name", create, update)` pair in `src/Wpf/Components.*.cs`: `create` builds the element once, `update` assigns props (they may be incomplete while streaming).

## Known gaps

- **Windows only.** WPF needs Windows; the module throws a clear error elsewhere (the package script and the pure-language tests do not need Windows, the WPF suite does).
- **Level 2 is run against headless fake renderers**, as the fixture README describes, not against real WPF controls; the controls have their own tests (`Run-Wpf.ps1`).
- The first import compiles the C# core (a few seconds), and the compiled DLL is cached per user; clearing `%LOCALAPPDATA%\OpenUI\cache` triggers a recompile. If the cache directory is not writable the core compiles in memory and the WPF renderer then refuses to load; fix the cache path first.
- `Table` is a `Grid`, not a `DataGrid` (no sorting or column resizing from the UI); the window is not accessibility-audited.
- `localeCompare` (`@Sort` on strings) approximates ICU root collation.
- `@OpenUrl` and Markdown links only raise a host event; the module does not open URLs for you.
- Execution policy: on a default Windows client Windows PowerShell 5.1 needs `RemoteSigned` (or the zip unblocked, as above).
- Live-tested only against Nebius, one scenario (numbers above). No GIF or video yet (placeholders at the top).
- Not tested on PowerShell older than 5.1 or on non-Windows hosts.

## License

[MIT](../LICENSE), Copyright (c) 2026 Amit Sharma. Third-party notices: [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md). Unofficial; not affiliated with Thesys.
