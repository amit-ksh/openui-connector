#!/usr/bin/env bash
# Runs Godot with the repo's project. Set GODOT to your Godot 4.x binary.
GODOT="${GODOT:-/c/Users/ksami/Downloads/Godot_v4.7.2-stable_win64.exe}"
exec "$GODOT" "$@"
