#!/usr/bin/env bash
# Runs the official OpenUI conformance fixtures against the GDScript core.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script res://tests/conformance_runner.gd -- "$@"
