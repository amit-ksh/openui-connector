"""ECMAScript value semantics required by OpenUI Lang (language.md 3.1).

Every number-to-string, comparison and truthiness check in the core goes
through this module. Values are JSON-like: ``None`` (null), ``bool``,
``float`` (``int`` is tolerated and treated as a number), ``str``, ``list``
and ``dict``. ``bool`` is a subclass of ``int`` in Python, so every numeric
check guards ``isinstance(x, bool)`` first.
"""
from __future__ import annotations

import math
import re
from decimal import Decimal
from typing import Any

_JS_WS = " \t\n\r\u000b\u000c ﻿                　"

_DECIMAL_RE = re.compile(r"^[+-]?(?:\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)$", re.ASCII)
_HEX_RE = re.compile(r"^0[xX][0-9a-fA-F]+$")
_BIN_RE = re.compile(r"^0[bB][01]+$")
_OCT_RE = re.compile(r"^0[oO][0-7]+$")
_PARSE_FLOAT_RE = re.compile(
    r"^[+-]?(?:Infinity|\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)", re.ASCII)

NAN = float("nan")
INF = float("inf")


def is_number(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def is_string(v: Any) -> bool:
    return isinstance(v, str)


def js_trim(s: str) -> str:
    a = 0
    b = len(s)
    while a < b and s[a] in _JS_WS:
        a += 1
    while b > a and s[b - 1] in _JS_WS:
        b -= 1
    return s[a:b]


def _to_float(t: str) -> float:
    try:
        return float(t)
    except (ValueError, OverflowError):
        return NAN


def string_to_number(s: str) -> float:
    """ECMA-262 StringToNumber. Returns NaN when the text is not numeric."""
    t = js_trim(s)
    if t == "":
        return 0.0
    if t in ("Infinity", "+Infinity"):
        return INF
    if t == "-Infinity":
        return -INF
    if _DECIMAL_RE.match(t):
        return _to_float(t)
    if _HEX_RE.match(t):
        return float(int(t[2:], 16))
    if _BIN_RE.match(t):
        return float(int(t[2:], 2))
    if _OCT_RE.match(t):
        return float(int(t[2:], 8))
    return NAN


def js_number(v: Any) -> float:
    """Number(v) with NaN kept."""
    if isinstance(v, bool):
        return 1.0 if v else 0.0
    if isinstance(v, (int, float)):
        return float(v)
    if isinstance(v, str):
        return string_to_number(v)
    if v is None:
        return 0.0
    if isinstance(v, list):
        return string_to_number(to_js_string(v))
    return NAN


def to_number(v: Any) -> float:
    """OpenUI toNumber: number, numeric string or 0, true is 1, else 0. Never NaN."""
    if isinstance(v, bool):
        return 1.0 if v else 0.0
    if isinstance(v, (int, float)):
        return float(v)
    if isinstance(v, str):
        n = string_to_number(v)
        return 0.0 if math.isnan(n) else n
    return 0.0


def parse_float(s: str) -> float:
    """JavaScript parseFloat: the longest numeric prefix, else NaN."""
    t = js_trim(s)
    m = _PARSE_FLOAT_RE.match(t)
    if m is None:
        return NAN
    txt = m.group(0)
    if txt.endswith("Infinity"):
        return -INF if txt.startswith("-") else INF
    return _to_float(txt)


def truthy(v: Any) -> bool:
    """JavaScript ToBoolean."""
    if v is None:
        return False
    if isinstance(v, bool):
        return v
    if isinstance(v, (int, float)):
        f = float(v)
        return not (f == 0.0 or math.isnan(f))
    if isinstance(v, str):
        return v != ""
    return True


def number_to_string(x: float) -> str:
    """ECMA-262 Number::toString(10)."""
    x = float(x)
    if math.isnan(x):
        return "NaN"
    if x == 0.0:
        return "0"
    if math.isinf(x):
        return "Infinity" if x > 0 else "-Infinity"
    neg = x < 0
    t = Decimal(repr(abs(x))).as_tuple()
    digits = "".join(str(d) for d in t.digits)
    exp = int(t.exponent)  # value = 0.digits... no: digits * 10**exp
    n = len(digits) + exp  # position of the decimal point (ECMA "n")
    digits = digits.lstrip("0") or "0"
    digits = digits.rstrip("0") or "0"
    k = len(digits)
    if k <= n <= 21:
        out = digits + "0" * (n - k)
    elif 0 < n <= 21:
        out = digits[:n] + "." + digits[n:]
    elif -6 < n <= 0:
        out = "0." + "0" * (-n) + digits
    else:
        e = n - 1
        es = ("+" if e >= 0 else "-") + str(abs(e))
        out = digits + "e" + es if k == 1 else digits[0] + "." + digits[1:] + "e" + es
    return "-" + out if neg else out


def to_js_string(v: Any) -> str:
    """String(v) for OpenUI values."""
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return number_to_string(float(v))
    if isinstance(v, str):
        return v
    if isinstance(v, list):
        return ",".join("" if i is None else to_js_string(i) for i in v)
    if isinstance(v, dict):
        return "[object Object]"
    return str(v)


def strict_equals(a: Any, b: Any) -> bool:
    """JavaScript === for OpenUI values: identity for containers."""
    if is_number(a) and is_number(b):
        return float(a) == float(b)
    if isinstance(a, str) and isinstance(b, str):
        return a == b
    if a is None or b is None:
        return a is b
    if isinstance(a, bool) or isinstance(b, bool):
        return isinstance(a, bool) and isinstance(b, bool) and a == b
    return a is b


def _is_object_like(v: Any) -> bool:
    return isinstance(v, (list, dict))


def loose_equals(a: Any, b: Any) -> bool:
    """ECMA-262 IsLooselyEqual for OpenUI values (no undefined)."""
    if a is None or b is None:
        return a is None and b is None
    na, nb = is_number(a), is_number(b)
    sa, sb = isinstance(a, str), isinstance(b, str)
    ba, bb = isinstance(a, bool), isinstance(b, bool)
    if (na and nb) or (sa and sb) or (ba and bb) or (_is_object_like(a) and _is_object_like(b)):
        return strict_equals(a, b)
    if na and sb:
        return float(a) == string_to_number(b)
    if sa and nb:
        return string_to_number(a) == float(b)
    if ba:
        return loose_equals(1.0 if a else 0.0, b)
    if bb:
        return loose_equals(a, 1.0 if b else 0.0)
    if (na or sa) and _is_object_like(b):
        return loose_equals(a, to_js_string(b))
    if _is_object_like(a) and (nb or sb):
        return loose_equals(to_js_string(a), b)
    return False


def math_round(x: float) -> float:
    """JavaScript Math.round: halves round towards +Infinity."""
    x = float(x)
    if math.isnan(x) or math.isinf(x):
        return x
    r = math.floor(x)
    if x - r >= 0.5:
        r += 1
    return float(r)


# Collation (approximation of ICU root locale, as localeCompare uses)

_FOLD_FROM = "àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňòóôõöøōŏőŕŗřśŝşšţťŧùúûüũūŭůűųŵýÿŷźżžÀÁÂÃÄÅĀĂĄÇĆĈĊČĎĐÈÉÊËĒĔĖĘĚĜĞĠĢĤĦÌÍÎÏĨĪĬĮİĴĶĹĻĽĿŁÑŃŅŇÒÓÔÕÖØŌŎŐŔŖŘŚŜŞŠŢŤŦÙÚÛÜŨŪŬŮŰŲŴÝŸŶŹŻŽ"
_FOLD_TO = "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnooooooooorrrsssstttuuuuuuuuuuwyyyzzzAAAAAAAAACCCCCDDEEEEEEEEEGGGGHHIIIIIIIIIJKLLLLLNNNNOOOOOOOOORRRSSSSTTTUUUUUUUUUUWYYYZZZ"
_FOLD_MAP = dict(zip(_FOLD_FROM, _FOLD_TO))


def _fold(c: str) -> str:
    return _FOLD_MAP.get(c, c)


def _lower1(c: str) -> str:
    low = c.lower()
    return low if len(low) == 1 else c


def _primary_weight(c: str) -> tuple[int, str]:
    base = _lower1(_fold(c))
    code = ord(base)
    cls = 0
    if 48 <= code <= 57:
        cls = 1
    elif 97 <= code <= 122 or code > 127:
        cls = 2
    return (cls, base)


def locale_compare(a: str, b: str) -> int:
    """Approximates String.prototype.localeCompare with no arguments (ICU root)."""
    n = min(len(a), len(b))
    for i in range(n):
        wa = _primary_weight(a[i])
        wb = _primary_weight(b[i])
        if wa[0] != wb[0]:
            return -1 if wa[0] < wb[0] else 1
        if wa[1] != wb[1]:
            return -1 if wa[1] < wb[1] else 1
    if len(a) != len(b):
        return -1 if len(a) < len(b) else 1
    for i in range(n):
        fa = _fold(a[i]) == a[i]
        fb = _fold(b[i]) == b[i]
        if fa != fb:
            return -1 if fa else 1
    for i in range(n):
        la = a[i] == _lower1(a[i])
        lb = b[i] == _lower1(b[i])
        if la != lb:
            return -1 if la else 1
    if a == b:
        return 0
    return -1 if a < b else 1
