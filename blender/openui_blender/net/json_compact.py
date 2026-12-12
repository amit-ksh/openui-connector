"""Compact JSON text like JavaScript's JSON.stringify: no spaces, whole numbers
without ".0", NaN and infinities as null."""
from __future__ import annotations

import json
import math
from typing import Any

from ..core import ecma


def stringify(v: Any) -> str:
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        f = float(v)
        if math.isnan(f) or math.isinf(f):
            return "null"
        return ecma.number_to_string(f)
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, (list, tuple)):
        return "[" + ",".join(stringify(x) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ",".join(json.dumps(str(k), ensure_ascii=False) + ":" + stringify(x) for k, x in v.items()) + "}"
    return "null"
