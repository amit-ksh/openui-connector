"""Golden test for the prompt builder: byte-exact against godot/tests/golden/*
(which were produced by lang-core's generateSystemPrompt).

    python blender/tests/run_prompt.py
"""
from __future__ import annotations

import os

import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.abspath(__file__)))
import _common  # noqa: E402,F401
from _common import REPO, finish

from openui_blender.core import jsonutil
from openui_blender.net import prompt_builder


def _read(path: str) -> str:
    with open(path, "r", encoding="utf-8", newline="") as f:
        return f.read()


def _first_diff(got: str, want: str) -> str:
    n = min(len(got), len(want))
    for i in range(n):
        if got[i] != want[i]:
            lo = max(0, i - 40)
            return "at %d: got %r / want %r" % (i, got[lo:lo + 80], want[lo:lo + 80])
    return "length differs (got %d, want %d)" % (len(got), len(want))


def main() -> None:
    golden = os.path.join(REPO, "godot", "tests", "golden")
    fixtures = os.path.join(REPO, "spec-fixtures", "1.0")
    cases = [("library", jsonutil.load_file(os.path.join(fixtures, "library.json")), {},
              os.path.join(golden, "prompt_library.txt"))]
    up = os.path.join(REPO, "godot", "addons", "openui", "libraries", "upstream", "openui-react-ui.spec.json")
    cases.append(("react_ui", jsonutil.load_file(up), {}, os.path.join(golden, "prompt_react_ui.txt")))
    for f in sorted(os.listdir(golden)):
        if f.endswith(".case.json"):
            base = f[:-len(".case.json")]
            c = jsonutil.load_file(os.path.join(golden, f))
            cases.append((base, c["library"], c.get("promptOptions", {}), os.path.join(golden, base + ".txt")))
    passed = 0
    for name, library, options, path in cases:
        want = _read(path)
        got = prompt_builder.generate(library, options)
        if got == want:
            passed += 1
        else:
            print("FAIL", name + ":", _first_diff(got, want))
    print("prompt %d/%d" % (passed, len(cases)))
    finish(passed == len(cases))


if __name__ == "__main__":
    main()
