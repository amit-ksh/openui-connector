"""Input validation rules (language.md 5.4)."""
from __future__ import annotations

import math
import re
from typing import Any

from . import ecma

_EMAIL_RE = re.compile(r"^[^\s@]+@[^\s@]+\.[^\s@]+$", re.ASCII)
_SCHEME_RE = re.compile(r"^([A-Za-z][A-Za-z0-9+.\-]*):(.*)$", re.ASCII | re.DOTALL)
_SPECIAL_SCHEMES = ("http", "https", "ftp", "ws", "wss")


def parse_structured(rules: Any) -> list:
    """{required: true, minLength: 3} -> [{type, arg?}]"""
    out: list = []
    if not isinstance(rules, dict):
        return out
    for key, v in rules.items():
        if v is None or v is False:
            continue
        if v is True:
            out.append({"type": key})
        else:
            out.append({"type": key, "arg": v})
    return out


def is_empty_value(v: Any) -> bool:
    if v is None:
        return True
    if isinstance(v, str):
        return v == ""
    if isinstance(v, list):
        return len(v) == 0
    if isinstance(v, dict):
        if "value" in v:
            return is_empty_value(v["value"])
        return len(v) == 0
    return False


def _is_url(s: str) -> bool:
    m = _SCHEME_RE.search(ecma.js_trim(s))
    if m is None:
        return False
    scheme = m.group(1).lower()
    rest = m.group(2)
    if scheme in _SPECIAL_SCHEMES:
        host = rest.lstrip("/\\")
        for sep in ("/", "?", "#", "\\"):
            at = host.find(sep)
            if at >= 0:
                host = host[:at]
        at_sign = host.rfind("@")
        if at_sign >= 0:
            host = host[at_sign + 1:]
        return host != "" and " " not in host
    return True


def validate(value: Any, rules: list) -> str:
    """Returns an error message, or "" when the value passes every rule."""
    for rule in rules:
        err = _check(rule["type"], value, rule.get("arg"))
        if err != "":
            return err
    return ""


def _utf16_len(s: str) -> int:
    return len(s.encode("utf-16-le", "surrogatepass")) // 2


def _check(rtype: str, value: Any, arg: Any) -> str:
    if rtype == "required":
        if is_empty_value(value):
            return "This field is required"
        if isinstance(value, dict) and value:
            all_bool = True
            any_true = False
            for v in value.values():
                if not isinstance(v, bool):
                    all_bool = False
                elif v:
                    any_true = True
            if all_bool and not any_true:
                return "At least one option is required"
        return ""
    if rtype == "email":
        if is_empty_value(value):
            return ""
        if not isinstance(value, str) or _EMAIL_RE.search(value) is None:
            return "Please enter a valid email"
        return ""
    if rtype == "url":
        if is_empty_value(value):
            return ""
        if not isinstance(value, str) or not _is_url(value):
            return "Please enter a valid URL"
        return ""
    if rtype == "numeric":
        if is_empty_value(value):
            return ""
        if ecma.is_number(value) and not math.isnan(float(value)):
            return ""
        if isinstance(value, str) and not math.isnan(ecma.parse_float(value)) and value.strip(" \t\n\r\u000b\u000c") != "":
            return ""
        return "Must be a number"
    if rtype in ("min", "max"):
        if is_empty_value(value):
            return ""
        n = float(value) if ecma.is_number(value) else ecma.parse_float(ecma.to_js_string(value))
        if math.isnan(n):
            return ""
        lim = ecma.js_number(arg)
        if rtype == "min":
            return "" if n >= lim else "Must be at least %s" % ecma.number_to_string(lim)
        return "" if n <= lim else "Must be no more than %s" % ecma.number_to_string(lim)
    if rtype in ("minLength", "maxLength"):
        if is_empty_value(value) or not isinstance(value, str):
            return ""
        lim = ecma.js_number(arg)
        n = _utf16_len(value)  # JS string length counts UTF-16 code units
        if rtype == "minLength":
            return "" if n >= lim else "Must be at least %s characters" % ecma.number_to_string(lim)
        return "" if n <= lim else "Must be no more than %s characters" % ecma.number_to_string(lim)
    if rtype == "pattern":
        if is_empty_value(value) or not isinstance(value, str) or not isinstance(arg, str):
            return ""
        try:
            rx = re.compile(arg, re.ASCII)
        except re.error:
            return ""
        return "" if rx.search(value) is not None else "Invalid format"
    return ""
