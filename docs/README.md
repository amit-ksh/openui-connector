# OpenUI Connector: Documentation Index

Working name: **OpenUI Forge** (provisional, see [00-track-fit-and-plan-review.md](00-track-fit-and-plan-review.md#naming)).
Target: **Burn The Chat (OpenUI Buildathon), Renderer track.** Submissions close **Sun Dec 20, 2026, 11:59 PM PT**.

Read in this order:

| # | Doc | What it decides |
|---|-----|-----------------|
| 00 | [Track fit and plan review](00-track-fit-and-plan-review.md) | Is the spec a fit? Competitor scan, verdict, what to cut |
| 01 | [Scope and roadmap](01-scope-and-roadmap.md) | Day-by-day plan to Dec 20, cut lines, post-hackathon phases |
| 02 | [Architecture](02-architecture.md) | Layers, streaming pipeline, adapter contract, repo layout |
| 03 | [OpenUI Lang implementation notes](03-openui-lang-implementation-notes.md) | What the parser and runtime must do, and the traps |
| 04 | [Library and dependency management](04-library-and-dependency-management.md) | Component libraries, versioning, shared core, third-party deps, licenses, packaging |
| 05 | [Godot adapter](05-godot-adapter.md) | The submission: editor dock and runtime SDK |
| 06 | [Blender adapter](06-blender-adapter.md) | Second host, after Godot ships |
| 07 | [PowerShell adapter](07-powershell-adapter.md) | Third host, and how to make it count as a new stack |
| 08 | [LLM transport and prompting](08-llm-transport-and-prompting.md) | Endpoints, system prompt, streaming HTTP, keys |
| 09 | [Security](09-security.md) | The parts of the spec's security model we keep |
| 10 | [Testing and conformance](10-testing-and-conformance.md) | Official fixtures, harnesses, host smoke tests |
| 11 | [Submission checklist](11-submission-checklist.md) | Everything the judges and the form need |
| 12 | [Decision log](12-decisions.md) | Decisions in ADR form, with open questions |

Source spec: `../OpenUI-connector-Complete-Specification.docx` (v0.1, 10 Dec 2026). These docs supersede it where they disagree, because the spec was written as a product PRD and the hackathon judges something narrower.
