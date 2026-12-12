#!/usr/bin/env bash
# Runs the three Blender-host test suites with the system Python, then once more
# under Blender's bundled Python when Blender is found (set BLENDER to override).
#
#   bash blender/tools/test.sh [--no-blender]
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tests="$here/../tests"
fail=0

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  for c in python python3 py; do
    if command -v "$c" >/dev/null 2>&1; then PY="$c"; break; fi
  done
fi
[ -n "$PY" ] || { echo "python not found" >&2; exit 2; }

echo "== python ($("$PY" -c 'import sys;print(sys.version.split()[0])')) =="
for t in run_conformance run_prompt run_net; do
  "$PY" "$tests/$t.py" || fail=1
done

if [ "${1:-}" != "--no-blender" ]; then
  B="${BLENDER:-}"
  if [ -z "$B" ]; then
    B="$(type -P blender 2>/dev/null || true)"
    for c in "/c/Program Files/Blender Foundation/Blender 5.2/blender.exe" \
             "/c/Program Files/Blender Foundation/Blender 4.2/blender.exe"; do
      if [ -z "$B" ] && [ -x "$c" ]; then B="$c"; fi
    done
  fi
  if [ -n "$B" ]; then
    echo "== blender python =="
    for t in run_conformance run_prompt run_net; do
      "$B" -b --factory-startup --python-exit-code 1 --python "$tests/$t.py" -- || fail=1
    done
  else
    echo "(Blender not found; skipped)"
  fi
fi
exit $fail
