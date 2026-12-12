"""Pure-Python OpenUI Lang core (no bpy)."""
import sys as _sys

# The Pratt parser and the evaluator recurse once per nesting level (bounded by
# MAX_DEPTH = 256 in the parser); give them head-room beyond the default 1000.
if _sys.getrecursionlimit() < 6000:
    _sys.setrecursionlimit(6000)
