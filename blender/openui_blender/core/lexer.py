"""Tokenizer for OpenUI Lang (language.md 1.3). Lexing never fails."""
from __future__ import annotations

import re
from enum import IntEnum
from typing import Any

from . import ecma


class T(IntEnum):
    NEWLINE = 0
    LPAREN = 1
    RPAREN = 2
    LBRACK = 3
    RBRACK = 4
    LBRACE = 5
    RBRACE = 6
    COMMA = 7
    COLON = 8
    EQUALS = 9
    K_TRUE = 10
    K_FALSE = 11
    K_NULL = 12
    EOF = 13
    STR = 14
    NUM = 15
    IDENT = 16
    TYPE = 17
    STATEVAR = 18
    DOT = 19
    PLUS = 20
    MINUS = 21
    STAR = 22
    SLASH = 23
    PERCENT = 24
    EQEQ = 25
    NOTEQ = 26
    GT = 27
    LT = 28
    GTE = 29
    LTE = 30
    AND = 31
    OR = 32
    NOT = 33
    QUESTION = 34
    BUILTIN = 35


_AFTER_VALUE = frozenset({T.NUM, T.STR, T.IDENT, T.TYPE, T.RPAREN, T.RBRACK, T.K_TRUE,
                          T.K_FALSE, T.K_NULL, T.STATEVAR, T.BUILTIN})
_SIMPLE = {
    "\n": T.NEWLINE, "(": T.LPAREN, ")": T.RPAREN, "[": T.LBRACK, "]": T.RBRACK,
    "{": T.LBRACE, "}": T.RBRACE, ",": T.COMMA, ":": T.COLON, ".": T.DOT,
    "?": T.QUESTION, "+": T.PLUS, "*": T.STAR, "%": T.PERCENT,
}
_HEX4 = re.compile(r"^[0-9a-fA-F]{4}$")


def _is_digit(c: str) -> bool:
    return "0" <= c <= "9"


def _is_alpha(c: str) -> bool:
    return ("a" <= c <= "z") or ("A" <= c <= "Z") or c == "_"


def _is_alnum(c: str) -> bool:
    return _is_alpha(c) or _is_digit(c)


def _tok(t: T, start: int, v: Any = None) -> dict:
    return {"t": t, "v": v, "start": start}


def tokenize(src: str) -> list[dict]:
    tokens: list[dict] = []
    i = 0
    n = len(src)
    while i < n:
        while i < n and src[i] in " \t\r":
            i += 1
        if i >= n:
            break
        c = src[i]
        nx = src[i + 1] if i + 1 < n else ""
        s = i
        if c in _SIMPLE:
            tokens.append(_tok(_SIMPLE[c], s))
            i += 1
            continue
        if c == "=":
            if nx == "=":
                tokens.append(_tok(T.EQEQ, s))
                i += 2
            else:
                tokens.append(_tok(T.EQUALS, s))
                i += 1
            continue
        if c == "!":
            if nx == "=":
                tokens.append(_tok(T.NOTEQ, s))
                i += 2
            else:
                tokens.append(_tok(T.NOT, s))
                i += 1
            continue
        if c == ">":
            if nx == "=":
                tokens.append(_tok(T.GTE, s))
                i += 2
            else:
                tokens.append(_tok(T.GT, s))
                i += 1
            continue
        if c == "<":
            if nx == "=":
                tokens.append(_tok(T.LTE, s))
                i += 2
            else:
                tokens.append(_tok(T.LT, s))
                i += 1
            continue
        if c == "&":
            tokens.append(_tok(T.AND, s))
            i += 2 if nx == "&" else 1
            continue
        if c == "|":
            tokens.append(_tok(T.OR, s))
            i += 2 if nx == "|" else 1
            continue
        if c == "#":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c == "/":
            if nx == "/":
                while i < n and src[i] != "\n":
                    i += 1
            else:
                tokens.append(_tok(T.SLASH, s))
                i += 1
            continue
        if c == '"':
            i = _lex_double_string(src, i, tokens)
            continue
        if c == "'":
            i = _lex_single_string(src, i, tokens)
            continue
        if c == "-":
            prev_t = tokens[-1]["t"] if tokens else -1
            if prev_t in _AFTER_VALUE or not (nx != "" and _is_digit(nx)):
                tokens.append(_tok(T.MINUS, s))
                i += 1
                continue
        if _is_digit(c) or (c == "-" and nx != "" and _is_digit(nx)):
            if c == "-":
                i += 1
            while i < n and _is_digit(src[i]):
                i += 1
            if i < n and src[i] == "." and i + 1 < n and _is_digit(src[i + 1]):
                i += 1
                while i < n and _is_digit(src[i]):
                    i += 1
            if i < n and src[i] in "eE":
                i += 1
                if i < n and src[i] in "+-":
                    i += 1
                while i < n and _is_digit(src[i]):
                    i += 1
            tokens.append(_tok(T.NUM, s, ecma.string_to_number(src[s:i])))
            continue
        if c == "$" and nx != "" and _is_alpha(nx):
            i += 1
            while i < n and _is_alnum(src[i]):
                i += 1
            tokens.append(_tok(T.STATEVAR, s, src[s:i]))
            continue
        if _is_alpha(c):
            while i < n and _is_alnum(src[i]):
                i += 1
            word = src[s:i]
            if word == "true":
                tokens.append(_tok(T.K_TRUE, s))
            elif word == "false":
                tokens.append(_tok(T.K_FALSE, s))
            elif word == "null":
                tokens.append(_tok(T.K_NULL, s))
            else:
                kind = T.TYPE if "A" <= c <= "Z" else T.IDENT
                tokens.append(_tok(kind, s, word))
            continue
        if c == "@" and nx != "" and _is_alpha(nx):
            i += 1
            ns = i
            while i < n and _is_alnum(src[i]):
                i += 1
            tokens.append(_tok(T.BUILTIN, s, src[ns:i]))
            continue
        i += 1  # skip any other character
    tokens.append(_tok(T.EOF, n))
    return tokens


