"""One-command build of the Blender demo video.

    python -I tools/video/make_blender_demo.py [--phases install offline live] [--take N] [--build-only]

1. Installs dist/openui_blender-<v>.zip into a THROWAWAY Blender profile (BLENDER_USER_CONFIG / SCRIPTS /
   EXTENSIONS under dist/video/blender/work, never your real profile).
2. Runs GUI Blender (fixed 1920x1080 window geometry) once per phase with blender/demo/capture_demo.py, which
   captures real window frames with bpy.ops.screen.screenshot from a bpy.app.timers callback and records the
   wall-clock time of each frame. The live phase reads NEBIUS_API_KEY from the repo-root .env.local into the
   child process environment only; it is never printed, typed into a field or shown.
3. Builds real-time clips (ffmpeg concat demuxer with per-frame durations), cards, captions, and
   dist/video/openui-blender-demo.mp4 plus dist/video/blender/ (srt, shot list, raw stream text).
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KIT = ROOT / "tools" / "video" / "video_kit.py"
OUTDIR = ROOT / "dist" / "video" / "blender"
WORK = OUTDIR / "work"
BLENDER_CANDIDATES = [
    os.environ.get("BLENDER", ""),
    r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe",
    r"C:\Program Files\Blender Foundation\Blender 4.2\blender.exe",
    shutil.which("blender") or "",
]
LIVE_PROMPT = ("Make a control panel for the selected object: sliders for rotation around Z, uniform scale and "
               "roughness, a base color field and an Apply look button that sets them on the object; also bevel "
               "width and subdivision level sliders with an Add modifiers button.")
GREY = "0x060807"


def blender() -> str:
    for b in BLENDER_CANDIDATES:
        if b and Path(b).exists():
            return b
    sys.exit("Blender not found (set BLENDER)")


def run(cmd, env=None, **kw):
    return subprocess.run([str(c) for c in cmd], env=env, check=True, **kw)


def kit(*args):
    run([sys.executable, "-I", KIT, *args])


def version() -> str:
    import re
    t = (ROOT / "blender" / "openui_blender" / "blender_manifest.toml").read_text(encoding="utf-8")
    return re.search(r'^version\s*=\s*"([^"]+)"', t, re.M).group(1)


def zip_path() -> Path:
    z = ROOT / "dist" / f"openui_blender-{version()}.zip"
    if not z.exists():
        run(["bash", ROOT / "blender" / "tools" / "package.sh"])
    return z


def profile_env() -> dict:
    prof = WORK / "profile"
    env = dict(os.environ)
    for k in ("NEBIUS_API_KEY", "OPENUI_API_KEY", "OPENAI_API_KEY"):
        env.pop(k, None)  # keys only ever reach the live phase
    env.update(BLENDER_USER_CONFIG=str(prof / "config"), BLENDER_USER_SCRIPTS=str(prof / "scripts"),
               BLENDER_USER_EXTENSIONS=str(prof / "ext"))
    return env


def make_profile() -> dict:
    prof = WORK / "profile"
    shutil.rmtree(prof, ignore_errors=True)
    for d in ("config", "scripts", "ext"):
        (prof / d).mkdir(parents=True)
    env = profile_env()
    b = blender()
    run([b, "-b", "--factory-startup", "--python-expr",
         "import bpy; bpy.context.preferences.view.show_splash=False; bpy.ops.wm.save_userpref()"], env=env,
        stdout=subprocess.DEVNULL)
    run([b, "-b", "--factory-startup", "--command", "extension", "install-file", "-r", "user_default", "--enable",
         zip_path()], env=env)
    return env


def read_key() -> str:
    for line in (ROOT / ".env.local").read_text(encoding="utf-8").splitlines():
        if line.startswith("NEBIUS_API_KEY="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    sys.exit("NEBIUS_API_KEY missing in .env.local")


def capture(phase: str, out: Path, env: dict, extra: dict | None = None) -> None:
    shutil.rmtree(out, ignore_errors=True)
    e = dict(env)
    e.update(OPENUI_DEMO_PHASE=phase, OPENUI_DEMO_OUT=str(out), OPENUI_DEMO_EXPAND="[296,211]",
             OPENUI_DEMO_TAB="[1580,495]")
    if extra:
        e.update(extra)
    if phase == "live":
        e["NEBIUS_API_KEY"] = read_key()
    run([blender(), "--window-geometry", "0", "0", "1600", "1080", "--enable-event-simulate",
         "--python", ROOT / "blender" / "demo" / "capture_demo.py"], env=e, stdout=subprocess.DEVNULL,
        timeout=420)
    if not (out / "frames.json").exists():
        sys.exit("capture failed: " + phase)


# ----------------------------------------------------------------------------- clips

ZOOM = "crop=1280:720:320:120,scale=1920:1080:flags=lanczos"  # N panel + cube, text readable at 1080p
FULL = "scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2:color=%s" % GREY


def cap_t(cap: Path, event: str | None = None, note: str | None = None, last_note: str | None = None) -> float:
    d = json.loads((cap / "frames.json").read_text())
    if event:
        return next(e["t"] for e in d["events"] if e["what"].startswith(event))
    fr = d["frames"]
    if note:
        return next(f["t"] for f in fr if f["note"] == note)
    return fr[-1]["t"] + 0.15


def frames_clip(cap: Path, out: Path, t0: float, t1: float, crop: bool = False, slow: float = 1.0) -> float:
    """Real-time clip of the captured frames in [t0, t1): each PNG is shown for the wall-clock time until the
    next one was captured (times slow when slow > 1). Returns the clip duration."""
    d = json.loads((cap / "frames.json").read_text())
    fr = [f for f in d["frames"] if t0 <= f["t"] < t1]
    lst = cap / ("concat_%s.txt" % out.stem)
    lines = []
    for a, b in zip(fr, fr[1:] + [None]):
        dur = ((b["t"] - a["t"]) if b else 0.15) * slow
        lines.append(f"file '{(cap / a['f']).as_posix()}'\nduration {dur:.4f}")
    lines.append(f"file '{(cap / fr[-1]['f']).as_posix()}'")
    lst.write_text("\n".join(lines) + "\n")
    vf = (ZOOM if crop else FULL) + ",fps=30,format=yuv420p"
    run(["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", lst, "-vf", vf,
         "-c:v", "libx264", "-crf", "18", "-r", "30", out])
    return probe(out)


def probe(path: Path) -> float:
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                       capture_output=True, text=True, check=True)
    return float(r.stdout.strip())


def srt_time(t: float) -> str:
    ms = int(round(t * 1000))
    return "%02d:%02d:%02d,%03d" % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000)


def build(live_cap: Path) -> None:
    tmp = WORK / "clips"
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    segs: list[tuple[str, Path]] = []
    maps: dict[str, list] = {}   # name -> (capture t0, t1, slow) so captions can be placed by capture time

    def card(name, kind, seconds, **kw):
        png, mp4 = tmp / (name + ".png"), tmp / (name + ".mp4")
        args = [kind, png, "--kicker", kw["kicker"], "--title", kw["title"]]
        if kind == "card":
            args += ["--sub", kw.get("sub", ""), "--foot", kw.get("foot", "")]
        else:
            for s in kw["steps"]:
                args += ["--step", s]
        kit(*args)
        kit("still", png, mp4, "--seconds", str(seconds))
        segs.append((name, mp4))

    def clip(name, cap, t0, t1, crop=False, slow=1.0):
        mp4 = tmp / (name + ".mp4")
        frames_clip(cap, mp4, t0, t1, crop, slow)
        segs.append((name, mp4))
        maps[name] = (cap, t0, t1, slow)

    ci, co = WORK / "cap_install", WORK / "cap_offline"
    card("title", "card", 3.5, kicker="[ Blender ]", title="OpenUI for Blender",
         sub="Model-generated UI, streamed into native Blender panels. Pure Python, whitelisted undoable tools.")
    card("install_steps", "steps", 5, kicker="[ Install ]", title="Install the release zip",
         steps=["Download openui_blender-0.1.0.zip from Releases",
                "Edit > Preferences > Get Extensions > Install from Disk",
                "Open the N panel in the 3D Viewport: OpenUI tab"])
    clip("install", ci, cap_t(ci, event="preferences"), cap_t(ci))
    card("use_card", "card", 2.5, kicker="[ Use ]", title="No key needed",
         sub="Offline mode replays a recorded stream into the sidebar.")
    o0, os_, oe = cap_t(co, note="idle panel"), cap_t(co, event="send pressed"), cap_t(co)
    clip("offline_a", co, o0, os_)                       # full window: panel, prompt typed
    clip("offline_b", co, os_, oe, crop=True)            # zoom: stream, sliders, popup, result
    card("live_card", "card", 3.0, kicker="[ Live model ]", title="Now a real prompt",
         sub="Nebius DeepSeek V4.1 Flash, thinking off. Real-time capture.")
    lc = live_cap
    l0, ls, lf, ld, le = (cap_t(lc, note="idle panel, offline on"), cap_t(lc, event="send pressed"),
                          cap_t(lc, event="stream finished"), cap_t(lc, event="dragging"), cap_t(lc, event="object state"))
    end = cap_t(lc)
    clip("live_a", lc, l0, ls)                           # full window: offline off, prompt typed
    clip("live_b", lc, ls, ld, crop=True)                # zoom: the stream, real time
    clip("live_slow", lc, ls, lf + 0.8, crop=True, slow=4.0)  # same frames, 4x slower
    clip("live_c", lc, ld, le, crop=True)                # zoom: sliders, buttons, tool calls
    clip("live_d", lc, le, end)                          # full window: the changed cube
    card("end", "card", 5.0, kicker="[ Conformance ]", title="59/59 + 12/12",
         sub="Official OpenUI 1.0 fixtures: program and interactions. Same core design in Godot, Blender, PowerShell.",
         foot="github.com/amit-ksh/openui-connector/releases")

    offs, t = {}, 0.0
    for name, mp4 in segs:
        offs[name] = t
        t += probe(mp4)
    total = t
    caps = []

    def vt(name, capt):  # capture time -> final video time
        _, t0, _, slow = maps[name]
        return offs[name] + (capt - t0) * slow

    def cap(a, b, text):
        caps.append((a, b, text))

    ev = lambda c, pre: cap_t(c, event=pre)
    tadd = ev(ci, "Add-ons list")
    cap(vt("install", cap_t(ci, event="preferences")) + 0.2, vt("install", tadd) - 0.2, "Installed from the release zip")
    cap(vt("install", tadd) + 0.2, offs["install"] + probe(tmp / "install.mp4") - 0.1, "Enabled: OpenUI is ticked")
    cap(offs["offline_a"] + 0.3, offs["offline_a"] + 3.0, "N panel, OpenUI tab")
    cap(vt("offline_b", os_) + 0.3, vt("offline_b", ev(co, "dragging")) - 0.3, "Offline sample streams in")
    td = ev(co, "dragging")
    tp = [e["t"] for e in json.loads((co / "frames.json").read_text())["events"] if e["what"].startswith("confirmation")]
    cap(vt("offline_b", td), vt("offline_b", td) + 2.5, "Sliders write real properties")
    if tp:
        cap(vt("offline_b", tp[0]) - 1.0, vt("offline_b", tp[0]) + 2.2, "Tool call asks first")
        cap(vt("offline_b", tp[0]) + 2.3, offs["offline_b"] + probe(tmp / "offline_b.mp4"), "Applied, undoable with Ctrl+Z")
    cap(offs["live_a"] + 0.3, offs["live_a"] + 3.0, "Offline mode off, live model")
    cap(offs["live_b"] + 0.2, offs["live_b"] + probe(tmp / "live_b.mp4") - 0.1, "Streaming from the live model, 1x")
    cap(offs["live_slow"] + 0.3, offs["live_slow"] + probe(tmp / "live_slow.mp4") - 0.2, "Same live take, 4x slower")
    pb = [e["t"] for e in json.loads((lc / "frames.json").read_text())["events"] if e["what"].startswith("press button")]
    cap(offs["live_c"] + 0.2, vt("live_c", pb[0]) - 0.1, "Drag the generated sliders")
    cap(vt("live_c", pb[0]), vt("live_c", pb[0]) + 4.0, "Button calls a registered tool")
    if len(pb) > 1:
        cap(vt("live_c", pb[1]), vt("live_c", pb[1]) + 3.5, "Modifiers added to the cube")
    caps.sort()
    caps = [(a, min(b, caps[i + 1][0] - 0.05) if i + 1 < len(caps) else b, x) for i, (a, b, x) in enumerate(caps)]
    srt = OUTDIR / "captions.srt"
    # Bottom-left ({\an1}) keeps captions over the 3D viewport, clear of the N-panel on the right.
    srt.write_text("".join("%d\n%s --> %s\n{\\an1}%s\n\n" % (i + 1, srt_time(a), srt_time(b), x)
                           for i, (a, b, x) in enumerate(sorted(caps)) if b > a), encoding="utf-8")

    joined = tmp / "joined.mp4"
    kit("concat", joined, *[m for _, m in segs])
    final = ROOT / "dist" / "video" / "openui-blender-demo.mp4"
    kit("caption", joined, final, "--srt", srt)
    shot = [{"segment": n, "start": round(offs[n], 2), "end": round(offs[n] + probe(m), 2),
             **({"capture_t0": round(maps[n][1], 2), "capture_t1": round(maps[n][2], 2), "slow": maps[n][3]} if n in maps else {})}
            for n, m in segs]
    (OUTDIR / "shot_list.json").write_text(json.dumps({"total": round(total, 2), "shots": shot}, indent=1), encoding="utf-8")
    print("video:", final, "%.1f s" % total)


def qualifies(cap: Path) -> tuple[bool, str]:
    """Apply look wrote rotation to Z only (x = y = 0) and both BEVEL and SUBSURF were added."""
    import re
    log = (cap / "capture.log").read_text(encoding="utf-8")
    m = re.search(r"object state: .* -> (\[.*\])\s*$", log, re.M)
    if not m:
        return False, "no final state"
    rot, scale, mods, col = json.loads(m.group(1))
    why = []
    if not (rot[2] != 0 and rot[0] == 0 and rot[1] == 0):
        why.append("rotation %s not Z only" % rot)
    if not {"BEVEL", "SUBSURF"} <= set(mods):
        why.append("modifiers %s" % mods)
    return (not why), "; ".join(why)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--phases", nargs="*", default=["install", "offline", "live"])
    ap.add_argument("--take", type=int, default=0, help="live take number to build from (default: the last captured)")
    ap.add_argument("--build-only", action="store_true")
    ap.add_argument("--prompt", default=LIVE_PROMPT)
    ap.add_argument("--auto", type=int, default=0, help="capture up to N live takes until one qualifies (see qualifies)")
    a = ap.parse_args()
    OUTDIR.mkdir(parents=True, exist_ok=True)
    if not a.build_only:
        env = make_profile()
        for ph in a.phases:
            if ph == "live":
                n = a.take or 1
                capture("live", WORK / f"cap_live_take{n}", env, {"OPENUI_DEMO_PROMPT": a.prompt})
            else:
                capture(ph, WORK / f"cap_{ph}", env)
    if a.auto and not a.build_only:
        for n in range(a.take or 1, (a.take or 1) + a.auto):
            if n > (a.take or 1):
                capture("live", WORK / f"cap_live_take{n}", env, {"OPENUI_DEMO_PROMPT": a.prompt})
            ok, why = qualifies(WORK / f"cap_live_take{n}")
            print("take", n, "qualifies" if ok else "no: " + why, flush=True)
            if ok:
                a.take = n
                break
        else:
            a.take = 0
    take = a.take or max(int(p.name.replace("cap_live_take", "")) for p in WORK.glob("cap_live_take*"))
    live = WORK / f"cap_live_take{take}"
    # keep the raw stream of the chosen take next to the other deliverables
    if (live / "stream.txt").exists():
        shutil.copy(live / "stream.txt", OUTDIR / "live_stream.txt")
        shutil.copy(live / "capture.log", OUTDIR / "live_capture.log")
    build(live)


if __name__ == "__main__":
    main()
