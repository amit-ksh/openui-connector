"""Tiny observer list standing in for Godot signals (no bpy, no threads)."""
from __future__ import annotations

from typing import Any, Callable


class Signal:
    def __init__(self) -> None:
        self._callbacks: list[Callable[..., Any]] = []

    def connect(self, cb: Callable[..., Any]) -> None:
        if cb not in self._callbacks:
            self._callbacks.append(cb)

    def disconnect(self, cb: Callable[..., Any]) -> None:
        if cb in self._callbacks:
            self._callbacks.remove(cb)

    def clear(self) -> None:
        self._callbacks.clear()

    def emit(self, *args: Any) -> None:
        for cb in list(self._callbacks):
            cb(*args)
