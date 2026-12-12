"""Shared helpers for the demo videos (1920x1080, 30 fps, H.264).

Cards are HTML rendered by headless Edge/Chrome so they match the docs site
(dark ground, green accent, Anton headings). Clips are image sequences that each
host captures from its own window/viewport, never a desktop recording.

    python tools/video/video_kit.py card out.png --kicker "[ Godot ]" --title "..." --sub "..."
    python tools/video/video_kit.py steps out.png --kicker "[ Install ]" --title "..." --step "Copy addons/openui" --step "..."
    python tools/video/video_kit.py clip frames_dir out.mp4 --fps 30            # PNG sequence -> clip (letterboxed to 1080p)
    python tools/video/video_kit.py still card.png out.mp4 --seconds 3          # card -> clip with fade
    python tools/video/video_kit.py caption in.mp4 out.mp4 --srt captions.srt   # burn captions (docs style)
    python tools/video/video_kit.py concat out.mp4 a.mp4 b.mp4 ...              # join clips (re-encoded, uniform)
    python tools/video/video_kit.py tts out.mp3 --text "..."                    # ElevenLabs voice-over line
    python tools/video/video_kit.py mux video.mp4 out.mp4 --vo a.mp3@0.5 --vo b.mp3@12.0  # lay voice lines at times (s)

Voice-over: ElevenLabs premade voice "Matilda" (female), model eleven_multilingual_v2. The key is read
from repo-root .env.local (ELEVENLABS_API_KEY) into this process only; it is never printed or written.

Needs ffmpeg on PATH and Microsoft Edge or Chrome (or set BROWSER).
"""
from __future__ import annotations

import argparse
import html
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

W, H, FPS = 1920, 1080, 30
GREEN = "#2fd29b"

_BROWSERS = [
    os.environ.get("BROWSER", ""),
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    "/usr/bin/google-chrome", "/usr/bin/chromium",
]

CSS = f"""
@import url('https://fonts.googleapis.com/css2?family=Anton&family=Inter:wght@400;600;700&family=JetBrains+Mono:wght@500&display=swap');
html,body{{margin:0;width:{W}px;height:{H}px;overflow:hidden;background:#060807;color:#e9efec;font-family:Inter,sans-serif}}
body{{position:relative;display:flex;flex-direction:column;justify-content:center;padding:0 160px;box-sizing:border-box;
 background:radial-gradient(55% 65% at 82% 8%,rgba(47,210,155,.22),transparent 70%),
 linear-gradient(#1a2220 1px,transparent 1px) 0 0/72px 72px,linear-gradient(90deg,#1a2220 1px,transparent 1px) 0 0/72px 72px,#060807}}
.k{{font:500 30px 'JetBrains Mono',monospace;color:{GREEN};margin-bottom:22px}}
h1{{font:400 118px/1.0 Anton,Impact,sans-serif;text-transform:uppercase;margin:0 0 28px;max-width:1500px}}
.s{{font-size:40px;color:#9aa8a2;max-width:1400px;line-height:1.35}}
ol{{list-style:none;padding:0;margin:18px 0 0;counter-reset:n}}
li{{counter-increment:n;display:flex;gap:28px;align-items:center;font-size:44px;margin:0 0 30px}}
li::before{{content:"0" counter(n);font:500 30px 'JetBrains Mono',monospace;color:{GREEN};border:2px solid {GREEN};border-radius:10px;padding:4px 14px}}
code{{font:500 38px 'JetBrains Mono',monospace;background:#0f2a20;color:{GREEN};border-radius:10px;padding:2px 14px}}
.logo{{position:absolute;left:160px;top:90px;display:flex;gap:18px;align-items:center;font:700 34px Inter}}
.logo b{{width:54px;height:54px;border-radius:14px;background:{GREEN};display:grid;place-items:center;color:#03140d;font:800 30px Inter}}
.foot{{position:absolute;left:160px;bottom:90px;font:500 28px 'JetBrains Mono',monospace;color:#6c7d76}}
"""


def _browser() -> str:
    for b in _BROWSERS:
        if b and Path(b).exists():
            return b
    sys.exit("No Edge/Chrome found; set BROWSER")


