#!/usr/bin/env bash
# Builds every release archive into dist/ (git-ignored) and one combined SHA256SUMS.txt:
#   openui-godot-<v>.zip, openui-godot-demo-<v>.zip     (tools/package.sh)
#   openui_blender-<v>.zip                              (blender/tools/package.sh)
#   openui-powershell-<v>.zip                           (powershell/tools/package.ps1, pwsh or powershell)
#
#   bash tools/package_all.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PY=""
for c in python3 python; do
	if command -v "$c" >/dev/null 2>&1 && "$c" -c "import sys; sys.exit(sys.version_info[0] < 3)" >/dev/null 2>&1; then PY="$c"; break; fi
done
[ -n "$PY" ] || { echo "Python 3 is required" >&2; exit 1; }

rm -f dist/*.zip dist/SHA256SUMS.txt
bash tools/package.sh
bash blender/tools/package.sh
if command -v pwsh >/dev/null 2>&1; then PSH=pwsh; elif command -v powershell >/dev/null 2>&1; then PSH=powershell; else echo "pwsh or powershell is required" >&2; exit 1; fi
PSSCRIPT="powershell/tools/package.ps1"
if command -v cygpath >/dev/null 2>&1; then PSSCRIPT="$(cygpath -w "$ROOT/$PSSCRIPT")"; fi
"$PSH" -NoProfile -ExecutionPolicy Bypass -File "$PSSCRIPT"

"$PY" -I - "$ROOT/dist" <<'PYEOF'
import hashlib, sys
from pathlib import Path
dist = Path(sys.argv[1])
zips = sorted(dist.glob("*.zip"))
with open(dist / "SHA256SUMS.txt", "w", encoding="utf-8", newline="\n") as f:
    for z in zips:
        f.write(f"{hashlib.sha256(z.read_bytes()).hexdigest()}  {z.name}\n")
print("dist/SHA256SUMS.txt")
for z in zips:
    print(f"  {z.name}  {z.stat().st_size} bytes")
PYEOF
