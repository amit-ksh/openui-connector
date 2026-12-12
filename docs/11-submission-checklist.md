# 11: Submission Checklist

Deadline: **Sun Dec 20, 2026, 11:59 PM PT**. Target submit: **Sat Dec 19**.

We submit **three individual Renderer-track entries from one repository** (`github.com/amit-ksh/openui-connector`, MIT). Each entry's submission links to its own subfolder README, which is that entry's landing page. A second renderer for a stack that already has one does not count, so each entry is framed as its own stack: Godot (pure GDScript), Blender (extension with an RNA slot pool and undoable tools), Windows desktop WPF driven from PowerShell.

## Shared, once for the repo
- [ ] Repo is **public** and the LICENSE (MIT) shows; tag `v0.1.0`
- [ ] GitHub release `v0.1.0` with the four zips and `SHA256SUMS.txt` (`bash tools/package_all.sh`, then upload `dist/*`; CI also uploads them as the `openui-release` artifact)
- [ ] CI is green on `main` (first run on GitHub still to be confirmed: Godot suites, Blender 4.2 LTS, PowerShell 5.1 and 7, packaging)
- [ ] Root `README.md` index, `docs/guide.html`, THIRD_PARTY_NOTICES (OpenUI MIT, fixtures), "Unofficial, not affiliated with Thesys"
- [ ] Fresh-machine install test per entry from the release zips (done locally from `dist/`; repeat from the GitHub download)
- [ ] Claim the Nebius credits form (tally) early
- [ ] Ask friends to upvote (Hottest Build). Votes close Dec 21, 11:59 PM PT.

## Entry 1: Godot
- [ ] Submission link: `https://github.com/amit-ksh/openui-connector/tree/main/godot`
- [x] README: pitch, badges (CI, conformance 59/59 + 12/12, Godot 4.4+, MIT), install from `openui-godot-<v>.zip`, offline example, use, live model, For judges (spec, streaming, code quality), component table, safety, extending, known gaps
- [ ] README GIF (editor dock streaming) and video link (two `TODO` markers in `godot/README.md`)
- [ ] Video 60 to 90 s (YouTube unlisted or Loom):
  1. 0 to 5 s: "OpenUI, rendered natively in Godot."
  2. 5 to 35 s: editor demo, prompt, controls stream into the dock, drag slider, node changes, Ctrl+Z
  3. 35 to 55 s: runtime demo, in-game shop streams in, themed, controller navigation, buy, gold updates
  4. 55 to 70 s: follow-up edit keeps state, conformance `59/59 · 12/12`, install in 3 steps
  5. End card: repo URL
- [ ] Live click-through of the dock with a model in the real editor (not yet done)
- [ ] Public post (X and/or LinkedIn) tagging OpenUI, with the Godot folder link. **Must be live.**
- [ ] Form (burnthechat.com, 6-digit email code): name, one line, track **Renderer**, repo subfolder link, video link
- [ ] Entry appears in /submissions/

## Entry 2: Blender
- [ ] Submission link: `https://github.com/amit-ksh/openui-connector/tree/main/blender`
- [x] README leads with what is different (one conformance-proven design across three hosts, live streaming into `UILayout` with an RNA slot pool, undoable whitelisted tools with confirm, packaging tested on 4.2 LTS in CI and 5.2 locally, real-model recordings); install from `openui_blender-<v>.zip`; offline example; live model; For judges; component table; safety; known gaps
- [ ] README GIF (sidebar panel streaming) and video link (two `TODO` markers in `blender/README.md`)
- [ ] Video 60 to 90 s: install from disk, N panel, stream builds the panel, drag a slider, Apply, confirm, Ctrl+Z, modifier lab, `59/59 · 12/12`
- [ ] Confirm the Blender 4.2 CI job is green (locally only 5.2.2 was run)
- [ ] Public post tagging OpenUI, with the Blender folder link. **Must be live.**
- [ ] Form: name, one line, track **Renderer**, repo subfolder link, video link
- [ ] Entry appears in /submissions/

## Entry 3: PowerShell (native Windows desktop UI, WPF)
- [ ] Submission link: `https://github.com/amit-ksh/openui-connector/tree/main/powershell`
- [x] README framed as "native Windows desktop UI (WPF) driven from PowerShell": pipeline objects to dashboard, `Register-OpenUITool` safety, 5.1 and 7, no .NET SDK; install from `openui-powershell-<v>.zip`; offline example; live model; For judges; component table; safety; known gaps
- [ ] README GIF (`Get-Process | ConvertTo-OpenUI | Show-OpenUI` streaming) and video link (two `TODO` markers in `powershell/README.md`)
- [ ] Video 60 to 90 s: `Import-Module`, pipe `Get-Process`, window streams in, press a tool button, confirm dialog, `Register-OpenUITool`, `59/59 · 12/12` on 5.1 and 7
- [ ] Confirm the PowerShell CI job (windows-latest, 5.1 and 7) is green
- [ ] Public post tagging OpenUI, with the PowerShell folder link. **Must be live.**
- [ ] Form: name, one line, track **Renderer**, repo subfolder link, video link
- [ ] Entry appears in /submissions/

## Do not
- Change a repo URL or video after submitting without a new post
- Claim features that the demo cannot show live
- Describe other people's renderers or claim to be better than them; show the tests instead
