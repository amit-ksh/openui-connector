#!/usr/bin/env bash
# Builds dist/openui_blender-<version>.zip (git-ignored), an installable Blender extension.
#
#   bash blender/tools/package.sh [--no-blender]
#
# Uses `blender --command extension build` (validates the manifest) when Blender is found
# (set BLENDER to override), else a reproducible python zipfile fallback with the same layout:
# blender_manifest.toml and __init__.py at the archive root. Samples are synced from the
# Godot project first, so both hosts ship the same recordings.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$here/../.." && pwd)"
SRC="$ROOT/blender/openui_blender"
PY=""
for c in python3 python; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c "import sys; sys.exit(sys.version_info[0] < 3)" >/dev/null 2>&1; then PY="$c"; break; fi
done
[ -n "$PY" ] || { echo "Python 3 is required" >&2; exit 1; }

"$PY" "$here/gen_blender_library.py" >/dev/null
"$PY" "$here/sync_samples.py" >/dev/null

VERSION="$("$PY" -c 'import re,sys; print(re.search(r"^version\s*=\s*\"([^\"]+)\"", open(sys.argv[1]).read(), re.M).group(1))' "$SRC/blender_manifest.toml")"
OUT="$ROOT/dist/openui_blender-$VERSION.zip"
mkdir -p "$ROOT/dist"
rm -f "$OUT"

B="${BLENDER:-}"
if [ "${1:-}" != "--no-blender" ]; then
  if [ -z "$B" ]; then
    B="$(type -P blender 2>/dev/null || true)"
    for c in "/c/Program Files/Blender Foundation/Blender 5.2/blender.exe" \
             "/c/Program Files/Blender Foundation/Blender 4.2/blender.exe"; do
      if [ -z "$B" ] && [ -x "$c" ]; then B="$c"; fi
    done
  fi
else
  B=""
fi

if [ -n "$B" ]; then
  # Build from a clean copy so __pycache__ never lands in the archive.
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  mkdir "$TMP/openui"
  (cd "$SRC" && "$PY" -I - "$SRC" "$TMP/openui" <<'PYEOF'
import shutil, sys
shutil.copytree(sys.argv[1], sys.argv[2], dirs_exist_ok=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
PYEOF
  )
  OUTARG="$OUT"; SRCARG="$TMP/openui"
  if command -v cygpath >/dev/null 2>&1; then OUTARG="$(cygpath -w "$OUT")"; SRCARG="$(cygpath -w "$TMP/openui")"; fi
  "$B" --command extension build --source-dir "$SRCARG" --output-filepath "$OUTARG"
else
  "$PY" -I - "$SRC" "$OUT" <<'PYEOF'
import sys, zipfile
from pathlib import Path
src, out = Path(sys.argv[1]), Path(sys.argv[2])
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for p in sorted(src.rglob("*")):
        rel = p.relative_to(src)
        if p.is_dir() or "__pycache__" in rel.parts or p.suffix == ".pyc":
            continue
        info = zipfile.ZipInfo(rel.as_posix(), date_time=(2026, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        z.writestr(info, p.read_bytes())
PYEOF
fi
echo "built $OUT"
"$PY" -I -c 'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); n=z.namelist(); assert "blender_manifest.toml" in n and "__init__.py" in n, n; print(len(n), "files,", sum(i.file_size for i in z.infolist())//1024, "KB uncompressed")' "$OUT"
