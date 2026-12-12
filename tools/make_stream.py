#!/usr/bin/env python3
"""Turn an OpenUI Lang program into a recorded stream the offline replay client plays.

    python tools/make_stream.py godot/demo/shop/shop.oui godot/demo/shop/shop.stream.json

Output is [{"t": ms, "text": "..."}]: 2-8 character pieces, 15-40 ms apart, like a model
streaming tokens. A fixed seed keeps the file reproducible.
"""
import json
import random
import sys


def make(text: str, seed: int = 7) -> list:
    rng = random.Random(seed)
    events, t, pos = [], 0, 0
    while pos < len(text):
        n = rng.randint(2, 8)
        events.append({"t": t, "text": text[pos:pos + n]})
        pos += n
        t += rng.randint(15, 40)
    return events


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], encoding="utf-8", newline="") as f:
        src = f.read().replace("\r\n", "\n")
    with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as f:
        f.write("[\n" + ",\n".join(json.dumps(e, ensure_ascii=False) for e in make(src)) + "\n]\n")