def _fmt(text: str) -> str:
    """Escape, then turn `code` spans into <code>."""
    import re
    parts = html.escape(text).split("`")
    out = []
    for i, p in enumerate(parts):
        out.append(f"<code>{p}</code>" if i % 2 else re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", p))
    return "".join(out)


def render_html(body: str, out: str) -> None:
    doc = f"<!DOCTYPE html><html><head><meta charset='utf-8'><style>{CSS}</style></head><body>{body}</body></html>"
    with tempfile.TemporaryDirectory() as td:
        page = Path(td) / "card.html"
        page.write_text(doc, encoding="utf-8")
        subprocess.run([_browser(), "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        f"--window-size={W},{H}", "--virtual-time-budget=3000",
                        f"--screenshot={Path(out).resolve()}", page.resolve().as_uri()],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def card(out: str, kicker: str, title: str, sub: str = "", foot: str = "") -> None:
    body = ("<div class='logo'><b>M</b>OpenUI connector</div>"
            f"<div class='k'>{_fmt(kicker)}</div><h1>{_fmt(title)}</h1>"
            + (f"<div class='s'>{_fmt(sub)}</div>" if sub else "")
            + (f"<div class='foot'>{_fmt(foot)}</div>" if foot else ""))
    render_html(body, out)


def steps(out: str, kicker: str, title: str, items: list[str], foot: str = "") -> None:
    lis = "".join(f"<li><span>{_fmt(s)}</span></li>" for s in items)
    body = ("<div class='logo'><b>M</b>OpenUI connector</div>"
            f"<div class='k'>{_fmt(kicker)}</div><h1 style='font-size:96px'>{_fmt(title)}</h1><ol>{lis}</ol>"
            + (f"<div class='foot'>{_fmt(foot)}</div>" if foot else ""))
    render_html(body, out)


def _ff(*args: str) -> None:
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *args], check=True)


ENC = ["-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p", "-r", str(FPS)]
FIT = f"scale={W}:{H}:force_original_aspect_ratio=decrease,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:color=#060807,setsar=1"


def clip(frames_dir: str, out: str, fps: int = FPS, pattern: str = "%05d.png") -> None:
    _ff("-framerate", str(fps), "-i", str(Path(frames_dir) / pattern), "-vf", FIT, *ENC, "-an", out)


def still(img: str, out: str, seconds: float = 3.0) -> None:
    fade = f"fade=t=in:st=0:d=0.4,fade=t=out:st={max(seconds - 0.4, 0)}:d=0.4"
    _ff("-loop", "1", "-t", str(seconds), "-i", img, "-vf", f"{FIT},{fade}", *ENC, "-an", out)


def caption(inp: str, out: str, srt: str) -> None:
    # BorderStyle=3 = opaque box drawn in OutlineColour (BorderStyle=4 is ignored by some libass builds).
    style = ("FontName=Inter,FontSize=13,PrimaryColour=&H00ECEFE9,OutlineColour=&H40070806,"
             "BackColour=&H40070806,BorderStyle=3,Outline=6,Shadow=0,MarginV=36,MarginL=40,MarginR=40,Alignment=2")
    srt_path = Path(srt).resolve().as_posix().replace(":", r"\:")
    _ff("-i", inp, "-vf", f"subtitles='{srt_path}':force_style='{style}'", *ENC, "-an", out)


def concat(out: str, clips: list[str]) -> None:
    with tempfile.TemporaryDirectory() as td:
        lst = Path(td) / "list.txt"
        lst.write_text("".join(f"file '{Path(c).resolve().as_posix()}'\n" for c in clips), encoding="utf-8")
        _ff("-f", "concat", "-safe", "0", "-i", str(lst), "-vf", FIT, *ENC, "-an", out)


VOICE_ID = "XrExE9yKIg1WjnnlVkGX"   # Matilda (premade; library voices need a paid plan)
TTS_MODEL = "eleven_multilingual_v2"


def _env_key(name: str) -> str:
    env = Path(__file__).resolve().parents[2] / ".env.local"
    for line in env.read_text(encoding="utf-8").splitlines():
        if line.startswith(name + "="):
            return line.split("=", 1)[1].strip().strip('"')
    sys.exit(f"{name} not set in .env.local")


