#!/usr/bin/env bash
# Runs the Blender-host test suites with the system Python, then once more under
# Blender's bundled Python when Blender is found (set BLENDER to override). Under Blender
# it also runs the panel tests and installs the packaged extension into a throwaway profile.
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
for t in run_conformance run_prompt run_net run_tools_pure; do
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
    for t in run_conformance run_prompt run_net run_tools_pure run_blender_ui; do
      "$B" -b --factory-startup --python-exit-code 1 --python "$tests/$t.py" -- || fail=1
    done
    echo "== packaged extension =="
    prof="$(mktemp -d)"
    if bash "$here/package.sh" >/dev/null; then
      zip="$here/../../dist/openui_blender-$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$here/../openui_blender/blender_manifest.toml").zip"
      if command -v cygpath >/dev/null 2>&1; then prof_arg="$(cygpath -w "$prof")"; zip_arg="$(cygpath -w "$zip")"; else prof_arg="$prof"; zip_arg="$zip"; fi
      BLENDER_USER_RESOURCES="$prof_arg" "$B" -b --factory-startup --python-exit-code 1 --command extension install-file -r user_default --enable "$zip_arg" >/dev/null || fail=1
      BLENDER_USER_RESOURCES="$prof_arg" "$B" -b --factory-startup --python-exit-code 1 --python "$tests/install_smoke.py" -- || fail=1
    else
      echo "package failed"; fail=1
    fi
    rm -rf "$prof"
  else
    echo "(Blender not found; skipped)"
  fi
fi
exit $fail
