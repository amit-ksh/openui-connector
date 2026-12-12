#!/usr/bin/env bash
# Builds the release archives into dist/ (git-ignored):
#   openui-godot-<version>.zip       addons/openui/ only: unzip into your project root
#   openui-godot-demo-<version>.zip  the complete godot/ project (addon, demo, tests), minus .godot/
#   SHA256SUMS.txt                   checksums of both
# The version comes from godot/addons/openui/plugin.cfg. Needs only bash and Python 3.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY=""
for c in python3 python; do # skip stubs that exist but do not run (Windows Store alias)
	if command -v "$c" >/dev/null 2>&1 && "$c" -c "import sys; sys.exit(sys.version_info[0] < 3)" >/dev/null 2>&1; then PY="$c"; break; fi
done
[ -n "$PY" ] || { echo "Python 3 is required to build the archives" >&2; exit 1; }
exec "$PY" -I - "$ROOT" <<'PYEOF'
import hashlib, re, sys, zipfile
from pathlib import Path

root = Path(sys.argv[1])
cfg = (root / "godot/addons/openui/plugin.cfg").read_text(encoding="utf-8")
version = re.search(r'^version="([^"]+)"', cfg, re.M).group(1)
dist = root / "dist"
dist.mkdir(exist_ok=True)

SKIP_DIRS = {".godot", "__pycache__", ".git"}
SKIP_SUFFIXES = {".tmp"}


def files_under(base: Path):
    for p in sorted(base.rglob("*")):
        rel = p.relative_to(base)
        if p.is_dir() or SKIP_DIRS & set(rel.parts) or p.suffix in SKIP_SUFFIXES:
            continue
        yield p, rel.as_posix()


def write_zip(path: Path, entries):
    """entries: (archive name, bytes). Fixed timestamps and order so builds are reproducible."""
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, data in sorted(entries):
            info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, data)


extras = [
    ("THIRD_PARTY_NOTICES.md", (root / "THIRD_PARTY_NOTICES.md").read_bytes()),
    ("LICENSE", (root / "LICENSE").read_bytes()),
    ("LICENSE-openui", (root / "spec-fixtures/LICENSE-openui").read_bytes()),  # upstream OpenUI (MIT), see THIRD_PARTY_NOTICES.md
]

addon_zip = dist / f"openui-godot-{version}.zip"
entries = [("addons/openui/" + rel, p.read_bytes()) for p, rel in files_under(root / "godot/addons/openui")]
entries += [("addons/openui/" + n, d) for n, d in extras]
write_zip(addon_zip, entries)

demo_zip = dist / f"openui-godot-demo-{version}.zip"
prefix = f"openui-godot-demo-{version}/"
entries = [(prefix + rel, p.read_bytes()) for p, rel in files_under(root / "godot")]
entries += [(prefix + "addons/openui/" + n, d) for n, d in extras]
write_zip(demo_zip, entries)

with open(dist / "SHA256SUMS.txt", "w", encoding="utf-8", newline="\n") as f:
    for z in (addon_zip, demo_zip):
        f.write(f"{hashlib.sha256(z.read_bytes()).hexdigest()}  {z.name}\n")

print(f"version {version}")
for z in (addon_zip, demo_zip, dist / "SHA256SUMS.txt"):
    print(f"  {z.relative_to(root).as_posix()}  ({z.stat().st_size} bytes)")
PYEOF