def tts(out: str, text: str, voice: str = VOICE_ID) -> float:
    """Synthesize one narration line; returns its duration in seconds. Cached by text+voice."""
    import hashlib, json, urllib.request
    cache = Path(out).with_suffix(".txt")
    tag = hashlib.sha256(f"{voice}|{TTS_MODEL}|{text}".encode()).hexdigest()
    if not (Path(out).exists() and cache.exists() and cache.read_text(encoding="utf-8").startswith(tag)):
        if os.environ.get("OUI_TTS_OFFLINE") == "1":
            sys.exit(f"tts cache miss for {out} with OUI_TTS_OFFLINE=1 (would spend ElevenLabs credits)")
        req = urllib.request.Request(
            f"https://api.elevenlabs.io/v1/text-to-speech/{voice}?output_format=mp3_44100_128",
            data=json.dumps({"text": text, "model_id": TTS_MODEL,
                             "voice_settings": {"stability": 0.5, "similarity_boost": 0.75, "style": 0.15}}).encode(),
            headers={"xi-api-key": _env_key("ELEVENLABS_API_KEY"), "Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=120) as r:
            Path(out).write_bytes(r.read())
        cache.write_text(tag + "\n" + text, encoding="utf-8")
    d = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", out],
                       capture_output=True, text=True, check=True).stdout.strip()
    return float(d)


def mux(video: str, out: str, lines: list[str]) -> None:
    """lines: ["file.mp3@start_seconds", ...]. Mixes voice lines onto the (silent) video, loudness-normalised."""
    args, parts = ["-i", video], []
    for i, spec in enumerate(lines):
        f, at = spec.rsplit("@", 1)
        args += ["-i", f]
        ms = int(float(at) * 1000)
        parts.append(f"[{i + 1}:a]adelay={ms}|{ms}[a{i}]")
    mix = "".join(f"[a{i}]" for i in range(len(lines)))
    flt = ";".join(parts) + f";{mix}amix=inputs={len(lines)}:normalize=0,loudnorm=I=-16:TP=-1.5:LRA=11,apad[aout]"  # apad: audio never ends before the video
    _ff(*args, "-filter_complex", flt, "-map", "0:v", "-map", "[aout]", "-c:v", "copy",
        "-c:a", "aac", "-b:a", "160k", "-shortest", out)


def main() -> None:
    if not shutil.which("ffmpeg"):
        sys.exit("ffmpeg not found on PATH")
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("card"); c.add_argument("out"); c.add_argument("--kicker", default=""); c.add_argument("--title", required=True); c.add_argument("--sub", default=""); c.add_argument("--foot", default="")
    s = sub.add_parser("steps"); s.add_argument("out"); s.add_argument("--kicker", default=""); s.add_argument("--title", required=True); s.add_argument("--step", action="append", default=[]); s.add_argument("--foot", default="")
    k = sub.add_parser("clip"); k.add_argument("frames"); k.add_argument("out"); k.add_argument("--fps", type=int, default=FPS); k.add_argument("--pattern", default="%05d.png")
    t = sub.add_parser("still"); t.add_argument("img"); t.add_argument("out"); t.add_argument("--seconds", type=float, default=3.0)
    p = sub.add_parser("caption"); p.add_argument("inp"); p.add_argument("out"); p.add_argument("--srt", required=True)
    j = sub.add_parser("concat"); j.add_argument("out"); j.add_argument("clips", nargs="+")
    v = sub.add_parser("tts"); v.add_argument("out"); v.add_argument("--text", required=True); v.add_argument("--voice", default=VOICE_ID)
    m = sub.add_parser("mux"); m.add_argument("video"); m.add_argument("out"); m.add_argument("--vo", action="append", default=[])
    a = ap.parse_args()
    if a.cmd == "card": card(a.out, a.kicker, a.title, a.sub, a.foot)
    elif a.cmd == "steps": steps(a.out, a.kicker, a.title, a.step, a.foot)
    elif a.cmd == "clip": clip(a.frames, a.out, a.fps, a.pattern)
    elif a.cmd == "still": still(a.img, a.out, a.seconds)
    elif a.cmd == "caption": caption(a.inp, a.out, a.srt)
    elif a.cmd == "concat": concat(a.out, a.clips)
    elif a.cmd == "tts": print("%.2f" % tts(a.out, a.text, a.voice))
    elif a.cmd == "mux": mux(a.video, a.out, a.vo)


if __name__ == "__main__":
    main()
