"""Builds dist/video/openui-powershell-demo.mp4 (about 60 s, 1x everywhere, ElevenLabs voice-over) from real footage.

    python -I tools/video/make_powershell_demo.py --record   # first run tools/video/record_powershell.ps1 (pwsh 7, needs .env.local)
    python -I tools/video/make_powershell_demo.py --take 2   # choose the live take (default: first ok take with 0 errors)
    python -I tools/video/make_powershell_demo.py --reuse-cards

Footage: (1) terminal cards rendered ONLY from the real console output captured while the release zip was installed
(raw/transcript.json), (2) WPF window frames captured by the app's own dispatcher with RenderTargetBitmap
(raw/liveN/frames, wall-clock timestamps in frames.csv; played back in real time via the ffmpeg concat demuxer; a shot
that has to wait for its narration line holds its last frame, never slows down), (3) cards from video_kit.
Voice-over lines are generated one by one with video_kit.py tts (ElevenLabs, cached by text) and laid over the shots.
No desktop recording, no music.
"""
from __future__ import annotations

import argparse
import html
import json
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import video_kit as vk  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
DIST = REPO / "dist" / "video"
OUT_DIR = DIST / "powershell"
RAW = OUT_DIR / "raw"
WORK = OUT_DIR / "work"
FINAL = DIST / "openui-powershell-demo.mp4"
REUSE = False


def ff(*a: str) -> None:
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *a], check=True)


# ---------------------------------------------------------------- terminal cards
TERM_CSS = """
<style>
.t{position:absolute;left:150px;top:170px;width:1620px;height:760px;border-radius:18px;background:#0b0f0e;
 border:2px solid #22302b;box-shadow:0 30px 80px rgba(0,0,0,.6);overflow:hidden}
.bar{height:56px;background:#141b19;border-bottom:2px solid #22302b;display:flex;align-items:center;gap:12px;padding:0 22px;
 font:500 24px 'JetBrains Mono',Consolas,monospace;color:#8fa19a}
.bar i{width:16px;height:16px;border-radius:50%;background:#2c3a35;display:inline-block}
.body{position:absolute;left:0;right:0;top:56px;bottom:0;padding:26px 34px;overflow:hidden;display:flex;flex-direction:column;justify-content:flex-end;
 font:500 27px/1.42 'JetBrains Mono',Consolas,monospace;white-space:pre-wrap;word-break:break-all;color:#cfdad5}
.p{color:#2fd29b}.c{color:#ffffff}.o{color:#9fb0a9}.cur{background:#2fd29b;color:#2fd29b}
</style>
"""


def term_html(lines: list[tuple[str, str]], title: str) -> str:
    rows = []
    for kind, text in lines:
        if kind == "cmd":
            cwd, cmd, cursor = text.split("\u0001", 2)
            rows.append(f"<div><span class='p'>PS {html.escape(cwd)}&gt;</span> <span class='c'>{html.escape(cmd)}</span>"
                        + ("<span class='cur'>_</span>" if cursor == "1" else "") + "</div>")
        else:
            rows.append(f"<div class='o'>{html.escape(text)}</div>")
    return (TERM_CSS + "<div class='logo'><b>M</b>OpenUI connector</div>"
            f"<div class='t'><div class='bar'><i></i><i></i><i></i>&nbsp;{html.escape(title)}</div>"
            f"<div class='body'>{''.join(rows)}</div></div>")


