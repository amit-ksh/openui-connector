"""Common interface of the streaming transports (live LLM and offline replay).

A host creates one, connects the signals, calls start(), then calls poll() from
its main-thread timer (``bpy.app.timers`` in Blender) until is_active() is false.
Signals are always emitted from whichever thread calls poll(), never from a
worker thread, so handlers may touch ``bpy``.
"""
from __future__ import annotations

from ..core.signals import Signal


class Transport:
    def __init__(self) -> None:
        self.delta = Signal()     # (text: str)  a chunk of streamed text, never a partial code point
        self.finished = Signal()  # (full_text: str)  the stream ended normally
        self.failed = Signal()    # (message: str)  failed or timed out; nothing follows for this session
        self.session_id = 0       # incremented by every start(); 0 before the first
        self.full_text = ""       # text received so far in the current session

    def start(self, messages: list | None = None) -> int:
        return self.session_id

    def poll(self) -> None:
        pass

    def cancel(self) -> None:
        pass

    def is_active(self) -> bool:
        return False
