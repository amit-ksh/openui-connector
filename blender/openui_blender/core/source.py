"""Source preparation (language.md 1.2), implicit closing (4) and the
statement splitter (1.4)."""
from __future__ import annotations

import re

from . import ecma
from .lexer import T

_STMT_START_RE = re.compile(r"^\s*\$?[A-Za-z_]\w*\s*=(?!=)", re.ASCII)
_FENCE_RE = re.compile(r"^[ \t]*```[ \t]*([\w.+-]*)[ \t]*(.*?)[ \t]*\r?$", re.ASCII)
_TAG_EQ_RE = re.compile(r"^=(?!=)")
_LEAD_COMMENTS_RE = re.compile(r"^(\s*(//|#)[^\n]*\n)+", re.ASCII)


def starts_statement(line: str) -> bool:
    return _STMT_START_RE.search(line) is not None


def _opener_code(tag: str, rest: str) -> str | None:
    if starts_statement(rest):
        return rest
    if tag != "" and _TAG_EQ_RE.search(rest) is not None:
        return tag + " " + rest
    return None


def _scan_code(line: str, state: dict) -> None:
    i = 0
    n = len(line)
    while i < n:
        c = line[i]
        if state["open"]:
            if c == "\\":
                i += 1
            elif c == '"':
                state["open"] = False
        elif c == '"':
            state["open"] = True
        elif c in "([{":
            state["depth"] += 1
        elif c in ")]}" and state["depth"] > 0:
            state["depth"] -= 1
        i += 1


def _starts_program(block: str) -> bool:
    stripped = _LEAD_COMMENTS_RE.sub("", block, count=1)
    return starts_statement(stripped)


def _strip_edges(s: str) -> str:
    return s.strip(" \t\n\r\u000b\u000c")


def strip_fences(input_text: str) -> str:
    """Extract the program from markdown code fences, or return the input."""
    if "```" not in input_text:
        return input_text
    blocks: list[str] = []
    outside: list[str] = []
    body: list[str] | None = None
    script = False
    scan = {"open": False, "depth": 0}
    for line in input_text.split("\n"):
        fence = None if scan["open"] else _FENCE_RE.search(line)
        if fence is None:
            if script:
                continue
            if body is not None:
                body.append(line)
            else:
                outside.append(line)
            if scan["open"] or scan["depth"] > 0 or body is not None or starts_statement(line):
                _scan_code(line, scan)
            continue
        scan["depth"] = 0
        tag = fence.group(1)
        rest = fence.group(2)
        if body is not None:
            if not script:
                blocks.append("\n".join(body))
            body = None
            script = False
            continue
        if "```" in rest:
            continue
        code = _opener_code(tag, rest)
        script = tag.lower() == "openui-js"
        body = [] if code is None else [code]
    if body is not None and not script:
        blocks.append("\n".join(body))
    for b in blocks:
        if _starts_program(b):
            return "\n".join(blocks)
    unfenced = any(starts_statement(l) for l in outside)
    all_empty = all(_strip_edges(b) == "" for b in blocks)
    return "\n".join(outside) if (unfenced or all_empty) else "\n".join(blocks)


def strip_comments(input_text: str) -> str:
    """Strip // and # comments outside strings (string state carries across lines)."""
    in_str = ""
    out_lines: list[str] = []
    for line in input_text.split("\n"):
        result = line
        i = 0
        n = len(line)
        while i < n:
            c = line[i]
            if in_str != "":
                if c == "\\" and i + 1 < n:
                    i += 2
                    continue
                if c == in_str:
                    in_str = ""
                i += 1
                continue
            if c == '"' or c == "'":
                in_str = c
                i += 1
                continue
            if c == "/" and i + 1 < n and line[i + 1] == "/":
                result = line[:i].rstrip(" \t\r\n")
                break
            if c == "#":
                result = line[:i].rstrip(" \t\r\n")
                break
            i += 1
        out_lines.append(result)
    return "\n".join(out_lines)


def js_trim(s: str) -> str:
    return ecma.js_trim(s)


def preprocess(input_text: str) -> str:
    return js_trim(strip_comments(strip_fences(js_trim(input_text))))


def auto_close(input_text: str) -> dict:
    """Close unterminated strings and brackets. Returns {text, incomplete}."""
    stack: list[str] = []
    in_str = ""
    esc = False
    for c in input_text:
        if esc:
            esc = False
            continue
        if c == "\\" and in_str != "":
            esc = True
            continue
        if in_str != "":
            if c == in_str:
                in_str = ""
            continue
        if c == '"' or c == "'":
            in_str = c
            continue
        if c in "([{":
            stack.append(c)
        elif c == ")" and stack and stack[-1] == "(":
            stack.pop()
        elif c == "]" and stack and stack[-1] == "[":
            stack.pop()
        elif c == "}" and stack and stack[-1] == "{":
            stack.pop()
    incomplete = in_str != "" or bool(stack)
    if not incomplete:
        return {"text": input_text, "incomplete": False}
    out = input_text
    if in_str != "":
        if esc:
            out += "\\"
        out += in_str
    for j in range(len(stack) - 1, -1, -1):
        out += ")" if stack[j] == "(" else ("]" if stack[j] == "[" else "}")
    return {"text": out, "incomplete": True}


def split(tokens: list) -> list:
    """Split a token stream into raw statements: {id, id_t, tokens, start, end}."""
    stmts: list = []
    pos = 0
    count = len(tokens)
    while pos < count:
        while pos < count and tokens[pos]["t"] == T.NEWLINE:
            pos += 1
        if pos >= count or tokens[pos]["t"] == T.EOF:
            break
        tok = tokens[pos]
        tt = tok["t"]
        if tt != T.IDENT and tt != T.TYPE and tt != T.STATEVAR:
            while pos < count and tokens[pos]["t"] != T.NEWLINE and tokens[pos]["t"] != T.EOF:
                pos += 1
            continue
        pos += 1
        if pos >= count or tokens[pos]["t"] != T.EQUALS:
            while pos < count and tokens[pos]["t"] != T.NEWLINE and tokens[pos]["t"] != T.EOF:
                pos += 1
            continue
        pos += 1
        expr: list = []
        depth = 0
        ternary = 0
        while pos < count and tokens[pos]["t"] != T.EOF:
            et = tokens[pos]["t"]
            if et == T.NEWLINE and depth <= 0 and ternary <= 0:
                peek = pos + 1
                while peek < count and tokens[peek]["t"] == T.NEWLINE:
                    peek += 1
                next_t = tokens[peek]["t"] if peek < count else T.EOF
                if next_t == T.QUESTION or (next_t == T.COLON and ternary > 0):
                    pos += 1
                    continue
                break
            if et == T.NEWLINE:
                pos += 1
                continue
            if et in (T.LPAREN, T.LBRACK, T.LBRACE):
                depth += 1
            elif et in (T.RPAREN, T.RBRACK, T.RBRACE) and depth > 0:
                depth -= 1
            elif et == T.QUESTION and depth == 0:
                ternary += 1
            elif et == T.COLON and depth == 0 and ternary > 0:
                ternary -= 1
            expr.append(tokens[pos])
            pos += 1
        if expr:
            end_pos = tokens[pos]["start"] if pos < count else -1
            stmts.append({"id": tok["v"], "id_t": tt, "tokens": expr, "start": tok["start"], "end": end_pos})
    return stmts
