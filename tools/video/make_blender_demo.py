"""One-command build of the Blender demo video.

    python -I tools/video/make_blender_demo.py [--phases install assets] [--take N] [--auto N] [--build-only]

1. Installs dist/openui_blender-<v>.zip into a THROWAWAY Blender profile (BLENDER_USER_CONFIG / SCRIPTS /
   EXTENSIONS under dist/video/blender/work, never your real profile).
2. Runs GUI Blender (fixed 1920x1080 window geometry) once per phase with blender/demo/capture_demo.py, which
   captures real window frames with bpy.ops.screen.screenshot from a bpy.app.timers callback and records the
   wall-clock time of each frame. The live phase reads NEBIUS_API_KEY from the repo-root .env.local into the
   child process environment only; it is never printed, typed into a field or shown.
   The assets phase builds a house and a prop kit with the add-on's own build_house / build_props tools.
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
ASSET_PROMPT = ("Asset builder: a small house (floors, roof style, colours) and a prop kit (crates, barrels, fence). "
                "The house sits at the origin; give the prop kit x and y position fields, and the prop kit goes in "
                "front of the house.")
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
             OPENUI_DEMO_TAB="[1583,425]")
    if extra:
        e.update(extra)
    if phase in ("live", "assets"):
        e["NEBIUS_API_KEY"] = read_key()
    run([blender(), "--window-geometry", "0", "0", "1600", "1080", "--enable-event-simulate",
         "--python", ROOT / "blender" / "demo" / "capture_demo.py"], env=e, stdout=subprocess.DEVNULL,
        timeout=420)
    if not (out / "frames.json").exists():
        sys.exit("capture failed: " + phase)


# ----------------------------------------------------------------------------- clips

ZOOM = "crop=1280:720:290:120,scale=1920:1080:flags=lanczos"  # N panel + cube, text readable at 1080p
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


VO_DIR = OUTDIR / "vo"
LINES = [  # narration, one idea each; ElevenLabs "Matilda" via video_kit.py tts (cached by text)
    "OpenUI for Blender lets a model write a user interface, and then use it to build real things in your scene.",
    "Install is the standard way: pick the zip under Get Extensions, and OpenUI shows up enabled.",
    "Now a live prompt: an asset builder, with a small house and a prop kit.",
    "The model's panel streams in, one native Blender widget at a time.",
    "I choose two floors, a gable roof and warm colours, then press Build house.",
    "Blender asks first. Then it builds real mesh: walls, roof, windows, a door and a chimney.",
    "Next, the prop kit. Crates first, then barrels, then a fence.",
    "Everything lands in one collection, and a single undo step takes it back.",
    "Fifty-nine of fifty-nine, and twelve of twelve official conformance tests. Get it from the releases page.",
]
CAPTIONS = [None, "Installed and enabled", "Live prompt: asset builder", "Panel streams in", "Set the controls",
            "Build house: confirm, then build", "Props: crates, barrels, fence", "One collection, one undo step", None]


def kit_out(*args) -> str:
    return subprocess.run([sys.executable, "-I", str(KIT), *map(str, args)], check=True, capture_output=True, text=True).stdout.strip()


def final_objects(cap: Path) -> list[str]:
    import ast
    log = (cap / "capture.log").read_text(encoding="utf-8")
    last = [ln for ln in log.splitlines() if "scene objects at end:" in ln]
    return ast.literal_eval(last[-1].split("scene objects at end:", 1)[1].strip()) if last else []


def qualifies(cap: Path) -> tuple[bool, str]:
    """Both builds worked: a house, crates, barrels and a fence exist, and the prop position fields were found."""
    try:
        objs = final_objects(cap)
    except Exception as exc:  # noqa: BLE001
        return False, "no final state (%s)" % exc
    log = (cap / "capture.log").read_text(encoding="utf-8")
    why = []
    if "OUI_House" not in objs:
        why.append("no house")
    for k in ("Crate", "Barrel", "Fence"):
        if sum(o.startswith("OUI_" + k) for o in objs) < 3:
            why.append("fewer than 3 " + k)
    for w in ("propx", "propy"):
        if "no field for " + w in log:
            why.append("no " + w + " field")
    return (not why), "; ".join(why)


def cut(cap: Path, out: Path, a: float, b: float, crop: bool) -> float:
    return frames_clip(cap, out, a, b, crop)


def hold_to(mp4: Path, out: Path, seconds: float) -> None:
    """Freeze the last frame so the clip lasts at least `seconds` (the narration line is longer than the shot)."""
    d = probe(mp4)
    if d >= seconds - 0.02:
        shutil.copy(mp4, out)
        return
    run(["ffmpeg", "-y", "-loglevel", "error", "-i", mp4, "-vf", "tpad=stop_mode=clone:stop_duration=%.3f" % (seconds - d),
         "-c:v", "libx264", "-crf", "18", "-r", "30", "-pix_fmt", "yuv420p", out])


def build(ca: Path, ci: Path) -> None:
    tmp = WORK / "clips"
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    VO_DIR.mkdir(parents=True, exist_ok=True)
    durs = []
    for i, text in enumerate(LINES):
        durs.append(float(kit_out("tts", VO_DIR / ("line%d.mp3" % (i + 1)), "--text", text)))
    print("narration seconds:", ["%.1f" % d for d in durs], "chars:", sum(len(t) for t in LINES), "words:", sum(len(t.split()) for t in LINES))

    def card(name, kind, kicker, title, sub="", foot="", steps=(), seconds=3.0):
        png, mp4 = tmp / (name + ".png"), tmp / (name + ".mp4")
        args = [kind, png, "--kicker", kicker, "--title", title]
        if kind == "card":
            args += ["--sub", sub, "--foot", foot]
        else:
            for st in steps:
                args += ["--step", st]
        kit(*args)
        kit("still", png, mp4, "--seconds", "%.2f" % seconds)
        return mp4

    t_pref = cap_t(ci, event="preferences")
    t_add = cap_t(ci, event="Add-ons list")
    i1, i2 = tmp / "i1.mp4", tmp / "i2.mp4"
    cut(ci, i1, t_pref, t_pref + 2.2, False)
    cut(ci, i2, t_add, cap_t(ci), False)
    install = tmp / "install.mp4"
    kit("concat", install, i1, i2)

    e = lambda ev: cap_t(ca, event=ev)
    ev_send, ev_ctrl, ev_press = e("send pressed"), e("setting house controls"), e("press button")
    ev_props, ev_orbit = e("props:"), e("orbit start")
    t_idle, t_end = cap_t(ca, note="idle panel, offline on"), cap_t(ca)
    visuals = [
        ("title", card("title", "card", "[ Blender ]", "OpenUI for Blender", "A model writes the interface, then builds real assets with it.", seconds=durs[0] + 0.25)),
        ("install", install),
        ("live_a", None, t_idle, ev_send, False),
        ("live_b", None, ev_send, ev_ctrl, True),
        ("live_c", None, ev_ctrl, ev_press, True),
        ("live_d", None, ev_press, ev_props, True),
        ("live_e", None, ev_props, ev_orbit, True),
        ("orbit", None, ev_orbit, t_end, False),
        ("end", card("end", "card", "[ Download ]", "OpenUI for Blender", "Free and open source. Install it from the release zip.",
                     "github.com/amit-ksh/openui-connector/releases   |   Voice: ElevenLabs", seconds=4.0)),
    ]
    beats, t = [], 0.0
    srt, vo, vo_args = [], [], []
    clips = []
    for i, v in enumerate(visuals):
        raw = v[1] if v[1] is not None else tmp / (v[0] + "_raw.mp4")
        if v[1] is None:
            cut(ca, raw, v[2], v[3], v[4])
        silent = v[0] == "end"   # end card carries no narration (conformance line dropped)
        need = 4.0 if silent else durs[i] + 0.2
        out = tmp / (v[0] + "_h.mp4")
        hold_to(raw, out, need if v[0] not in ("title", "end") else max(need, 3.0))
        d = probe(out)
        if not silent:
            vo.append({"line": i + 1, "start": round(t + 0.15, 2), "text": LINES[i], "mp3": "vo/line%d.mp3" % (i + 1)})
            vo_args.append("%s@%.2f" % (VO_DIR / ("line%d.mp3" % (i + 1)), t + 0.15))
        if CAPTIONS[i]:
            srt.append((t + 0.3, t + d - 0.2, CAPTIONS[i]))
        beats.append({"beat": v[0], "start": round(t, 2), "end": round(t + d, 2), "line": LINES[i], "voice_seconds": round(durs[i], 2)})
        clips.append(out)
        t += d
    OUTDIR.mkdir(parents=True, exist_ok=True)
    srt_path = OUTDIR / "captions.srt"
    srt_path.write_text("".join("%d\n%s --> %s\n{\\an1}%s\n\n" % (i + 1, srt_time(a), srt_time(b), x) for i, (a, b, x) in enumerate(srt)), encoding="utf-8")
    joined = tmp / "joined.mp4"
    kit("concat", joined, *clips)
    captioned = tmp / "captioned.mp4"
    kit("caption", joined, captioned, "--srt", srt_path)
    final = ROOT / "dist" / "video" / "openui-blender-demo.mp4"
    old = ROOT / "dist" / "video" / "old"
    if final.exists():
        old.mkdir(exist_ok=True)
        shutil.copy(final, old / ("openui-blender-demo-%d.mp4" % int(final.stat().st_mtime)))
    kit("mux", captioned, final, *sum((["--vo", v] for v in vo_args), []))
    (OUTDIR / "narration.json").write_text(json.dumps({"words_per_second": 2.7, "total": round(t, 2), "lines": vo}, indent=1), encoding="utf-8")
    (OUTDIR / "shot_list.json").write_text(json.dumps({"total": round(t, 2), "beats": beats}, indent=1), encoding="utf-8")
    (OUTDIR / "script.txt").write_text("\n".join("%d. %s" % (i + 1, l) for i, l in enumerate(LINES)) + "\n", encoding="utf-8")
    print("video:", final, "%.1f s" % t)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--phases", nargs="*", default=["install", "assets"])
    ap.add_argument("--take", type=int, default=0, help="assets take number to capture / build from")
    ap.add_argument("--auto", type=int, default=1, help="capture up to N assets takes until one qualifies")
    ap.add_argument("--build-only", action="store_true")
    ap.add_argument("--prompt", default=ASSET_PROMPT)
    a = ap.parse_args()
    OUTDIR.mkdir(parents=True, exist_ok=True)
    take = a.take or 1
    if not a.build_only:
        env = make_profile()
        if "install" in a.phases:
            capture("install", WORK / "cap_install", env)
        if "assets" in a.phases:
            for n in range(take, take + a.auto):
                capture("assets", WORK / f"cap_assets_take{n}", env, {"OPENUI_DEMO_PROMPT": a.prompt})
                ok, why = qualifies(WORK / f"cap_assets_take{n}")
                print("take", n, "qualifies" if ok else "no: " + why, flush=True)
                take = n
                if ok:
                    break
    if not a.take and a.build_only:
        take = max(int(p.name.replace("cap_assets_take", "")) for p in WORK.glob("cap_assets_take*"))
    ca = WORK / f"cap_assets_take{take}"
    shutil.copy(ca / "stream.txt", OUTDIR / "live_stream.txt")
    shutil.copy(ca / "capture.log", OUTDIR / "live_capture.log")
    build(ca, WORK / "cap_install")


if __name__ == "__main__":
    main()
