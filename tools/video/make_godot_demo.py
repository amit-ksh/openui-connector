"""Builds dist/video/openui-godot-demo.mp4 from real captures made by the app itself.

    python -I tools/video/make_godot_demo.py [--skip-capture] [--takes 3]

Captures (all via viewport/window texture grabs with wall-clock timestamps, no screen recording):
  * editor dock, offline sample:  tools/video/godot/editor_capture/plugin.gd (in a throwaway project copy)
  * shop game offline replay and up to N live takes: tools/video/godot/capture_shop.gd
The live key is read from repo-root .env.local into the Godot child process only.
"""
from __future__ import annotations
import argparse, json, os, shutil, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
import video_kit as vk  # noqa: E402

OUT = ROOT / "dist" / "video" / "godot"
WORK = OUT / "work"
def _godot() -> list[str]:
    for c in (os.environ.get("GODOT"), shutil.which("godot4"), shutil.which("godot"),
              str(Path.home() / "Downloads" / "Godot_v4.7.2-stable_win64.exe")):
        if c and Path(c).exists():
            return [c]
    sys.exit("Godot not found; set GODOT")


GODOT = _godot()


def env_with_key() -> dict:
    env = dict(os.environ)
    for line in (ROOT / ".env.local").read_text(encoding="utf-8").splitlines():
        if line.startswith("NEBIUS_API_KEY="):
            env["NEBIUS_API_KEY"] = line.split("=", 1)[1].strip().strip('"')
    for k in ("THESYS_API_KEY", "BEDROCK_API_KEY", "OPENUI_API_KEY"):
        env.pop(k, None)
    return env


def run_godot(args: list[str], env: dict | None = None, timeout: int = 180) -> None:
    subprocess.run(GODOT + args, env=env, timeout=timeout, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def capture(takes: int) -> None:
    shop = str(ROOT / "tools/video/godot/capture_shop.gd")
    shutil.rmtree(OUT / "offline", ignore_errors=True)
    run_godot(["--path", str(ROOT / "godot"), "--resolution", "1600x900", "--script", shop, "--", str(OUT / "offline"), "offline"],
              env={k: v for k, v in os.environ.items() if "API_KEY" not in k})
    for i in range(1, takes + 1):
        shutil.rmtree(OUT / f"take{i}", ignore_errors=True)
        run_godot(["--path", str(ROOT / "godot"), "--resolution", "1600x900", "--script", shop, "--", str(OUT / f"take{i}"), "live"], env=env_with_key())
    # Editor dock capture in a throwaway copy of the project with the demo-only plugin enabled.
    tmp = Path(tempfile.mkdtemp(prefix="oui_editor_cap_"))
    try:
        g = ROOT / "godot"
        for d in ("addons", "demo"):
            shutil.copytree(g / d, tmp / d)
        shutil.copy(g / "project.godot", tmp / "project.godot")
        shutil.copytree(ROOT / "tools/video/godot/editor_capture", tmp / "addons/vidcap")
        p = tmp / "project.godot"
        p.write_text(p.read_text().replace('"res://addons/openui/plugin.cfg"', '"res://addons/openui/plugin.cfg", "res://addons/vidcap/plugin.cfg"'))
        shutil.rmtree(OUT / "editor", ignore_errors=True)
        env = {k: v for k, v in os.environ.items() if "API_KEY" not in k}
        env["OUI_CAP_DIR"] = str(OUT / "editor")
        run_godot(["--editor", "--path", str(tmp)], env=env, timeout=180)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def ff(*a: str) -> None:
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *a], check=True)


def realtime_clip(cap: Path, out: Path, start: float, end: float, slow: float = 1.0) -> None:
    """Frames with wall-clock durations (ffconcat) -> 30 fps clip; slow=4 plays the same frames 4x slower."""
    vf = f"trim=start={start}:end={end},setpts={slow}*(PTS-STARTPTS),fps=30,{vk.FIT}"
    ff("-f", "concat", "-safe", "0", "-i", str(cap / "frames.txt"), "-vf", vf, *vk.ENC, "-an", str(out))


def dur(p: Path) -> float:
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)], capture_output=True, text=True)
    return float(r.stdout.strip())


def pick_take(takes: int) -> Path:
    best, score = None, None
    for i in range(1, takes + 1):
        t = OUT / f"take{i}"
        try:
            tm = json.loads((t / "timing.json").read_text())
        except Exception:
            continue
        ok = tm["errors"] == 0 and tm["buy_buttons"] > 0 and tm["gold_after"] < 250 and tm["total_ms"] > 0
        s = (ok, -tm["total_ms"] if ok else 0)
        has_metric = "Metric(" in (t / "stream.txt").read_text() and "gold.gold" in (t / "stream.txt").read_text() and "goldMetric" in (t / "stream.txt").read_text().split("root =")[1] if False else ("Metric(" in (t / "stream.txt").read_text())
        s = (ok, has_metric, tm["total_ms"])  # prefer a visible gold metric, then the longer stream
        if best is None or s > score:
            best, score = t, s
    return best