def _lex_double_string(src: str, i: int, tokens: list) -> int:
    start = i
    n = len(src)
    i += 1
    closed = False
    while i < n:
        c = src[i]
        if c == "\\":
            i += 2
        elif c == '"':
            i += 1
            closed = True
            break
        else:
            i += 1
    if i > n:
        i = n
    raw = src[start:i]
    candidate = raw if closed else raw + '"'
    decoded = json_string_decode(candidate)
    if decoded is None:
        stripped = raw
        if stripped.startswith('"'):
            stripped = stripped[1:]
        if stripped.endswith('"'):
            stripped = stripped[:-1]
        decoded = stripped
    tokens.append(_tok(T.STR, start, decoded))
    return i


def _lex_single_string(src: str, i: int, tokens: list) -> int:
    start = i
    n = len(src)
    i += 1
    out: list[str] = []
    while i < n:
        ch = src[i]
        if ch == "\\":
            i += 1
            if i < n:
                esc = src[i]
                if esc == "n":
                    out.append("\n")
                elif esc == "t":
                    out.append("\t")
                else:
                    out.append(esc)
                i += 1
        elif ch == "'":
            i += 1
            break
        else:
            out.append(ch)
            i += 1
    tokens.append(_tok(T.STR, start, "".join(out)))
    return i


_ESC = {'"': '"', "\\": "\\", "/": "/", "b": "\b", "f": "\f", "n": "\n", "r": "\r", "t": "\t"}


def json_string_decode(lit: str) -> str | None:
    """Strict JSON string literal decoding (like JSON.parse on a quoted string)."""
    n = len(lit)
    if n < 2 or lit[0] != '"' or lit[n - 1] != '"':
        return None
    out: list[str] = []
    i = 1
    while i < n - 1:
        ch = lit[i]
        c = ord(ch)
        if c == 34 or c < 32:
            return None
        if c != 92:
            out.append(ch)
            i += 1
            continue
        if i + 1 >= n - 1:
            return None
        e = lit[i + 1]
        if e in _ESC:
            out.append(_ESC[e])
        elif e == "u":
            if i + 6 > n - 1:
                return None
            hx = lit[i + 2:i + 6]
            if not _HEX4.match(hx):
                return None
            code = int(hx, 16)
            if 0xD800 <= code <= 0xDBFF and i + 12 <= n - 1 and lit[i + 6:i + 8] == "\\u":
                hx2 = lit[i + 8:i + 12]
                if _HEX4.match(hx2):
                    low = int(hx2, 16)
                    if 0xDC00 <= low <= 0xDFFF:
                        out.append(chr(0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)))
                        i += 12
                        continue
            out.append(chr(code))
            i += 6
            continue
        else:
            return None
        i += 2
    return "".join(out)