def terminal_states(entries: list[dict], title: str, out_dir: Path) -> list[tuple[Path, float]]:
    """Typing-in states for each real command, then its real output. Returns [(png, seconds)]."""
    out_dir.mkdir(parents=True, exist_ok=True)
    states: list[tuple[Path, float]] = []
    hist: list[tuple[str, str]] = []
    n = 0

    def emit(lines: list[tuple[str, str]], secs: float) -> None:
        nonlocal n
        n += 1
        png = out_dir / f"{n:03d}.png"
        if not (REUSE and png.exists()):
            vk.render_html(term_html(lines[-19:], title), str(png))
        states.append((png, secs))

    for e in entries:
        cmd = e["cmd"].replace("\r", "")
        cwd = e["cwd"]
        steps = 4 if len(cmd) > 120 else 3
        for k in range(1, steps):
            part = cmd[: int(len(cmd) * k / steps)]
            emit(hist + [("cmd", f"{cwd}\u0001{part}\u00011")], 0.3)
        out_lines = e["output"].replace("\r", "").split("\n") if e["output"].strip() else []
        hist.append(("cmd", f"{cwd}\u0001{cmd}\u00010"))
        for ln in out_lines:
            hist.append(("out", ln))
        hold = 0.9 + 0.06 * len(out_lines) if out_lines else 0.7
        if len(cmd) > 120:
            hold = 3.2   # long prompt: leave time to read it
        emit(hist + ([("cmd", f"{cwd}\u0001\u00011")] if e is entries[-1] else []), min(hold, 3.4))
    return states


def stills_to_clip(states: list[tuple[Path, float]], out: Path) -> None:
    lst = out.with_suffix(".txt")
    lines = []
    for png, secs in states:
        lines.append(f"file '{png.resolve().as_posix()}'\nduration {secs:.3f}\n")
    lines.append(f"file '{states[-1][0].resolve().as_posix()}'\nduration 0.04\n")
    lst.write_text("".join(lines), encoding="utf-8")
    ff("-f", "concat", "-safe", "0", "-i", str(lst), "-vf", f"fps=30,{vk.FIT}", "-t", f"{sum(s for _, s in states):.3f}", *vk.ENC, "-an", str(out))


# ---------------------------------------------------------------- captured window frames
def frames_to_clip(frames_dir: Path, out: Path, tail_ms: int = 0) -> tuple[float, int]:
    """Real-time clip from frames.csv (wall-clock ms per saved frame). Returns (seconds, first_frame_ms)."""
    rows = []
    end = None
    for ln in (frames_dir / "frames.csv").read_text().splitlines():
        a, b = ln.split(",", 1)
        if a == "end":
            end = int(b)
        elif not a.startswith("#"):
            rows.append((int(a), b))
    t0 = rows[0][0]
    end = (end or rows[-1][0] + 500) + tail_ms
    lines = []
    for i, (ms, name) in enumerate(rows):
        nxt = rows[i + 1][0] if i + 1 < len(rows) else end
        lines.append(f"file '{(frames_dir / name).resolve().as_posix()}'\nduration {max(nxt - ms, 1) / 1000:.3f}\n")
    lines.append(f"file '{(frames_dir / rows[-1][1]).resolve().as_posix()}'\nduration 0.04\n")
    lst = out.with_suffix(".txt")
    lst.write_text("".join(lines), encoding="utf-8")
    ff("-f", "concat", "-safe", "0", "-i", str(lst), "-vf", f"fps=30,{vk.FIT}", "-t", f"{(end - t0) / 1000:.3f}", *vk.ENC, "-an", str(out))
    return (end - t0) / 1000, t0


def write_srt(path: Path, cues: list[tuple[float, float, str]]) -> None:
    def ts(s: float) -> str:
        ms = int(round(s * 1000))
        return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"
    path.write_text("".join(f"{i}\n{ts(a)} --> {ts(b)}\n{t}\n\n" for i, (a, b, t) in enumerate(cues, 1)), encoding="utf-8")


def pick_take(want: int | None) -> int:
    if want:
        return want
    for d in sorted(RAW.glob("live*")):
        t = json.loads((d / "take.json").read_text(encoding="utf-8"))
        if t.get("ok") and t.get("errors", 1) == 0:
            return int(d.name[4:])
    sys.exit("no ok live take in " + str(RAW))


