"""JSON helpers: numbers always decode to float, like the rest of the core."""
from __future__ import annotations

import json
from typing import Any


def loads(text: str) -> Any:
    return json.loads(text, parse_int=float)


def load_file(path: str) -> Any:
    with open(path, "r", encoding="utf-8") as f:
        return loads(f.read())
