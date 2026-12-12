"""Chat history building and the stored-message protocol (spec prompt.md sections 6 and 7).

Stored form (what a host persists):
  assistant: "]]>openui:content?library=id%40ver\\n<program>\\n]]>openui:end"
  user action: "]]>openui:content\\n<message>\\n]]>openui:context\\n[\\"User clicked: <message>\\", {formState}, <context>]"
Model-visible form: markers and context/form-state sections of assistant turns are
dropped (program text only); an action turn becomes "<message>\\ncontext and form values = <JSON>".
"""
from __future__ import annotations

from typing import Any
from urllib.parse import quote

from . import json_compact

MARKER = "]]>openui:"
CONTENT_MARKER = "]]>openui:content"


def wrap_stored(source: str, library_id: str = "", library_version: str = "", complete: bool = True) -> str:
    """Wrap a program as a stored assistant message."""
    head = CONTENT_MARKER
    if library_id != "":
        lib = library_id if library_version == "" else "%s@%s" % (library_id, library_version)
        head += "?library=" + quote(lib, safe="").replace("%20", "+")
    s = head + "\n" + source
    if complete:
        s += "\n" + MARKER + "end"
    return s


def wrap_user_action(message: str, form_state: dict | None = None, context: Any = None) -> str:
    """Stored user turn for an action: message plus [ "User clicked: msg", formState, context? ]."""
    ctx: list = ["User clicked: " + message, form_state if form_state is not None else {}]
    if context is not None:
        ctx.append(context)
    return "%s\n%s\n%scontext\n%s" % (CONTENT_MARKER, message, MARKER, json_compact.stringify(ctx))


def parse_stored(text: str) -> dict:
    """Split a stored message into {"has_markers", "content", "context"}. Last content
    wins; a content marker in the middle of a line starts a new line there."""
    lines: list[str] = []
    for raw in text.replace("\r\n", "\n").split("\n"):
        line = raw
        while True:
            at = line.find(CONTENT_MARKER, 1)
            if line.startswith(MARKER) or at < 0:
                break
            after = at + len(CONTENT_MARKER)
            if after == len(line) or line[after] == "?":
                lines.append(line[:at])
                line = line[at:]
            else:
                break
        lines.append(line)
    has_markers = False
    content_lines: list[str] = []
    context_lines: list[str] = []
    kind = ""
    for line in lines:
        if line.startswith(MARKER):
            has_markers = True
            kind = line[len(MARKER):].split("?")[0]
            if kind == "content":
                content_lines = []  # the last content section wins
                context_lines = []
            continue
        if kind == "content":
            content_lines.append(line)
        elif kind == "context":
            context_lines.append(line)
    if not has_markers:
        return {"has_markers": False, "content": text, "context": ""}
    return {"has_markers": True, "content": "\n".join(content_lines), "context": "\n".join(context_lines)}


def assistant_for_model(stored: str) -> str:
    """Assistant turn as the model should see it: the program text only."""
    return parse_stored(stored)["content"]


def user_for_model(stored: str) -> str:
    """User turn as the model should see it."""
    p = parse_stored(stored)
    if p["context"] != "":
        return "%s\ncontext and form values = %s" % (p["content"], p["context"])
    return p["content"]


def build(system_prompt: str, turns: list) -> list:
    """Build the `messages` array: system prompt, then the turns in order.
    `turns` = [{"role": "user"|"assistant", "content": <stored or plain text>}, ...]."""
    out: list = [{"role": "system", "content": system_prompt}]
    for t in turns:
        role = str(t.get("role", "user"))
        content = str(t.get("content", ""))
        out.append({"role": role,
                    "content": assistant_for_model(content) if role == "assistant" else user_for_model(content)})
    return out
