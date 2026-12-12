#!/usr/bin/env bash
# Everything headless: conformance (Level 1 + 2), reconciler render tests, and the
# prompt/transport runners when present. Nonzero exit if any fails.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
status=0
"$ROOT/tools/conformance.sh" || status=1
for t in render_runner prompt_runner transport_runner; do
	if [ -f "$ROOT/godot/tests/$t.gd" ]; then
		"$ROOT/tools/godot.sh" --headless --path "$ROOT/godot" --script "res://tests/$t.gd" 2>&1 \
			| grep -vE "leaked|Unreferenced|PagedAllocator|Thread object|wait_to_finish|^\s+at: |^$" || true
		[ "${PIPESTATUS[0]}" -eq 0 ] || status=1
	fi
done
exit $status
