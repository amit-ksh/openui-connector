# 11: Submission Checklist

Deadline: **Sun Dec 20, 2026, 11:59 PM PT**. Target submit: **Sat Dec 19**.

## Repo (public, MIT)
- [ ] README top: one-line pitch, GIF of streaming into the dock, video link, badges (CI, conformance 59/59 + 12/12, Godot version, MIT) (badges and text done in README.md; GIF and video link still TODO markers)
- [x] **Install in under 2 minutes**: download the release zip → copy `addons/openui` → enable the plugin → click "Offline sample"
- [x] "Run the example" for the demo project: open `godot/project.godot` → F5
- [x] **For judges** section mapped to the three criteria:
  - Spec coverage: conformance table per area, how to run it, a list of supported features (all of 1.0) and known gaps
  - Streaming: GIF + how chunks map to widget patches, node identity kept (text done, GIF pending)
  - Code quality: architecture diagram, pure GDScript, no binaries, folder map, tests
- [x] Component table: OpenUI component → Godot node
- [x] Safety section: what an answer can and cannot do
- [x] "Unofficial, not affiliated with Thesys" + THIRD_PARTY_NOTICES (OpenUI MIT, fixtures)
- [ ] Tagged GitHub release with zip + checksums

## Video (about 60 to 90 s, YouTube unlisted or Loom)
1. 0 to 5 s: hook, "OpenUI, rendered natively in Godot."
2. 5 to 35 s: editor demo, prompt → controls stream into the dock → drag slider → node changes → Ctrl+Z
3. 35 to 55 s: runtime demo, in-game shop streams in, themed, controller navigation, buy → gold updates
4. 55 to 70 s: follow-up edit merge keeps state · conformance run `59/59 · 12/12` · install in 3 steps
5. End card: repo URL

## Form (burnthechat.com, 6-digit email code)
- [ ] Name · one line · track **Renderer** · repo link · video link
- [ ] Public post on X and/or LinkedIn tagging @openuidev / OpenUI with repo link. **Must be live.**
- [ ] Check that it appears in /submissions/
- [ ] Claim the Nebius credits form (tally) early, it is useful for development
- [ ] Ask friends to upvote (Hottest Build). Votes close Dec 21, 11:59 PM PT.

## Do not
- Change the repo URL or video after submitting without a new post
- Claim features that the demo cannot show live
