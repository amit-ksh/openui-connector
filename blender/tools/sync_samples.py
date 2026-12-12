#!/usr/bin/env python3
"""Fills openui_blender/samples/ so the Blender host plays the same recordings as Godot.

  * copies the programs both hosts share from godot/addons/openui/samples (and their
    .stream.json recordings; a missing recording is generated),
  * generates the .stream.json of the Blender-specific programs (already in samples/).

    python blender/tools/sync_samples.py [--check]

--check exits 1 when the samples differ from what would be written.
"""
import importlib.util
import pathlib
import sys

REPO = pathlib.Path(__file__).resolve().parents[2]
GODOT = REPO / "godot/addons/openui/samples"
OUT = REPO / "blender/openui_blender/samples"
SHARED = ["dashboard", "shop", "tuning_panel"]
OWN = ["object_tuning", "object_tuning_reset", "modifier_lab"]

spec = importlib.util.spec_from_file_location("make_stream", REPO / "tools/make_stream.py")
make_stream = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make_stream)


def stream_text(src: str) -> str:
    import json
    return "[\n" + ",\n".join(json.dumps(e, ensure_ascii=False) for e in make_stream.make(src)) + "\n]\n"


def read(p: pathlib.Path) -> str:
    return p.read_text(encoding="utf-8").replace("\r\n", "\n")


def main() -> int:
    want: dict[pathlib.Path, str] = {}
    for n in SHARED:
        src = read(GODOT / (n + ".oui"))
        want[OUT / (n + ".oui")] = src
        rec = GODOT / (n + ".stream.json")
        want[OUT / (n + ".stream.json")] = read(rec) if rec.exists() else stream_text(src)
    for n in OWN:
        want[OUT / (n + ".stream.json")] = stream_text(read(OUT / (n + ".oui")))
    bad = 0
    for p, text in want.items():
        if p.exists() and read(p) == text:
            continue
        bad += 1
        if "--check" in sys.argv:
            print("out of date:", p.name)
        else:
            p.write_text(text, encoding="utf-8", newline="\n")
            print("wrote", p.name)
    return 1 if (bad and "--check" in sys.argv) else 0


if __name__ == "__main__":
    sys.exit(main())
