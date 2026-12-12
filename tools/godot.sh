#!/usr/bin/env bash
# Runs Godot 4.x with the given arguments. Binary lookup order:
#   1. $GODOT (path to the executable)
#   2. godot4 / godot on PATH
#   3. the author's Windows download (only if it exists)
if [ -n "${GODOT:-}" ]; then
	bin="$GODOT"
elif command -v godot4 >/dev/null 2>&1; then
	bin="godot4"
elif command -v godot >/dev/null 2>&1; then
	bin="godot"
elif [ -x "/c/Users/ksami/Downloads/Godot_v4.7.2-stable_win64.exe" ]; then
	bin="/c/Users/ksami/Downloads/Godot_v4.7.2-stable_win64.exe"
else
	echo "Godot not found. Set GODOT=/path/to/godot (Godot 4.4+, standard build)." >&2
	exit 127
fi
exec "$bin" "$@"
