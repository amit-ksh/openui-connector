#!/usr/bin/env bash
# Everything headless: conformance (Level 1 + 2), reconciler render tests, and the
# prompt/transport runners when present. Nonzero exit if any fails.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
status=0
"$ROOT/tools/conformance.sh" || status=1
for t in render_runner render_extra_runner prompt_runner transport_runner surface_runner editor_runner duel_runner; do
	if [ -f "$ROOT/godot/tests/$t.gd" ]; then
		# Capture first: a pipeline would hide Godot's exit code behind grep's.
		out="$("$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script "res://tests/$t.gd" 2>&1)"
		rc=$?
		printf '%s\n' "$out" | grep -vE "leaked|Unreferenced|PagedAllocator|Thread object|wait_to_finish|^\s+at: |^$"
		[ "$rc" -eq 0 ] || { echo "$t: exit code $rc"; status=1; }
	fi
done
# Smoke checks: Godot must actually start (banner, exit 0) and log no script errors.
smoke() {
	local label="$1"; shift
	local out rc
	out="$("$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" "$@" 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] || ! echo "$out" | grep -q "Godot Engine v" || echo "$out" | grep -qE "SCRIPT ERROR|Parse Error"; then
		echo "$label: FAIL (exit $rc)"; echo "$out" | grep -E "SCRIPT ERROR|Parse Error" | head; status=1
	else
		echo "$label: ok"
	fi
}
# The shop demo scene must load and run without script errors.
smoke "shop scene" --quit-after 300 res://demo/shop/shop.tscn
# The artillery duel scene must load and run (opponent included) without script errors.
smoke "duel scene" --quit-after 600 res://demo/artillery/duel.tscn
# The editor plugin (dock) must load in the real editor without script errors.
smoke "editor plugin" --editor --quit-after 300
exit $status