def build(takes: int) -> None:
    W = WORK
    shutil.rmtree(W, ignore_errors=True)
    W.mkdir(parents=True)
    k = vk
    # Cards
    k.card(str(W / "c_title.png"), "[ Godot ]", "OpenUI for Godot", "Generative UI from an LLM, rendered live as native Controls. Pure GDScript, no binaries.", "Burn The Chat - Renderer track")
    k.steps(str(W / "c_install.png"), "[ Install ]", "Two minutes, from the release zip",
            ["Download `openui-godot-0.1.0.zip` from Releases", "Unzip into your project root (`addons/openui/`)", "Project Settings > Plugins: tick **OpenUI**", "Open the OpenUI dock and press Send. Offline mode needs no key"], "github.com/amit-ksh/openui-connector/releases")
    k.card(str(W / "c_live.png"), "[ The build ]", "An in-game shop, written by the model", "Prompt to a live model (DeepSeek V4.1 Flash via Nebius). The UI streams in, Buy calls a registered game tool.", "Godot viewport capture, wall-clock timing")
    take = pick_take(takes)
    tm = json.loads((take / "timing.json").read_text())
    k.steps(str(W / "c_tools.png"), "[ Tools ]", "The only door into game state",
            ["`register_tool(\"buy_item\", _buy_item, schema, RISK_MEDIUM)`", "`register_tool(\"get_inventory\", ...)` and `get_gold`", "Generated Buy button runs `@Run(buy_item)`", "Game code validates gold and stock"], "godot/demo/shop/shop.gd")
    k.card(str(W / "c_stats.png"), "[ Live take ]", f"TTFT {tm['ttft_ms']/1000:.2f} s, total {tm['total_ms']/1000:.2f} s",
           f"{tm['source_chars']} characters of OpenUI Lang, {tm['errors']} errors. Two Buy clicks took gold from 250 to {tm['gold_after']}.", "Measured in-engine on this take")
    k.card(str(W / "c_end.png"), "[ Conformance ]", "59/59 + 12/12", "Official OpenUI fixtures pass. Same core runs in Blender and PowerShell/WPF.", "Download: github.com/amit-ksh/openui-connector/releases")
    segs: list[tuple[str, Path, list[tuple[float, float, str]]]] = []  # (name, clip, captions relative)
    for n, sec in (("c_title", 3.5), ("c_install", 7), ("c_live", 4.5), ("c_tools", 6), ("c_stats", 5), ("c_end", 5)):
        k.still(str(W / f"{n}.png"), str(W / f"{n}.mp4"), sec)
    # Editor clip: from just before typing to end
    ed = OUT / "editor"
    edt = json.loads((ed / "timing.json").read_text())["duration_ms"] / 1000
    realtime_clip(ed, W / "editor.mp4", 8.3, edt - 1.0)
    realtime_clip(OUT / "offline", W / "offline.mp4", 1.0, 9.5)
    g0 = tm["gen_start_ms"] / 1000
    g1 = g0 + tm["total_ms"] / 1000
    realtime_clip(take, W / "live.mp4", 0.8, tm["duration_ms"] / 1000 - 0.5)
    realtime_clip(take, W / "slow.mp4", g0 - 0.15, g1 + 0.25, slow=4)
    order = [("c_title", []), ("c_install", []), ("editor", [("Real editor window, OpenUI dock, offline sample", 0.3, 5), ("UI streams into the dock as Controls", 5, 9.5)]),
             ("offline", [("In-game shop, offline replay, no key", 0.3, 5)]),
             ("c_live", []),
             ("live", [(f"Live model, real time (1x)", 0.2, 5), ("{\\an7}Real mouse clicks call buy_item", 5, dur(W / "live.mp4") - 0.2)]),
             ("slow", [("{\\an7}Same live take, 4x slower", 0.2, dur(W / "slow.mp4") - 0.2)]),
             ("c_tools", []), ("c_stats", []), ("c_end", [])]
    clips, srt, t = [], [], 0.0
    def ts(x: float) -> str:
        h, m, s = int(x // 3600), int(x % 3600 // 60), x % 60
        return f"{h:02d}:{m:02d}:{int(s):02d},{int(round((s % 1) * 1000)):03d}"
    idx = 1
    for name, caps in order:
        p = W / f"{name}.mp4"
        clips.append(str(p))
        for text, a, b in caps:
            srt.append(f"{idx}\n{ts(t + a)} --> {ts(t + min(b, dur(p) - 0.05))}\n{text}\n")
            idx += 1
        t += dur(p)
    (OUT / "captions.srt").write_text("\n".join(srt), encoding="utf-8")
    k.concat(str(W / "all.mp4"), clips)
    final = ROOT / "dist" / "video" / "openui-godot-demo.mp4"
    k.caption(str(W / "all.mp4"), str(final), str(OUT / "captions.srt"))
    shutil.copy(take / "stream.txt", OUT / "stream.txt")
    shutil.copy(take / "recording.json", OUT / "stream_recording.json")
    (OUT / "shot_list.txt").write_text(
        "Shot list (start s, name)\n" + "\n".join(f"{s:6.1f}  {n}" for s, n in _starts(order, W)) + f"\nchosen take: {take.name}\n" + json.dumps(tm, indent=1), encoding="utf-8")
    print("wrote", final, f"{dur(final):.1f}s", "take", take.name, tm)


def _starts(order, W):
    t = 0.0
    for name, _ in order:
        yield t, name
        t += dur(W / f"{name}.mp4")


if __name__ == "__main__":  # noqa
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-capture", action="store_true")
    ap.add_argument("--takes", type=int, default=3)
    a = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if not a.skip_capture:
        capture(a.takes)
    build(a.takes)
