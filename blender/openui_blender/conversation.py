"""Conversation state for the panel: stored turns, the current program and the history.

The first prompt generates a whole program. Later prompts use edit mode: the model answers
with only the changed statements and `core.merge` folds them into the program, so existing
statements (and the runtime's $state) survive. Port of godot/addons/openui/editor/conversation.gd.
"""
from __future__ import annotations

import json
from typing import Any

from .core import merge
from .core.library import Library
from .net import messages, prompt_builder

# Shown to the model on top of the library prompt.
HOST_RULES = ["The UI is shown in a narrow Blender side panel. Prefer sliders, switches and inputs bound to "
              "$variables, and tools for reading or changing the scene."]


class Conversation:
    def __init__(self, library: Library, tool_specs: list | None = None) -> None:
        self.lib = library
        self.tool_specs: list = tool_specs or []
        self.turns: list[dict] = []        # [{"role", "content": stored message}]
        self.source = ""                   # the current merged program
        self.history: list[dict] = []      # [{"prompt", "source"}]
        self._base = ""
        self._prompt = ""
        self._user_text = ""
        self._edit = False

    def has_program(self) -> bool:
        return self.source != ""

    def is_edit(self) -> bool:
        """True when the running generation answers with a patch to merge."""
        return self._edit

    def system_prompt(self, edit: bool) -> str:
        options = {"tools": self.tool_specs, "editMode": edit, "additionalRules": HOST_RULES + prompt_builder.TOOL_USE_RULES}
        return prompt_builder.generate(self.lib.spec, options)

    def begin(self, prompt: str, context: Any = None) -> list:
        """Start a generation. Returns the `messages` array for the transport.
        `context` (e.g. the selection) is appended to the user turn as JSON when not None."""
        self._edit = self.has_program()
        self._base = self.source
        self._prompt = prompt
        self._user_text = prompt
        if context is not None:
            self._user_text += "\n\nEditor context: " + json.dumps(context, ensure_ascii=False, separators=(",", ":"))
        return messages.build(self.system_prompt(self._edit), self.turns + [{"role": "user", "content": self._user_text}])

    def program_for(self, output: str, complete: bool) -> str:
        """The program to show for the model output so far. While streaming in edit mode only
        complete lines are merged, so a half-written statement never replaces a good one."""
        if not self._edit:
            return output
        if not complete:
            cut = output.rfind("\n")
            output = "" if cut < 0 else output[:cut + 1]
        return merge.merge(self._base, output)

    def finish(self, output: str) -> str:
        """Record the finished generation. Returns the final program."""
        self.source = self.program_for(output, True)
        self.turns.append({"role": "user", "content": self._user_text})
        self.turns.append({"role": "assistant", "content": messages.wrap_stored(self.source)})
        self.history.append({"prompt": self._prompt, "source": self.source})
        return self.source

    def reset(self) -> None:
        self.turns.clear()
        self.history.clear()
        self.source = ""


def offline_sample(prompt: str, current_source: str = "") -> str:
    """Name of the recorded stream (samples/<name>.stream.json) that fits a prompt, or ""."""
    p = prompt.lower()
    if "apply_row" in current_source and ("reset" in p or "undo" in p):
        return "object_tuning_reset"
    rules = [
        (["modifier", "subdivision", "bevel", "smooth", "mesh"], "modifier_lab"),
        (["shop", "store", "buy", "armour", "inventory"], "shop"),
        (["dashboard", "metric", "chart", "stats", "revenue"], "dashboard"),
        (["character", "movement", "speed", "jump"], "tuning_panel"),
        (["object", "select", "tune", "tuning", "slider", "property", "panel", "material", "colour", "color"], "object_tuning"),
    ]
    for words, name in rules:
        if any(w in p for w in words):
            return name
    return ""
