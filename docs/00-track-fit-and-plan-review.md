# 00: Track Fit and Plan Review

Researched 2026-12-10 from burnthechat.com, openui.com docs, the `thesysdev/openui` repo, and a GitHub search for competing entries.

## 1. What the Renderer track asks for

> "Make OpenUI render somewhere it doesn't run yet."

It counts if:
1. It reads OpenUI Lang and draws **real, native UI**.
2. It **renders while the answer streams in**.
3. **Someone else can install it and run your example.**
4. A second renderer for a stack that already has one does not count as a new stack.

Submit: repo with install steps and a working example, plus a demo video of about 1 minute (YouTube or Loom), plus a public X or LinkedIn post tagging OpenUI.

Judging, three criteria, 1 to 5 each, equal weight:

| Criterion | Judges' wording | What it means for us |
|-----------|-----------------|----------------------|
| Spec coverage | "How much of OpenUI Lang works." | Pass the official conformance fixtures (59 program cases, 12 interaction cases). This is a third of the score. |
| Streaming | Renders while streaming | Progressive native render from a real model stream, with no flicker or lost state |
| Code quality | "Native to the platform and easy to pick up." | Idiomatic host code, normal install path, clean README |

Prize: Mac Studio M5 Max. There is also "Hottest Build", the most upvoted entry in any track. The first 150 accepted makers get $100 in OpenUI Cloud credits. Multiple entries are allowed, each with its own post.

## 2. Is the spec a good fit?

**The idea fits. The scope does not.**

The renderer core (parse OpenUI Lang, stream, render native widgets per host) is what the track asks for. Godot, Blender and Unity are all on the track's suggested stack list.

The spec is a full product PRD, though. Most of its weight goes to permissions, undo, context snapshots, audit trails, a capability negotiation layer, runtime SDKs for four hosts, and a production hardening phase. None of that is judged. Its own roadmap adds up to roughly 22 to 40 developer-days before hardening. We have **10 days**.

| Spec area | Judged? | Keep for hackathon? |
|-----------|---------|---------------------|
| Versioned OpenUI Lang parser and runtime | Yes, spec coverage | **Yes. Full 1.0, conformance-driven.** |
| Streaming and progressive patching | Yes, streaming | **Yes** |
| Native component mapping | Yes, code quality | **Yes** |
| Install via the host's normal workflow, offline sample | Yes, "others can install it" | **Yes** |
| Typed action registry (Query/Mutation tools, custom actions) | Partly, it is part of the spec | **Yes, small:** 3 to 5 host tools |
| Permission tiers, confirm dialogs, undo | No | **Minimal:** one confirm dialog plus Godot UndoRedo for the one mutating tool |
| Context snapshot UI, sharing levels | No | Cut. Send selected-node summary only, shown in a collapsible strip. |
| Capability profile negotiation | No | Simplify: the library spec itself is the capability profile (see [04](04-library-and-dependency-management.md)) |
| Audit log, diagnostics export, telemetry | No | Cut. Keep a diagnostics panel listing parser errors. |
| Rust shared core with FFI | No | **Cut.** See [ADR-002](12-decisions.md). |
| Four adapters | No; one excellent one wins | **One adapter at submission quality.** |

The spec's own hackathon note is correct: *"One complete Godot workflow beats three superficial adapters."* These docs follow it.

## 3. Competitor scan (existing Renderer-track work)

The site leaderboard is not open yet ("The leaderboard opens soon"), so this comes from GitHub, searched 2026-12-10.

