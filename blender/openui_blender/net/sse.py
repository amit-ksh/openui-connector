"""Incremental Server-Sent Events parser for OpenAI-style streams.

Feed raw bytes as they arrive. The parser splits on the newline byte (0x0A can
never appear inside a multi-byte UTF-8 sequence), so a line is decoded only once
it is complete and a code point split across two network chunks stays intact.
This is equivalent to an incremental UTF-8 decoder without carrying decoder state.
"""
from __future__ import annotations

import json
from typing import Any


def _decode(b: bytes | bytearray) -> str:
    return bytes(b).decode("utf-8", errors="replace")


class SSEParser:
    def __init__(self) -> None:
        self._buf = bytearray()
        self._scan = 0
        self._data_lines: list[str] = []

    def feed(self, data: bytes) -> list[str]:
        """Append bytes; returns the payloads (joined `data:` lines) of all events completed by them."""
        self._buf.extend(data)
        events: list[str] = []
        while True:
            nl = self._buf.find(b"\n", self._scan)
            if nl < 0:
                self._scan = len(self._buf)
                break
            end = nl
            if end > 0 and self._buf[end - 1] == 13:
                end -= 1
            line = _decode(self._buf[:end])
            del self._buf[:nl + 1]
            self._scan = 0
            self._line(line, events)
        return events

    def finish(self) -> list[str]:
        """End of stream: flush an unterminated last line and any pending event."""
        events: list[str] = []
        if self._buf:
            end = len(self._buf)
            if self._buf[end - 1] == 13:
                end -= 1
            line = _decode(self._buf[:end])
            self._buf = bytearray()
            self._scan = 0
            self._line(line, events)
        self._dispatch(events)
        return events

    def _line(self, line: str, events: list[str]) -> None:
        if line == "":
            self._dispatch(events)
        elif line.startswith(":"):
            return  # comment / keep-alive
        elif line.startswith("data:"):
            v = line[5:]
            if v.startswith(" "):
                v = v[1:]
            self._data_lines.append(v)
        # other fields (event:, id:, retry:) are irrelevant for chat completions

    def _dispatch(self, events: list[str]) -> None:
        if not self._data_lines:
            return
        events.append("\n".join(self._data_lines))
        self._data_lines.clear()


def parse_event(data: str) -> dict[str, Any]:
    """Interpret one event payload of a chat-completions stream.
    Returns {"done": bool, "text": str, "error": str}."""
    out: dict[str, Any] = {"done": False, "text": "", "error": ""}
    s = data.strip()
    if s == "[DONE]":
        out["done"] = True
        return out
    try:
        j = json.loads(s)
    except ValueError:
        return out  # tolerate non-JSON keep-alive payloads silently
    if not isinstance(j, dict):
        return out
    if j.get("error") is not None:
        e = j["error"]
        if isinstance(e, dict):
            out["error"] = str(e.get("message", json.dumps(e, ensure_ascii=False)))
        else:
            out["error"] = str(e)
        return out
    choices = j.get("choices")
    if isinstance(choices, list) and choices and isinstance(choices[0], dict):
        c = choices[0]
        d = c.get("delta")
        if isinstance(d, dict) and isinstance(d.get("content"), str):
            out["text"] = d["content"]
        elif isinstance(c.get("text"), str):
            out["text"] = c["text"]
        elif isinstance(c.get("message"), dict) and isinstance(c["message"].get("content"), str):
            out["text"] = c["message"]["content"]  # non-streaming reply
    return out
