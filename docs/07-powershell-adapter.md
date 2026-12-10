# 07: PowerShell Adapter (third host)

**Status:** post-hackathon unless reframed.

## The stack problem

The track says a second renderer for an existing stack does not count. Terminal or TUI renderers already exist in Python, Go, TypeScript and Elixir (see [00](00-track-fit-and-plan-review.md#3-competitor-scan-existing-renderer-track-work)). PowerShell is a **shell**, not a UI toolkit, as the spec itself says. A "PowerShell console renderer" would most likely be judged as "terminal, already covered".

## Options

| Option | New stack? | Effort | Notes |
|--------|------------|--------|-------|
| A. **PowerShell 7 module that renders native WPF windows** (`Show-OpenUI -Prompt "…"` opens a real Windows window with WPF controls) | **Likely yes: "Windows desktop / WPF"** has no renderer listed | 4 to 6 days | WPF works from PowerShell on Windows (`Add-Type -AssemblyName PresentationFramework`). It needs an STA thread and the Dispatcher for streaming updates. Windows-only. |
| B. PowerShell console renderer (VT sequences, Windows Terminal) | Probably no | 4 to 6 days | Crowded; low judging value |
| C. Output objects for the pipeline (`Get-Process \| ConvertTo-OpenUI \| Show-OpenUI`) | Feature on top of A/B | +1 day | Nice PowerShell-native idea: pipeline objects become a model-generated dashboard |

**Recommendation:** Option A, with C as the hook. "PowerShell admins get native Windows dashboards from one cmdlet." It also matches the spec's terminal security model (named tools, no generated script execution).

## Shape (option A)

- Module `OpenUI` (`OpenUI.psd1`, `OpenUI.psm1`), PowerShell **7.4+** first. Windows PowerShell 5.1 only if tested.
- Core: **C#** compiled with the module (a small `OpenUI.Core.dll` built with `dotnet`, targeting `net8.0`), or PowerShell classes. C# is strongly preferred for the parser (performance, typing). Check the community `DeepForgeTech/openui-dotnet` / `OpenUI.Lang.Core` (license, conformance) **before** writing our own. If MIT and conformant, use it as a dependency and put the effort into the WPF renderer.
- Renderer: WPF `StackPanel`, `Border` (Card), `TextBlock`, `TextBox`, `ComboBox`, `CheckBox`, `Slider`, `DataGrid` (Table), `TabControl`, `ProgressBar`, charts on `Canvas`.
- Streaming: an `HttpClient` stream on a background task, posted to `Dispatcher.InvokeAsync`.
- Cmdlets: `Show-OpenUI`, `ConvertTo-OpenUI`, `Set-OpenUIEndpoint`, `Register-OpenUITool` (scriptblock tools with schemas, confirmation for mutations).
- Security: never run model-generated PowerShell. Tools are registered scriptblocks with typed parameters. Mutations show a WPF confirm dialog naming the exact command and arguments.

## Local environment note

Only Windows PowerShell 5.1 is installed on the dev machine today. Install PowerShell 7 (`winget install Microsoft.PowerShell`) before starting.
