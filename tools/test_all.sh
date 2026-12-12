#!/usr/bin/env bash
# Everything headless: conformance (Level 1 + 2), reconciler render tests, and the
# prompt/transport runners when present. Nonzero exit if any fails.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
status=0
"$ROOT/tools/conformance.sh" || status=1
for t in render_runner prompt_runner transport_runner surface_runner editor_runner; do
	if [ -f "$ROOT/godot/tests/$t.gd" ]; then
		"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script "res://tests/$t.gd" 2>&1 \
			| grep -vE "leaked|Unreferenced|PagedAllocator|Thread object|wait_to_finish|^\s+at: |^$" || true
		[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
	fi
done
# The shop demo scene must load and run without script errors.
out="$("$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --quit-after 300 res://demo/shop/shop.tscn 2>&1)"
if echo "$out" | grep -qE "SCRIPT ERROR|Parse Error"; then echo "shop scene: FAIL"; echo "$out" | grep -E "SCRIPT ERROR|Parse Error" | head; status=1; else echo "shop scene: ok"; fi
# The editor plugin (dock) must load in the real editor without script errors.
out="$("$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --editor --quit-after 300 2>&1)"
if echo "$out" | grep -qE "SCRIPT ERROR|Parse Error"; then echo "editor plugin: FAIL"; echo "$out" | grep -E "SCRIPT ERROR|Parse Error" | head; status=1; else echo "editor plugin: ok"; fi
exit $status