def frames_range(frames_dir: Path, out: Path, a_ms: int, b_ms: int, hold_s: float) -> float:
    """Real-time clip of the captured frames between a_ms and b_ms (wall clock), then the last frame held for hold_s."""
    rows = []
    for ln in (frames_dir / "frames.csv").read_text().splitlines():
        a, b = ln.split(",", 1)
        if a != "end" and not a.startswith("#"):
            rows.append((int(a), b))
    cur = [r for r in rows if r[0] <= a_ms]
    seq = [(a_ms, cur[-1][1] if cur else rows[0][1])] + [r for r in rows if a_ms < r[0] < b_ms]
    lines = []
    for i, (ms, name) in enumerate(seq):
        nxt = seq[i + 1][0] if i + 1 < len(seq) else b_ms
        dur = max(nxt - ms, 1) / 1000 + (hold_s if i + 1 == len(seq) else 0)
        lines.append(f"file '{(frames_dir / name).resolve().as_posix()}'\nduration {dur:.3f}\n")
    lines.append(f"file '{(frames_dir / seq[-1][1]).resolve().as_posix()}'\nduration 0.04\n")
    lst = out.with_suffix(".txt")
    lst.write_text("".join(lines), encoding="utf-8")
    total = (b_ms - a_ms) / 1000 + hold_s
    ff("-f", "concat", "-safe", "0", "-i", str(lst), "-vf", f"fps=30,{vk.FIT}", "-t", f"{total:.3f}", *vk.ENC, "-an", str(out))
    return total


def probe(p: Path) -> float:
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)], capture_output=True, text=True, check=True)
    return float(r.stdout.strip())


