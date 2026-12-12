"""Shared helpers for the test runners (path setup, argument parsing)."""
from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BLENDER_DIR = os.path.dirname(HERE)
REPO = os.path.dirname(BLENDER_DIR)
if BLENDER_DIR not in sys.path:
    sys.path.insert(0, BLENDER_DIR)


def user_args() -> list[str]:
    """Arguments for the runner: everything after `--` when run inside Blender."""
    argv = sys.argv[1:]
    if "--" in argv:
        return argv[argv.index("--") + 1:]
    # `blender -b --python x.py` puts blender's own flags in argv without `--`.
    if sys.argv and "blender" in os.path.basename(sys.argv[0]).lower():
        return []
    return argv


def finish(ok: bool) -> None:
    sys.stdout.flush()
    sys.exit(0 if ok else 1)
