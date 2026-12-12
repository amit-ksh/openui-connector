"""Builds dist/video/openui-godot-demo.mp4 (about 60 s, 1x, narrated) from real captures of the
Ridgeline Duel demo, which are made by the game itself (viewport texture grabs with wall-clock times).

    python -I tools/video/make_duel_demo.py [--skip-capture] [--takes 3]

The live model key is read from .env.local into the Godot child process only; narration uses
video_kit.py tts/mux (ElevenLabs). Demo knobs for the capture: DUEL_ENEMY_HP=30 (the enemy starts
weakened so the round ends within the clip) and DUEL_SEED=7.
"""
from __future__ import annotations
import argparse, json, os, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
import video_kit as vk  # noqa: E402
import make_godot_demo as old  # noqa: E402  (godot lookup, realtime_clip, dur, env_with_key)

OUT = ROOT / "dist" / "video" / "godot"
DUEL = OUT / "duel"
WORK = DUEL / "work"
VO_DIR = DUEL / "vo"   # narration cache: survives rebuilds so lines are never re-synthesised (free-tier credits)

SCRIPT = [
    ("vo1", "Meet Ridgeline Duel, a tank game whose heads-up display is written by an A I model while you watch."),
    ("vo2", "Installing takes a minute. Unzip the release into your project, tick Open U I in the plugin list, and add a surface node to your scene."),
    ("vo3", "I type one request. The model streams back a battle panel, and each piece appears the moment it arrives."),
    ("vo4", "Sliders, a weapon picker, live wind and health. All of it reads the game through tools the game registered."),
    ("vo5", "I set the angle and power with the generated sliders, pick the splitter, and press fire. That button calls the game's own fire tool."),
    ("vo6", "The shell flies, the ground breaks, the enemy takes damage. Then the computer shoots back."),
    ("vo7", "A few more shots, and the round is mine."),
    ("vo8", "Fifty nine of fifty nine official tests pass. Download it on Git Hub."),
]


def capture(takes: int) -> None:
    script = str(ROOT / "tools/video/godot/capture_duel.gd")
    for i in range(1, takes + 1):
        shutil.rmtree(DUEL / f"take{i}", ignore_errors=True)
        env = old.env_with_key()
        env["DUEL_ENEMY_HP"] = "30"
        env["DUEL_SEED"] = "7"
        old.run_godot(["--path", str(ROOT / "godot"), "--resolution", "1600x900", "--script", script, "--", str(DUEL / f"take{i}")], env=env, timeout=240)


def pick_take(takes: int) -> Path | None:
    best, score = None, None
    for i in range(1, takes + 1):
        t = DUEL / f"take{i}"
        try:
            tm = json.loads((t / "timing.json").read_text())
        except Exception:
            continue
        ok = tm["final"]["winner"] == 0 and tm["errors"] == 0 and tm.get("hud_ok") and "error" not in tm \
            and not any(k.startswith("weapon_pick_failed") for k in tm)
        s = (bool(ok), -tm["duration_s"])
        if best is None or s > score:
            best, score = t, s
    return best


