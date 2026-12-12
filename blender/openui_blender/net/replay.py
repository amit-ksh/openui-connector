"""Offline transport: plays back a recorded stream with its original timing.

File/array format: [{"t": ms_offset, "text": "..."}, ...] (see LLMClient.save_recording).
Same signals and polling contract as LLMClient, so the host cannot tell them apart.
"""
from __future__ import annotations

import json
import math
import time

from .transport import Transport


class ReplayClient(Transport):
    def __init__(self) -> None:
        super().__init__()
        # 1.0 = original timing, 2.0 = twice as fast, 0 = emit everything on the next poll.
        self.speed = 1.0
        self._events: list[dict] = []
        self._next = 0
        self._t0 = 0.0
        self._active = False

    @staticmethod
    def load_file(path: str) -> list[dict]:
        """Load a recording from a JSON file. Returns the events ([] on error)."""
        try:
            with open(path, "r", encoding="utf-8") as f:
                j = json.load(f)
        except (OSError, ValueError):
            return []
        return j if isinstance(j, list) else []

    def load_events(self, events: list[dict]) -> None:
        self._events = events

    def load_path(self, path: str) -> bool:
        self._events = self.load_file(path)
        return bool(self._events)

    def start(self, messages: list | None = None) -> int:
        """`messages` is ignored (the recording is fixed); kept for interface parity."""
        self.session_id += 1
        self.full_text = ""
        self._next = 0
        self._t0 = time.monotonic()
        self._active = True
        if not self._events:
            self._active = False
            self.failed.emit("No recording loaded")
        return self.session_id

    def cancel(self) -> None:
        self._active = False

    def is_active(self) -> bool:
        return self._active

    def poll(self) -> None:
        if not self._active:
            return
        sid = self.session_id
        elapsed = (time.monotonic() - self._t0) * 1000.0 * self.speed if self.speed > 0.0 else math.inf
        while self._next < len(self._events) and float(self._events[self._next].get("t", 0)) <= elapsed:
            text = str(self._events[self._next].get("text", ""))
            self._next += 1
            if text != "":
                self.full_text += text
                self.delta.emit(text)
                if sid != self.session_id or not self._active:
                    return
        if self._next >= len(self._events):
            self._active = False
            self.finished.emit(self.full_text)