# The narration. One line per shot; text is what ElevenLabs speaks (so "I D" spells the letters).
VO = [
    "OpenUI for PowerShell turns a plain sentence into a real Windows app window.",
    "Installing takes three commands. Unblock the zip, expand it, and import the module. No SDK needed.",
    "Next, I pipe a few common Windows processes into Show-OpenUI, and ask a live model for a dashboard.",
    "It streams in piece by piece, live from the model. Cards slide into place, and the numbers count up.",
    "Here is a memory chart, and a table filled with real values from a tool I registered.",
    "To stop a process, I type its I D, and press Stop.",
    "Because this tool changes things, the window asks first. It is a dry run, so nothing is really closed.",
    "The new light look is now the default, and dark is one switch away. Download it from GitHub, free and open source.",
]
GAP = 0.9      # silence after a line before the next shot may end
LEAD = 0.35    # a line starts this long after its shot begins


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--record", action="store_true")
    ap.add_argument("--take", type=int, default=0)
    ap.add_argument("--reuse-cards", action="store_true")
    ap.add_argument("--dialog-end-ms", type=int, default=0, help="capture ms of the first frame after the confirm dialog closed (the run_cap event can lag the frames)")
    a = ap.parse_args()
    global REUSE
    REUSE = a.reuse_cards
    if a.record:
        subprocess.run(["pwsh", "-NoProfile", "-File", str(REPO / "tools" / "video" / "record_powershell.ps1"), "-Out", str(RAW)], check=True)
    take = pick_take(a.take or None)
    tj = json.loads((RAW / f"live{take}" / "take.json").read_text(encoding="utf-8"))
    ev = tj["events"]
    tr = json.loads((RAW / "transcript.json").read_text(encoding="utf-8"))
    WORK.mkdir(parents=True, exist_ok=True)
    VOD = OUT_DIR / "vo"
    VOD.mkdir(parents=True, exist_ok=True)
    vo_len = []
    for i, text in enumerate(VO, 1):
        vo_len.append(vk.tts(str(VOD / f"l{i}.mp3"), text))
    print("VO seconds:", [round(x, 2) for x in vo_len], "chars:", sum(len(t) for t in VO), "words:", sum(len(t.split()) for t in VO))

    clips: list[Path] = []
    shots: list[dict] = []   # name, secs, start

    def need(i: int) -> float:
        return LEAD + vo_len[i] + GAP

    def add(name: str, clip: Path, line: int | None) -> None:
        start = sum(s["secs"] for s in shots)
        clips.append(clip)
        shots.append({"name": name, "secs": probe(clip), "start": start, "line": line})

    # 1. title
    c = WORK / "01_title.png"
    vk.card(str(c), "[ PowerShell / WPF ]", "OpenUI for PowerShell", "Native WPF windows from a model or your pipeline, streamed live.", "Burn The Chat | Renderer track | entry 3 of 3")
    vk.still(str(c), str(WORK / "01_title.mp4"), need(0)); add("Title card", WORK / "01_title.mp4", 0)

    # 2. real install transcript (three commands), held to its line
    title = f"PowerShell {tr['ps']}"
    inst = [e for e in tr["install"] if e["mark"] != "window"]
    inst = [e for e in inst if e["cmd"].split()[0] in ("Unblock-File", "Expand-Archive", "Import-Module")]
    st = terminal_states(inst, title, WORK / "term_install")
    extra = need(1) - sum(x for _, x in st)
    if extra > 0:
        st[-1] = (st[-1][0], st[-1][1] + extra)
    stills_to_clip(st, WORK / "02_term_install.mp4")
    write_srt(WORK / "02.srt", [(0.3, 3.5, "Real console output from the release zip")])
    vk.caption(str(WORK / "02_term_install.mp4"), str(WORK / "02c.mp4"), str(WORK / "02.srt")); add("Install: real console transcript", WORK / "02c.mp4", 1)

    # 3. the real pipeline command
    live_entries = []
    for e in tr["live"]:
        e = dict(e)
        e["cmd"] = e["cmd"].replace(" -Offscreen", "")
        live_entries.append(e)
    live_entries = [live_entries[0], live_entries[-1]]
    st = terminal_states(live_entries, title, WORK / "term_live")
    extra = need(2) - sum(x for _, x in st)
    if extra > 0:
        st[-1] = (st[-1][0], st[-1][1] + extra)
    stills_to_clip(st, WORK / "03_term_live.mp4")
    write_srt(WORK / "03.srt", [(0.3, 2.2, "stop_process is a dry run"), (need(2) - 3.2, need(2) - 0.3, "Pipeline objects plus a real prompt")])
    vk.caption(str(WORK / "03_term_live.mp4"), str(WORK / "03c.mp4"), str(WORK / "03.srt")); add("Build: tools registered, pipeline command", WORK / "03c.mp4", 2)

    # 4-7. live window, four real-time segments cut from one capture; a segment waits (frozen last frame) for its line
    fdir = RAW / f"live{take}" / "frames"
    rows = [ln.split(",", 1) for ln in (fdir / "frames.csv").read_text().splitlines()]
    t0 = int(rows[0][0])
    end_ms = int([r for r in rows if r[0] == "end"][0][1])
    bounds = [t0, ev["scroll_start_cap_ms"], ev["type_start_cap_ms"], ev["dialog_cap_ms"], end_ms]
    names = ["Live: streaming into the light-theme window", "Live: KPIs, chart, table", "Live: type a process id, click Stop", "Live: confirm dialog, dry-run result"]
    seg_start = []
    for k in range(4):
        natural = (bounds[k + 1] - bounds[k]) / 1000
        hold = max(0.0, need(3 + k) - natural)
        out = WORK / f"0{4 + k}_live.mp4"
        frames_range(fdir, out, bounds[k], bounds[k + 1], hold)
        seg_start.append(sum(s["secs"] for s in shots))
        add(names[k], out, 3 + k)

    def at(k: int, abs_ms: int) -> float:   # shot-local seconds of a capture event inside segment k
        return seg_start[k] + (abs_ms - bounds[k]) / 1000

    # captions over the live part (global timeline)
    run_ms = a.dialog_end_ms or ev["run_cap_ms"]
    ttft = tj["ttft_ms"] / 1000
    total = tj["total_ms"] / 1000
    cues = [
        (at(0, ev["first_control_cap_ms"]) - 1.2, at(0, ev["first_control_cap_ms"]) - 0.05, "Live: Nebius DeepSeek V4.1 Flash"),
        (at(0, ev["stream_done_cap_ms"]) + 0.1, at(0, ev["stream_done_cap_ms"]) + 3.3, f"Real time: first token {ttft:.1f} s, done {total:.1f} s"),
        (seg_start[1] + 0.3, seg_start[1] + 3.6, "Chart and table filled by a registered tool"),
        (at(2, ev["type_start_cap_ms"]), at(2, ev["click_cap_ms"]) - 0.2, "User types a process id"),
        (at(2, ev["click_cap_ms"]), seg_start[3] - 0.05, "Click Stop (green ring marks the click)"),
        (seg_start[3] + 0.3, at(3, run_ms) - 0.3, "Mutation tools ask before running"),
        (at(3, run_ms) + 0.1, seg_start[3] + shots[-1]["secs"] - 0.1, "Dry run: nothing was stopped"),
    ]
    write_srt(WORK / "live_caps.srt", [c_ for c_ in cues if c_[1] > c_[0]])

    # 8. end
    c = WORK / "08_end.png"
    vk.card(str(c), "[ Light by default ]", "59/59 + 12/12", "Dark is one switch: -Theme Dark. Official OpenUI fixtures pass on PowerShell 5.1 and 7.", "Voice: ElevenLabs | github.com/amit-ksh/openui-connector/releases")
    vk.still(str(c), str(WORK / "08_end.mp4"), need(7)); add("End card", WORK / "08_end.mp4", 7)

    # silent master with the live captions burned in (terminal clips already carry their own), then the voice
    DIST.mkdir(parents=True, exist_ok=True)
    silent = WORK / "silent.mp4"
    vk.concat(str(WORK / "plain.mp4"), [str(x) for x in clips])
    vk.caption(str(WORK / "plain.mp4"), str(silent), str(WORK / "live_caps.srt"))
    specs = []
    for sh in shots:
        if sh["line"] is not None:
            specs.append(f"{(VOD / ('l' + str(sh['line'] + 1) + '.mp3'))}@{sh['start'] + LEAD:.2f}")
    vk.mux(str(silent), str(FINAL), specs)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for n_, nm in (("02", "install"), ("03", "commands")):
        shutil.copy(WORK / f"{n_}.srt", OUT_DIR / f"{nm}.srt")
    shutil.copy(WORK / "live_caps.srt", OUT_DIR / "live.srt")
    src = RAW / f"live{take}"
    shutil.copy(src / "program.oui", OUT_DIR / "chosen_program.oui")
    shutil.copy(src / "take.json", OUT_DIR / "chosen_take.json")
    chunks = json.loads((src / "stream.json").read_text(encoding="utf-8"))
    (OUT_DIR / "chosen_stream.txt").write_text("".join(c_["text"] for c_ in chunks), encoding="utf-8")
    shutil.copy(src / "stream.json", OUT_DIR / "chosen_stream.json")
    shutil.copy(RAW / "transcript.json", OUT_DIR / "transcript.json")
    (OUT_DIR / "script.md").write_text("# Voice-over script (ElevenLabs, voice Matilda)\n\n" + "".join(
        f"{i}. [{shots[[s['line'] for s in shots].index(i - 1)]['start'] + LEAD:05.1f} s, {vo_len[i - 1]:.1f} s] {t}\n" for i, t in enumerate(VO, 1)), encoding="utf-8")
    total_s = probe(FINAL)
    lines = ["# Shot list (final video)\n"]
    for s in shots:
        lines.append(f"- {int(s['start'] // 60):02d}:{s['start'] % 60:04.1f}  {s['name']}  ({s['secs']:.1f} s)" + (f"  VO line {s['line'] + 1}" if s["line"] is not None else "") + "\n")
    lines.append(f"\nTotal: {total_s:.1f} s. Speed: 1x everywhere (waiting shots hold their last frame).\n")
    lines.append(f"\nLive take {take}: TTFT {tj['ttft_ms']} ms, first control {tj['first_control_ms']} ms, total {tj['total_ms']} ms, chunks {tj['chunks']}, reconciles {tj['reconciles']}, diagnostics {tj['errors']}.\n")
    lines.append("Window frames: RenderTargetBitmap on the window's dispatcher, written only when the picture changed, real wall-clock timestamps (frames.csv), played back in real time.\n")
    lines.append("Overlays added to captured frames: the green ring marking the click, and a dim layer behind the confirm dialog (it is its own window, composited centered).\n")
    lines.append(f"Voice-over: ElevenLabs premade voice Matilda, {len(VO)} lines, {sum(len(t) for t in VO)} characters.\n")
    (OUT_DIR / "shotlist.md").write_text("".join(lines), encoding="utf-8")
    print(f"wrote {FINAL} ({total_s:.1f} s)")
    print("".join(lines))


if __name__ == "__main__":
    main()