| Stack | Entries found | Their level | Implication |
|-------|---------------|-------------|-------------|
| **Godot** | **None found** (repo and code search) | n/a | **Open field. Godot is on the official stack list. Best fit.** |
| **Blender** | `himanshu748/openui-blender` (claims 59/59 + 12/12 conformance, 72 s demo); `Marc-Dvci/blender-lang` (59/59 + 12/12, CI, YouTube film, Blender 4.2 to 5.2) | Both strong and already submitted-quality | Crowded. A third Blender entry would need to beat two polished ones. |
| **Terminal / TUI** | `NgDG24/openui-tui` (Python, claims 71/71), `Nirikshak01/openui-go` (Go, Bubble Tea), `Nirikshak01/openui-vi` (Python, 59/59), `phileas98/openui-terminal` (TS/Bun), `newtonapple/pi-openui` (TS, 24 stars), `boxxxie/openui_tui` (Elixir), `arjuns-sics/opencode-openui-tui` | Many, several conformant | Very crowded. A PowerShell TUI would likely be judged "terminal, already covered". |
| Unity | None found | n/a | Open, but no time before Dec 20. Good post-hackathon target. |
| Others | GPUI (2 entries), Flutter (2), .NET, Rust cores (`wenod/openui-lang`, `FireBird1998/openui-rs`, `voxell-tech/openui-rs`), Telegram, Open WebUI | Various | Rust cores are reusable references (MIT). |

Already official renderers: React, React Native, Vue, Svelte, Angular, Lynx, SwiftUI, Jetpack Compose, and channels (Slack, Teams, Discord, Telegram, WhatsApp). The FAQ also counts Flutter, Rails, Laravel, Phoenix, .NET, Rust and HarmonyOS as having renderers.

**Takeaway:** the bar is set by the Blender entries: full 59/59 + 12/12 conformance, a polished film, CI badges and a "For judges" section. A Godot entry must match that bar. Godot is open, so matching the bar there is enough to stand out.

## 4. Verdict and recommended order

The requested order is Godot, then Blender, then PowerShell. Recommendation:

1. **Godot: the submission.** Pure GDScript addon with both an editor dock and a runtime `Control` SDK. Runtime UI inside a shipped game is something no other renderer offers, and it is the strongest demo story.
2. **Blender: second, only if Godot is finished by about Dec 17.** Two conformant Blender renderers already exist. If we do it, it is a separate entry, and it must differ clearly, e.g. by sharing a conformance-proven core design with Godot and demonstrating "one protocol, two native hosts". Otherwise it moves to post-hackathon.
3. **PowerShell: post-hackathon, or reframed.** A terminal renderer is not a new stack. The one framing that could count is **PowerShell driving native Windows UI (WPF)**, i.e. a "Windows desktop / WPF" stack. See [07](07-powershell-adapter.md).
4. **Unity: post-hackathon**, as already planned.

## 5. Gaps in the spec to fix

1. **No conformance target named.** The official fixtures at `spec/fixtures/1.0/` define "spec coverage". The plan must name 59/59 program and 12/12 interaction as the release gate.
2. **The library question is unanswered.** The spec talks about a "component library" without saying where it comes from. OpenUI defines libraries as a `LibrarySpec` JSON with positional prop order. We author our own Godot library in that format and generate the system prompt from it. See [04](04-library-and-dependency-management.md).
3. **System prompt generation is missing.** The model only produces valid OpenUI Lang for our components if the prompt lists them. See [08](08-llm-transport-and-prompting.md).
4. **Transport is vague.** "OpenUI-compatible Gateway" has no documented public protocol that we found. Use an OpenAI-compatible streaming Chat Completions endpoint (OpenUI Cloud, Nebius Token Factory, OpenAI, Ollama, etc.).
5. **ECMAScript semantics.** The spec requires JS-exact number-to-string, loose equality and regex behaviour. GDScript has none of these built in. This is the biggest correctness risk. See [03](03-openui-lang-implementation-notes.md).
6. **Unrealistic estimates.** Phases 1 to 5 alone exceed the time we have.
7. **The internal `UISnapshot` model is fine but must not become a second language.** The official evaluated tree (`{type, props}`) is what the fixtures check. Use it directly.
8. **"Do not use ad-hoc regex/string splitting"** is right. Write a real lexer and recursive-descent parser.

## Naming

"OpenUI Forge" uses the OpenUI name. Community projects commonly do this (`openui-go`, `openui-blender`), so it is low risk, but say "unofficial, not affiliated with Thesys" in the README, as `wenod/openui-lang` does. Suggested repo and addon names: `openui-godot` and `addons/openui/`. These are short, searchable, and match the ecosystem pattern.
