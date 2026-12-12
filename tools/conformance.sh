#!/usr/bin/env bash
# Runs the official OpenUI conformance fixtures against the GDScript core:
# Level 1 (program) then Level 2 (interactions). Exit code is nonzero on any failure.
# Options (passed to both runners): --case <substr>  --verbose  --fixtures <dir>
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
status=0
"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script res://tests/conformance_runner.gd -- "$@" || status=1
"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script res://tests/interaction_runner.gd -- "$@" || status=1
exit $status
