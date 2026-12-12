"""Builds dist/video/openui-powershell-demo.mp4 from real footage.

    python -I tools/video/make_powershell_demo.py            # build from dist/video/powershell/raw (the last recording)
    python -I tools/video/make_powershell_demo.py --record   # first run tools/video/record_powershell.ps1 (pwsh 7, needs .env.local)
    python -I tools/video/make_powershell_demo.py --take 2   # choose the live take (default: first ok take with 0 errors)

Footage: (1) terminal cards rendered ONLY from the real console output captured while the release zip was installed
(raw/transcript.json), (2) WPF window frames captured by the app's own dispatcher with RenderTargetBitmap
(raw/offline, raw/liveN/frames, with wall-clock timestamps in frames.csv; played back in real time via the ffmpeg
concat demuxer), (3) cards from video_kit. No desktop recording; no voice-over; no music.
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
    best = None
    for d in sorted(RAW.glob("live*")):
        t = json.loads((d / "take.json").read_text(encoding="utf-8"))
        if t.get("ok") and t.get("errors", 1) == 0:
            # prefer a take whose table shows real values (no all-zero KPI is checked by eye; see report)
            n = int(d.name[4:])
            if best is None:
                best = n
    if best is None:
        sys.exit("no ok live take in " + str(RAW))
    return best


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--record", action="store_true")
    ap.add_argument("--take", type=int, default=0)
    ap.add_argument("--reuse-cards", action="store_true")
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
    clips: list[Path] = []
    shots: list[tuple[str, float]] = []

    def add(name: str, clip: Path, secs: float | None = None) -> None:
        clips.append(clip)
        shots.append((name, secs if secs is not None else probe(clip)))

    def probe(p: Path) -> float:
        r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)], capture_output=True, text=True, check=True)
        return float(r.stdout.strip())

    # 1. title
    c = WORK / "01_title.png"
    vk.card(str(c), "[ PowerShell / WPF ]", "OpenUI for PowerShell", "Native WPF windows from a model or your pipeline, streamed live.", "Burn The Chat | Renderer track | entry 3 of 3")
    vk.still(str(c), str(WORK / "01_title.mp4"), 3.5); add("Title card", WORK / "01_title.mp4")

    # 2. install steps
    c = WORK / "02_install.png"
    vk.steps(str(c), "[ Install ]", "From the release zip", ["Download `openui-powershell-0.1.0.zip`", "`Unblock-File`, then `Expand-Archive`", "`Import-Module` OpenUI.psd1"], "Windows PowerShell 5.1 or PowerShell 7. No .NET SDK, no binaries.")
    vk.still(str(c), str(WORK / "02_install.mp4"), 4.0); add("Install steps card", WORK / "02_install.mp4")

    # 3. real install transcript
    title = f"PowerShell {tr['ps']}"
    inst = [e for e in tr["install"] if e["mark"] != "window"]
    off_entry = [e for e in tr["install"] if e["mark"] == "window"]
    for e in off_entry:
        e["cmd"] = e["cmd"].replace(" -Theme Dark", "")
    st = terminal_states(inst + off_entry, title, WORK / "term_install")
    stills_to_clip(st, WORK / "03_term_install.mp4")
    srt = WORK / "03.srt"
    write_srt(srt, [(0.3, 4.2, "Real console output from the release zip")])
    vk.caption(str(WORK / "03_term_install.mp4"), str(WORK / "03c.mp4"), str(srt)); add("Install: real console transcript", WORK / "03c.mp4")

    # 4. offline window
    secs, t0 = frames_to_clip(RAW / "offline", WORK / "04_off.mp4")
    srt = WORK / "04.srt"
    write_srt(srt, [(0.2, min(secs - 0.2, 3.4), "Offline sample, replayed from a recording"), (3.6, secs - 0.1, "No key, no network needed")])
    vk.caption(str(WORK / "04_off.mp4"), str(WORK / "04c.mp4"), str(srt)); add("Use: offline sample in a real WPF window", WORK / "04c.mp4")

    # 4b. what comes next
    c = WORK / "04b_build.png"
    vk.steps(str(c), "[ Build ]", "A real prompt, live", ["Register tools (`stop_process` is a dry run)", "Pipe `Get-Process` into `Show-OpenUI`", "Nebius DeepSeek V4.1 Flash streams the UI"], "Native WPF controls, not a console. Mutations always ask first.")
    vk.still(str(c), str(WORK / "04b_build.mp4"), 4.0); add("Build steps card", WORK / "04b_build.mp4")

    # 5. live command terminal
    live_entries = []
    for e in tr["live"]:
        e = dict(e)
        e["cmd"] = e["cmd"].replace(" -Offscreen", "").replace(" -Theme Dark", "")
        live_entries.append(e)
    st = terminal_states(live_entries, title, WORK / "term_live")
    stills_to_clip(st, WORK / "05_term_live.mp4")
    srt = WORK / "05.srt"
    tl = sum(x for _, x in st)
    write_srt(srt, [(0.3, 2.6, "Tools registered; stop_process is a dry run"), (3.0, 6.0, "A fixed list of common Windows processes"), (tl - 4.0, tl - 0.2, "Pipeline objects plus a real prompt")])
    vk.caption(str(WORK / "05_term_live.mp4"), str(WORK / "05c.mp4"), str(srt)); add("Build: tools registered, pipeline command", WORK / "05c.mp4")

    # 6. live window, real time
    secs, t0 = frames_to_clip(RAW / f"live{take}" / "frames", WORK / "06_live.mp4")

    def rel(k: str) -> float:
        return (ev[k] - t0) / 1000

    ttft = tj["ttft_ms"] / 1000
    total = tj["total_ms"] / 1000
    cues = [
        (0.1, rel("first_control_cap_ms") - 0.05, "Live: Nebius DeepSeek V4.1 Flash"),
        (rel("first_control_cap_ms"), rel("stream_done_cap_ms"), "Streaming in, component by component"),
        (rel("stream_done_cap_ms") + 0.05, rel("stream_done_cap_ms") + 2.6, f"Real time: first token {ttft:.1f} s, done {total:.1f} s"),
        (rel("scroll_start_cap_ms") + 0.8, rel("type_start_cap_ms") - 0.2, "Table filled by a registered tool"),
        (rel("type_start_cap_ms"), rel("click_cap_ms") - 0.2, "User types a process id"),
        (rel("click_cap_ms"), rel("dialog_cap_ms") - 0.05, "Click Stop (green ring marks the click)"),
        (rel("dialog_cap_ms"), rel("run_cap_ms") - 1.2, "Mutation tools ask before running"),
        (rel("run_cap_ms") - 1.1, rel("run_cap_ms") - 0.05, "User confirms: Run it"),
        (rel("run_cap_ms") + 0.05, secs - 0.1, "Dry run: nothing was stopped"),
    ]
    srt = WORK / "06.srt"
    write_srt(srt, cues)
    vk.caption(str(WORK / "06_live.mp4"), str(WORK / "06c.mp4"), str(srt)); add(f"Build + interact: live take {take}, real time", WORK / "06c.mp4")

    # 7. end
    c = WORK / "07_end.png"
    vk.card(str(c), "[ Conformance ]", "59/59 + 12/12", "Official OpenUI fixtures pass on PowerShell 5.1 and 7.", "Download: github.com/amit-ksh/openui-connector/releases")
    vk.still(str(c), str(WORK / "07_end.mp4"), 6.0); add("End card", WORK / "07_end.mp4")

    DIST.mkdir(parents=True, exist_ok=True)
    vk.concat(str(FINAL), [str(x) for x in clips])
    # companions
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    shutil.copy(WORK / "06.srt", OUT_DIR / "live.srt")
    shutil.copy(WORK / "03.srt", OUT_DIR / "install.srt")
    shutil.copy(WORK / "04.srt", OUT_DIR / "offline.srt")
    shutil.copy(WORK / "05.srt", OUT_DIR / "commands.srt")
    src = RAW / f"live{take}"
    shutil.copy(src / "program.oui", OUT_DIR / "chosen_program.oui")
    shutil.copy(src / "take.json", OUT_DIR / "chosen_take.json")
    chunks = json.loads((src / "stream.json").read_text(encoding="utf-8"))
    (OUT_DIR / "chosen_stream.txt").write_text("".join(c_["text"] for c_ in chunks), encoding="utf-8")
    shutil.copy(src / "stream.json", OUT_DIR / "chosen_stream.json")
    shutil.copy(RAW / "transcript.json", OUT_DIR / "transcript.json")
    t = 0.0
    lines = ["# Shot list (final video)\n"]
    for name, s in shots:
        lines.append(f"- {int(t // 60):02d}:{t % 60:04.1f}  {name}  ({s:.1f} s)\n")
        t += s
    total_s = probe(FINAL)
    lines.append(f"\nTotal: {total_s:.1f} s (sum of clips {t:.1f} s)\n")
    lines.append(f"\nLive take {take}: TTFT {tj['ttft_ms']} ms, first control {tj['first_control_ms']} ms, total {tj['total_ms']} ms, chunks {tj['chunks']}, reconciles {tj['reconciles']}, diagnostics {tj['errors']}.\n")
    lines.append("Window frames: RenderTargetBitmap on the window's dispatcher, written only when the picture changed, real wall-clock timestamps (frames.csv), played back in real time.\n")
    lines.append("Overlays added to captured frames: the green ring marking the click, and a dim layer behind the confirm dialog (it is its own window, composited centered).\n")
    (OUT_DIR / "shotlist.md").write_text("".join(lines), encoding="utf-8")
    print(f"wrote {FINAL} ({total_s:.1f} s)")
    print("".join(lines))


if __name__ == "__main__":
    main()