def ts(x: float) -> str:
    h, m, s = int(x // 3600), int(x % 3600 // 60), x % 60
    return f"{h:02d}:{m:02d}:{int(s):02d},{int(round((s % 1) * 1000)):03d}"


def build(takes: int) -> None:
    shutil.rmtree(WORK, ignore_errors=True)
    WORK.mkdir(parents=True)
    VO_DIR.mkdir(parents=True, exist_ok=True)
    vo = {}
    for k, text in SCRIPT:
        vo[k] = vk.tts(str(VO_DIR / f"{k}.mp3"), text)
    chars = sum(len(t) for _, t in SCRIPT)
    take = pick_take(takes)
    tm = json.loads((take / "timing.json").read_text())
    mk = tm["marks"]
    print("take", take.name, "narration chars", chars, {k: round(v, 1) for k, v in vo.items()})

    vk.card(str(WORK / "c_title.png"), "[ Godot ]", "Ridgeline Duel", "A tank game with a battle HUD written live by an AI model. OpenUI for Godot, pure GDScript.", "Burn The Chat - Renderer track")
    vk.steps(str(WORK / "c_install.png"), "[ Install ]", "One minute from the release zip",
             ["Download `openui-godot-0.1.0.zip` from Releases", "Unzip into your project root", "Project Settings > Plugins: tick **OpenUI**", "Add an `OpenUISurface`, register your tools"], "github.com/amit-ksh/openui-connector/releases")
    vk.card(str(WORK / "c_end.png"), "[ Conformance ]", "59/59 + 12/12", "Official OpenUI fixtures pass. The same core runs in Blender and PowerShell/WPF.",
            "github.com/amit-ksh/openui-connector/releases      Voice: ElevenLabs")
    d_title = max(3.5, vo["vo1"] + 0.7)
    d_install = max(6.0, vo["vo2"] + 0.7)
    vk.still(str(WORK / "c_title.png"), str(WORK / "title.mp4"), d_title)
    vk.still(str(WORK / "c_install.png"), str(WORK / "install.mp4"), d_install)

    # Voice start times inside the game clip (clip time 0 = take time c0)
    c0 = max(mk["start"] - 0.4, 0.0)
    rel = lambda t: t - c0  # noqa: E731
    starts = {}
    starts["vo3"] = rel(mk["start"])
    starts["vo4"] = max(rel(mk["hud_done"]) + 0.3, starts["vo3"] + vo["vo3"] + 0.25)
    starts["vo5"] = max(rel(mk["aim0"]), starts["vo4"] + vo["vo4"] + 0.25)
    starts["vo6"] = max(rel(mk["fire0"]) + 0.2, starts["vo5"] + vo["vo5"] + 0.25)
    last_fire = max(v for k, v in mk.items() if k.startswith("fire"))
    starts["vo7"] = max(rel(last_fire) - 0.5, starts["vo6"] + vo["vo6"] + 0.25)
    game_end = max(rel(mk["end"]), starts["vo7"] + vo["vo7"] + 1.0)
    c1 = c0 + game_end
    old.realtime_clip(take, WORK / "game.mp4", c0, c1)
    game_len = old.dur(WORK / "game.mp4")
    vk.still(str(WORK / "c_end.png"), str(WORK / "end.mp4"), max(5.0, vo["vo8"] + 1.0))

    clips = [WORK / "title.mp4", WORK / "install.mp4", WORK / "game.mp4", WORK / "end.mp4"]
    # Captions: short phrases, top-left over the sky for the game, default bottom for cards
    caps = []
    t = 0.0
    caps.append((t + 0.3, t + d_title - 0.3, "AI-written game HUD"))
    t += d_title
    caps.append((t + 0.3, t + d_install - 0.3, "Install in a minute"))
    t += d_install
    g = t
    caps.append((g + rel(mk["start"]) + 0.2, g + rel(mk["ask"]) - 0.1, "{\\an7}One request to the live model"))
    caps.append((g + rel(mk["ask"]), g + rel(mk["hud_done"]) + 0.4, "{\\an7}HUD streams in, live"))
    caps.append((g + rel(mk["hud_done"]) + 0.5, g + rel(mk["aim0"]) + 4.0, "{\\an7}Sliders and weapons from tools"))
    caps.append((g + rel(mk["fire0"]) - 0.2, g + rel(mk["fire0"]) + 4.2, "{\\an7}Fire calls the game's tool"))
    caps.append((g + rel(mk["fire0"]) + 4.4, g + rel(mk["fire0"]) + 8.0, "{\\an7}The enemy shoots back"))
    caps.append((g + rel(last_fire) + 0.3, g + game_len - 0.3, "{\\an7}Round won (demo round: enemy starts at 30 HP)"))
    t = g + game_len
    caps.append((t + 0.3, t + 4.0, "Conformance 59/59 + 12/12"))
    srt = []
    for i, (a, b, text) in enumerate(caps, 1):
        if b > a:
            srt.append(f"{i}\n{ts(a)} --> {ts(b)}\n{text}\n")
    (DUEL / "captions.srt").write_text("\n".join(srt), encoding="utf-8")
    vk.concat(str(WORK / "all.mp4"), [str(c) for c in clips])
    vk.caption(str(WORK / "all.mp4"), str(WORK / "captioned.mp4"), str(DUEL / "captions.srt"))
    # narration placement on the final timeline
    place = [("vo1", 0.4), ("vo2", d_title + 0.3)]
    for k in ("vo3", "vo4", "vo5", "vo6", "vo7"):
        place.append((k, d_title + d_install + starts[k]))
    place.append(("vo8", d_title + d_install + game_len + 0.4))
    total = d_title + d_install + game_len + old.dur(WORK / "end.mp4")
    for (a, sa), (b, sb) in zip(place, place[1:]):
        assert sa + vo[a] <= sb + 0.01, f"{a} overlaps {b}"
    final = ROOT / "dist" / "video" / "openui-godot-demo.mp4"
    vk.mux(str(WORK / "captioned.mp4"), str(final), [f"{VO_DIR / (k + '.mp3')}@{s:.2f}" for k, s in place])
    shutil.copy(take / "stream.txt", DUEL / "stream.txt")
    shutil.copy(take / "recording.json", DUEL / "stream_recording.json")
    shot = {"total_s": round(total, 1), "take": take.name, "timing": tm, "narration": [{"line": k, "start_s": round(s, 2), "dur_s": round(vo[k], 2), "text": dict(SCRIPT)[k]} for k, s in place],
            "game_clip": {"title_s": d_title, "install_s": d_install, "game_s": round(game_len, 1), "from_take_s": round(c0, 2)}}
    (DUEL / "shot_list.json").write_text(json.dumps(shot, indent=1), encoding="utf-8")
    print("wrote", final, f"{old.dur(final):.1f}s")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-capture", action="store_true")
    ap.add_argument("--takes", type=int, default=3)
    a = ap.parse_args()
    DUEL.mkdir(parents=True, exist_ok=True)
    if not a.skip_capture:
        capture(a.takes)
    build(a.takes)
