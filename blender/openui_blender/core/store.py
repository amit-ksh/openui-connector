"""Reactive state store (language.md 5.1). Defaults never overwrite values the
user produced; keys are never deleted by a re-parse."""
from __future__ import annotations

from typing import Any

from . import ast as oast
from .signals import Signal


class Store:
    def __init__(self) -> None:
        self._state: dict[str, Any] = {}
        self._pristine: dict[str, bool] = {}
        self.changed = Signal()

    def get_value(self, name: str) -> Any:
        return self._state.get(name)

    def has(self, name: str) -> bool:
        return name in self._state

    def set_value(self, name: str, value: Any, pristine: bool = False) -> None:
        if pristine:
            self._pristine[name] = True
        else:
            self._pristine.pop(name, None)
        if name in self._state and _shallow_same(self._state[name], value):
            return
        self._state[name] = value
        self.changed.emit()

    def snapshot(self) -> dict:
        return dict(self._state)

    def initialize(self, defaults: dict, persisted: dict | None = None) -> None:
        persisted = persisted or {}
        did = False
        for key, val in persisted.items():
            self._pristine.pop(key, None)
            if key not in self._state or not oast.same(self._state[key], val):
                self._state[key] = val
                did = True
        for key, val in defaults.items():
            if key not in self._state:
                self._state[key] = val
                self._pristine[key] = True
                did = True
            elif key in self._pristine and not oast.same(self._state[key], val):
                self._state[key] = val
                did = True
        if did:
            self.changed.emit()

    def clear(self) -> None:
        self._state.clear()
        self._pristine.clear()


def _shallow_same(a: Any, b: Any) -> bool:
    if oast.same(a, b):
        return True
    if isinstance(a, dict) and isinstance(b, dict):
        if len(a) != len(b):
            return False
        for k, v in a.items():
            if k not in b or not oast.same(v, b[k]):
                return False
        return True
    return False
