"""Procedural assets for the host tools, without bpy: argument schemas with clamping, and low-poly
geometry planning (house, props, primitives). The Blender side (tools.py) only turns a plan into
mesh data; everything that decides what gets built is here and is tested with a plain Python.

A mesh is {"verts": [[x, y, z]], "faces": [[i, ...]], "mat": [material index per face]}.
A plan is {"objects": [{"name", "mesh", "materials", "location", "rotation", "smooth"}]} where a
material is {"role", "color": "#rrggbb", "roughness", "metallic", "emission"} and rotation is degrees.
Units are metres and degrees, Z is up. Every piece is built convex and wound outward.

Safety: hard caps on objects per call and per generation, numeric arguments are clamped into
their documented range (and the clamp is reported back), enums and colours are validated, and the
geometry code has no side effects (no files, no bpy).
"""
from __future__ import annotations

import math
import random
import re
from typing import Any

MAX_OBJECTS_PER_CALL = 60
MAX_OBJECTS_PER_GENERATION = 400
MAX_NAME = 40
LOC_LIMIT = 200.0
PREFIX = "OUI_"
COLLECTION = "OpenUI Assets"

_HEX = re.compile(r"^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{3})$")
_NAME_OK = re.compile(r"^[A-Za-z0-9 _.-]{1,%d}$" % MAX_NAME)

# ---------------------------------------------------------------------------------------- schemas
# kind: float | int | bool | enum | color | vec3 | name ; "lo"/"hi" clamp numbers.

HOUSE = {
    "name": {"kind": "name", "default": "House", "desc": "object name (letters, digits, space, _ . -)"},
    "width": {"kind": "float", "lo": 3.0, "hi": 16.0, "default": 8.0, "desc": "metres along X"},
    "depth": {"kind": "float", "lo": 3.0, "hi": 16.0, "default": 6.0, "desc": "metres along Y"},
    "floors": {"kind": "int", "lo": 1, "hi": 3, "default": 2, "desc": "number of storeys"},
    "roof": {"kind": "enum", "values": ["gable", "hip", "flat"], "default": "gable", "desc": "roof style"},
    "roof_pitch": {"kind": "float", "lo": 10.0, "hi": 60.0, "default": 35.0, "desc": "degrees, gable and hip only"},
    "windows_per_floor": {"kind": "int", "lo": 0, "hi": 6, "default": 2, "desc": "windows on each of the front and back walls, per floor"},
    "door": {"kind": "bool", "default": True, "desc": "front door and step"},
    "chimney": {"kind": "bool", "default": True, "desc": "brick chimney on the roof"},
    "wall_color": {"kind": "color", "default": "#e8dcc4", "desc": "\"#rrggbb\""},
    "roof_color": {"kind": "color", "default": "#8a3b2e", "desc": "\"#rrggbb\""},
    "location": {"kind": "vec3", "default": [0.0, 0.0, 0.0], "desc": "[x, y, z] metres, each -200..200; z is the ground level"},
    "rotation": {"kind": "float", "lo": -360.0, "hi": 360.0, "default": 0.0, "desc": "degrees around Z"},
}

PROP_KINDS = ["crate", "barrel", "lamp_post", "bench", "fence", "rock"]
PROPS = {
    "kind": {"kind": "enum", "values": PROP_KINDS, "required": True, "desc": "what to build"},
    "count": {"kind": "int", "lo": 1, "hi": 40, "default": 4, "desc": "how many (fence: how many segments)"},
    "spacing": {"kind": "float", "lo": 0.3, "hi": 10.0, "default": 1.6, "desc": "metres between items (fence: length of one segment)"},
    "seed": {"kind": "int", "lo": 0, "hi": 9999, "default": 1, "desc": "random seed for small rotations and rock shapes"},
    "color": {"kind": "color", "default": None, "desc": "\"#rrggbb\" main colour; omit for the kind's default"},
    "location": {"kind": "vec3", "default": [0.0, 0.0, 0.0], "desc": "[x, y, z] metres, centre of the layout, each -200..200"},
    "rotation": {"kind": "float", "lo": -360.0, "hi": 360.0, "default": 0.0, "desc": "degrees around Z for the whole layout"},
}

PRIM_KINDS = ["cube", "cylinder", "cone", "uv_sphere", "ico_sphere", "plane", "torus"]
PRIMITIVE = {
    "kind": {"kind": "enum", "values": PRIM_KINDS, "required": True, "desc": "primitive shape"},
    "name": {"kind": "name", "default": "Primitive", "desc": "object name"},
    "location": {"kind": "vec3", "default": [0.0, 0.0, 0.0], "desc": "[x, y, z] metres, each -200..200"},
    "rotation": {"kind": "vec3deg", "default": [0.0, 0.0, 0.0], "desc": "[x, y, z] degrees"},
    "scale": {"kind": "vec3s", "default": [1.0, 1.0, 1.0], "desc": "number (uniform) or [x, y, z], each 0.01..50; the shape is 1 m across at scale 1"},
    "color": {"kind": "color", "default": "#b0b0b0", "desc": "\"#rrggbb\""},
}

SCHEMAS = {"build_house": HOUSE, "build_props": PROPS, "add_primitive": PRIMITIVE}


def parse_hex(s: Any) -> str | None:
    if not isinstance(s, str):
        return None
    m = _HEX.match(s.strip())
    if not m:
        return None
    h = m.group(1)
    if len(h) == 3:
        h = "".join(c * 2 for c in h)
    return "#" + h.lower()


def _num(v: Any) -> float | None:
    if isinstance(v, bool):
        return None
    if isinstance(v, (int, float)):
        f = float(v)
    elif isinstance(v, str):
        try:
            f = float(v.strip())
        except ValueError:
            return None
    else:
        return None
    return f if math.isfinite(f) else None


def _clamp(f: float, lo: float, hi: float, what: str, notes: list[str]) -> float:
    c = min(max(f, lo), hi)
    if c != f:
        notes.append("%s %g was outside %g..%g, used %g" % (what, f, lo, hi, c))
    return c


def _vec(v: Any, lo: float, hi: float, what: str, notes: list[str], uniform_ok: bool) -> list[float] | str:
    if uniform_ok and _num(v) is not None:
        v = [v, v, v]
    if isinstance(v, dict):
        v = [v.get("x"), v.get("y"), v.get("z")]
    if not isinstance(v, (list, tuple)) or len(v) != 3:
        return "%s: expected [x, y, z]" % what
    out = []
    for i, item in enumerate(v):
        f = _num(item)
        if f is None:
            return "%s: expected [x, y, z] of numbers" % what
        out.append(_clamp(f, lo, hi, "%s[%d]" % (what, i), notes))
    return out


def normalize(tool: str, args: Any) -> tuple[dict, list[str], str]:
    """Validate model-supplied arguments against the tool's schema.
    Returns (params with every key present, notes about clamped or ignored values, error or "")."""
    schema = SCHEMAS.get(tool)
    if schema is None:
        return {}, [], "Unknown asset tool"
    if args is None:
        args = {}
    if not isinstance(args, dict):
        return {}, [], "Arguments must be an object like {width: 8, floors: 2}"
    notes: list[str] = []
    out: dict = {}
    for key, spec in schema.items():
        present = key in args and args[key] is not None
        if not present:
            if spec.get("required"):
                return {}, notes, "%s is required (one of: %s)" % (key, ", ".join(spec.get("values", [])))
            out[key] = spec["default"]
            continue
        v, kind = args[key], spec["kind"]
        if kind in ("float", "int"):
            f = _num(v)
            if f is None:
                return {}, notes, "%s: expected a number (%s)" % (key, spec["desc"])
            f = _clamp(f, spec["lo"], spec["hi"], key, notes)
            out[key] = int(round(f)) if kind == "int" else f
        elif kind == "bool":
            if isinstance(v, bool):
                out[key] = v
            elif v in ("true", "false"):
                out[key] = v == "true"
            elif v in (0, 1):
                out[key] = bool(v)
            else:
                return {}, notes, "%s: expected true or false" % key
        elif kind == "enum":
            s = str(v).strip().lower().replace(" ", "_").replace("-", "_")
            if s not in spec["values"]:
                return {}, notes, "%s: \"%s\" is not allowed, use one of: %s" % (key, v, ", ".join(spec["values"]))
            out[key] = s
        elif kind == "color":
            h = parse_hex(v)
            if h is None:
                return {}, notes, "%s: expected a colour like \"#e07a3f\"" % key
            out[key] = h
        elif kind == "name":
            s = str(v).strip() if isinstance(v, str) else ""
            if not _NAME_OK.match(s):
                return {}, notes, "%s: use 1-%d letters, digits, spaces, _ . -" % (key, MAX_NAME)
            out[key] = s
        elif kind == "vec3":
            r = _vec(v, -LOC_LIMIT, LOC_LIMIT, key, notes, False)
            if isinstance(r, str):
                return {}, notes, r
            out[key] = r
        elif kind == "vec3deg":
            r = _vec(v, -3600.0, 3600.0, key, notes, False)
            if isinstance(r, str):
                return {}, notes, r
            out[key] = r
        elif kind == "vec3s":
            r = _vec(v, 0.01, 50.0, key, notes, True)
            if isinstance(r, str):
                return {}, notes, r
            out[key] = r
    for key in args:
        if key not in schema:
            notes.append("ignored unknown argument %s" % key)
    return out, notes, ""


def object_count(tool: str, params: dict) -> int:
    return int(params["count"]) if tool == "build_props" else 1


def describe(tool: str, params: dict) -> str:
    """One line for the confirmation popup."""
    loc = ", ".join("%g" % x for x in params["location"])
    if tool == "build_house":
        return "Build house \"%s\": %g x %g m, %d floor(s), %s roof, at (%s)" % (
            params["name"], params["width"], params["depth"], params["floors"], params["roof"], loc)
    if tool == "build_props":
        return "Build %d x %s, spacing %g m, around (%s)" % (params["count"], params["kind"], params["spacing"], loc)
    return "Add %s \"%s\" at (%s)" % (params["kind"], params["name"], loc)


def tool_specs() -> list[dict]:
    """Specs for the prompt builder: parameters with units, ranges and an example."""
    def props(schema: dict) -> dict:
        t = {"float": "number", "int": "number", "bool": "boolean", "color": "string", "name": "string",
             "enum": "string", "vec3": "array", "vec3deg": "array", "vec3s": "any"}
        out = {}
        for k, s in schema.items():
            p: dict = {"type": t[s["kind"]]}
            if s["kind"] == "enum":
                p["enum"] = list(s["values"])
            if s["kind"] in ("vec3", "vec3deg"):
                p["items"] = {"type": "number"}
            out[k] = p
        return out

    def doc(schema: dict) -> str:
        parts = []
        for k, s in schema.items():
            rng = ""
            if s["kind"] in ("float", "int"):
                rng = " %g..%g" % (s["lo"], s["hi"])
            elif s["kind"] == "enum":
                rng = " " + "|".join(s["values"])
            d = s.get("default")
            dflt = "" if d is None or s.get("required") else ", default %s" % (d if not isinstance(d, str) else "\"%s\"" % d)
            parts.append("%s (%s%s%s)" % (k, s["desc"], rng and ";" + rng, dflt))
        return "; ".join(parts)

    common = " Creates real mesh objects in the \"%s\" collection, one undo step; the user confirms the first change of a generation. Out-of-range numbers are clamped (the result lists what was clamped). Z is up, units are metres and degrees." % COLLECTION
    return [
        {"name": "build_house",
         "description": "Build one procedural low-poly house (walls, roof, windows, door, chimney) as a single mesh object." + common
         + " Arguments, all optional: " + doc(HOUSE) + ". Returns {ok, objects: [names]}. Example: Mutation(\"build_house\", {width: 8, depth: 6, floors: 2, roof: \"gable\", windows_per_floor: 3, door: true, chimney: true, wall_color: \"#e8dcc4\", roof_color: \"#8a3b2e\", location: [0, 0, 0]})",
         "inputSchema": {"type": "object", "properties": props(HOUSE)}},
        {"name": "build_props",
         "description": "Build a row or grid of procedural props, one mesh object each." + common
         + " Arguments: " + doc(PROPS) + ". At most %d objects per call. Returns {ok, objects: [names]}. Example: Mutation(\"build_props\", {kind: \"crate\", count: 6, spacing: 1.4, seed: 3, location: [7, 0, 0]})" % MAX_OBJECTS_PER_CALL,
         "inputSchema": {"type": "object", "properties": props(PROPS), "required": ["kind"]}},
        {"name": "add_primitive",
         "description": "Add one primitive mesh for freeform modelling." + common
         + " Arguments: " + doc(PRIMITIVE) + ". Example: Mutation(\"add_primitive\", {kind: \"cylinder\", name: \"Pillar\", location: [2, 2, 1], scale: [0.4, 0.4, 2], color: \"#cccccc\"})",
         "inputSchema": {"type": "object", "properties": props(PRIMITIVE), "required": ["kind"]}},
    ]


# ---------------------------------------------------------------------------------------- mesh kit

def empty() -> dict:
    return {"verts": [], "faces": [], "mat": []}


def merge(*meshes: dict) -> dict:
    out = empty()
    for m in meshes:
        base = len(out["verts"])
        out["verts"].extend([list(v) for v in m["verts"]])
        out["faces"].extend([[i + base for i in f] for f in m["faces"]])
        out["mat"].extend(m["mat"])
    return out


def translate(m: dict, dx: float, dy: float, dz: float) -> dict:
    return {"verts": [[x + dx, y + dy, z + dz] for x, y, z in m["verts"]], "faces": m["faces"], "mat": m["mat"]}


def scaled(m: dict, sx: float, sy: float, sz: float) -> dict:
    return {"verts": [[x * sx, y * sy, z * sz] for x, y, z in m["verts"]], "faces": m["faces"], "mat": m["mat"]}


def rotate_z(m: dict, deg: float) -> dict:
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return {"verts": [[x * c - y * s, x * s + y * c, z] for x, y, z in m["verts"]], "faces": m["faces"], "mat": m["mat"]}


def _normal(verts: list, face: list) -> tuple[float, float, float]:
    nx = ny = nz = 0.0
    for i in range(len(face)):
        x1, y1, z1 = verts[face[i]]
        x2, y2, z2 = verts[face[(i + 1) % len(face)]]
        nx += (y1 - y2) * (z1 + z2)
        ny += (z1 - z2) * (x1 + x2)
        nz += (x1 - x2) * (y1 + y2)
    return nx, ny, nz


def outward(m: dict) -> dict:
    """Flip faces that point towards the centroid. Valid for convex or star-shaped pieces."""
    if not m["verts"]:
        return m
    n = len(m["verts"])
    cx = sum(v[0] for v in m["verts"]) / n
    cy = sum(v[1] for v in m["verts"]) / n
    cz = sum(v[2] for v in m["verts"]) / n
    faces = []
    for f in m["faces"]:
        nx, ny, nz = _normal(m["verts"], f)
        fx = sum(m["verts"][i][0] for i in f) / len(f) - cx
        fy = sum(m["verts"][i][1] for i in f) / len(f) - cy
        fz = sum(m["verts"][i][2] for i in f) / len(f) - cz
        faces.append(list(reversed(f)) if nx * fx + ny * fy + nz * fz < 0 else list(f))
    return {"verts": m["verts"], "faces": faces, "mat": m["mat"]}


def poly(verts: list, faces: list, mat: int = 0) -> dict:
    return outward({"verts": [list(map(float, v)) for v in verts], "faces": [list(f) for f in faces], "mat": [mat] * len(faces)})


def box(cx: float, cy: float, cz: float, sx: float, sy: float, sz: float, mat: int = 0) -> dict:
    x, y, z = sx / 2, sy / 2, sz / 2
    v = [(cx - x, cy - y, cz - z), (cx + x, cy - y, cz - z), (cx + x, cy + y, cz - z), (cx - x, cy + y, cz - z),
         (cx - x, cy - y, cz + z), (cx + x, cy - y, cz + z), (cx + x, cy + y, cz + z), (cx - x, cy + y, cz + z)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return poly(v, f, mat)


def lathe(profile: list[tuple[float, float]], segs: int, mat: int = 0, cap_bottom: bool = True, cap_top: bool = True) -> dict:
    """Solid of revolution around Z from (radius, z) points, bottom to top. Radius 0 makes an apex."""
    verts: list = []
    rings: list = []
    for r, z in profile:
        if r <= 1e-9:
            rings.append([len(verts)])
            verts.append((0.0, 0.0, z))
        else:
            ring = []
            for i in range(segs):
                a = 2 * math.pi * i / segs
                ring.append(len(verts))
                verts.append((r * math.cos(a), r * math.sin(a), z))
            rings.append(ring)
    faces: list = []
    for a, b in zip(rings, rings[1:]):
        if len(a) == 1 and len(b) == 1:
            continue
        if len(a) == 1:
            faces.extend((a[0], b[(i + 1) % segs], b[i]) for i in range(segs))
        elif len(b) == 1:
            faces.extend((a[i], a[(i + 1) % segs], b[0]) for i in range(segs))
        else:
            faces.extend((a[i], a[(i + 1) % segs], b[(i + 1) % segs], b[i]) for i in range(segs))
    if cap_bottom and len(rings[0]) > 1:
        faces.append(tuple(reversed(rings[0])))
    if cap_top and len(rings[-1]) > 1:
        faces.append(tuple(rings[-1]))
    return poly(verts, faces, mat)


def cylinder(r: float, h: float, segs: int = 12, z0: float = 0.0, mat: int = 0) -> dict:
    return lathe([(r, z0), (r, z0 + h)], segs, mat)


def uv_sphere(r: float, segs: int = 12, rings: int = 8, mat: int = 0) -> dict:
    prof = [(r * math.sin(math.pi * k / rings), -r * math.cos(math.pi * k / rings)) for k in range(rings + 1)]
    return lathe(prof, segs, mat)


def ico_sphere(r: float, subdiv: int = 2, mat: int = 0) -> dict:
    t = (1 + 5 ** 0.5) / 2
    v = [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t),
         (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)]
    f = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6),
         (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10),
         (8, 6, 7), (9, 8, 1)]
    verts = [tuple(c / math.sqrt(x * x + y * y + z * z) for c in (x, y, z)) for x, y, z in v]
    for _ in range(max(0, min(subdiv, 3))):
        cache: dict = {}

        def mid(a: int, b: int) -> int:
            key = (min(a, b), max(a, b))
            if key not in cache:
                p = [(verts[a][i] + verts[b][i]) / 2 for i in range(3)]
                n = math.sqrt(sum(c * c for c in p))
                verts.append(tuple(c / n for c in p))
                cache[key] = len(verts) - 1
            return cache[key]
        nf = []
        for a, b, c in f:
            ab, bc, ca = mid(a, b), mid(b, c), mid(c, a)
            nf.extend([(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)])
        f = nf
    return poly([(x * r, y * r, z * r) for x, y, z in verts], f, mat)


def torus(big: float, small: float, major: int = 16, minor: int = 8, mat: int = 0) -> dict:
    verts, faces = [], []
    for i in range(major):
        a = 2 * math.pi * i / major
        for j in range(minor):
            b = 2 * math.pi * j / minor
            rr = big + small * math.cos(b)
            verts.append((rr * math.cos(a), rr * math.sin(a), small * math.sin(b)))
    for i in range(major):
        for j in range(minor):
            a, b = i * minor + j, ((i + 1) % major) * minor + j
            c, d = ((i + 1) % major) * minor + (j + 1) % minor, i * minor + (j + 1) % minor
            faces.append((a, b, c, d))
    m = {"verts": [list(v) for v in verts], "faces": [list(f) for f in faces], "mat": [mat] * len(faces)}
    # not convex: orient each face away from its own tube centre instead of the global centroid
    out = []
    for f in m["faces"]:
        nx, ny, nz = _normal(m["verts"], f)
        cx = sum(m["verts"][i][0] for i in f) / 4
        cy = sum(m["verts"][i][1] for i in f) / 4
        cz = sum(m["verts"][i][2] for i in f) / 4
        d = math.hypot(cx, cy) or 1.0
        tx, ty = cx / d * big, cy / d * big
        out.append(list(reversed(f)) if nx * (cx - tx) + ny * (cy - ty) + nz * cz < 0 else f)
    m["faces"] = out
    return m


def plane(sx: float, sy: float, mat: int = 0) -> dict:
    return {"verts": [[-sx / 2, -sy / 2, 0.0], [sx / 2, -sy / 2, 0.0], [sx / 2, sy / 2, 0.0], [-sx / 2, sy / 2, 0.0]],
            "faces": [[0, 1, 2, 3]], "mat": [mat]}


def bounds(m: dict) -> tuple[list[float], list[float]]:
    xs, ys, zs = zip(*m["verts"])
    return [min(xs), min(ys), min(zs)], [max(xs), max(ys), max(zs)]


# ---------------------------------------------------------------------------------------- house

def material(role: str, color: str, roughness: float = 0.8, metallic: float = 0.0, emission: float = 0.0) -> dict:
    return {"role": role, "color": color, "roughness": roughness, "metallic": metallic, "emission": emission}


def shade(color: str, k: float) -> str:
    h = color.lstrip("#")
    c = [min(255, max(0, int(int(h[i:i + 2], 16) * k))) for i in (0, 2, 4)]
    return "#%02x%02x%02x" % tuple(c)


FLOOR_H = 2.7
OVERHANG = 0.4


def roof_mesh(style: str, length: float, span: float, pitch: float, base_z: float, mat: int) -> tuple[dict, float]:
    """Roof with the ridge along X. `length` is the wall length along the ridge, `span` across it.
    Returns (mesh, ridge height z)."""
    L, S, o = length / 2 + OVERHANG, span / 2 + OVERHANG, OVERHANG
    if style == "flat":
        return box(0, 0, base_z + 0.1, 2 * L, 2 * S, 0.2, mat), base_z + 0.2
    rise = S * math.tan(math.radians(pitch))
    rz = base_z + rise
    base = [(-L, -S, base_z), (L, -S, base_z), (L, S, base_z), (-L, S, base_z)]
    if style == "gable":
        v = base + [(-L, 0, rz), (L, 0, rz)]
        f = [(0, 3, 2, 1), (0, 1, 5, 4), (2, 3, 4, 5), (0, 4, 3), (1, 2, 5)]
    else:  # hip
        rl = max(2 * L - 2 * S, 0.4) / 2
        v = base + [(-rl, 0, rz), (rl, 0, rz)]
        f = [(0, 3, 2, 1), (0, 1, 5, 4), (2, 3, 4, 5), (0, 4, 3), (1, 2, 5)]
    return poly(v, f, mat), rz


def plan_house(p: dict) -> dict:
    W, D, F = p["width"], p["depth"], p["floors"]
    mats = [material("wall", p["wall_color"], 0.9), material("roof", p["roof_color"], 0.75),
            material("glass", "#7fb2d9", 0.08, 0.0), material("door", "#5b3a24", 0.6),
            material("stone", "#8a7f78", 0.95), material("trim", "#f2efe6", 0.7)]
    WALL, ROOF, GLASS, DOOR, STONE, TRIM = range(6)
    parts = [box(0, 0, 0.125, W + 0.12, D + 0.12, 0.25, STONE)]  # plinth
    for i in range(F):
        parts.append(box(0, 0, 0.25 + FLOOR_H * i + (FLOOR_H - 0.25) / 2 if i == 0 else FLOOR_H * i + FLOOR_H / 2,
                         W, D, (FLOOR_H - 0.25) if i == 0 else FLOOR_H, WALL))
        if i > 0:
            parts.append(box(0, 0, FLOOR_H * i, W + 0.14, D + 0.14, 0.14, TRIM))  # floor band
    H = F * FLOOR_H
    n = p["windows_per_floor"]
    for fl in range(F):
        zc = FLOOR_H * fl + 1.6
        for k in range(n):
            x = -W / 2 + W * (k + 0.5) / n
            if fl == 0 and p["door"] and abs(x) < 1.15:
                continue
            for sgn in (-1, 1):  # front (-Y) and back (+Y)
                yc = sgn * (D / 2 + 0.03)
                parts.append(box(x, yc, zc, 1.1, 0.10, 1.3, TRIM))
                parts.append(box(x, sgn * (D / 2 + 0.04), zc, 0.86, 0.12, 1.06, GLASS))
        if D >= 4.0:
            for sgn in (-1, 1):  # one window on each side wall
                parts.append(box(sgn * (W / 2 + 0.03), 0, zc, 0.10, 1.1, 1.3, TRIM))
                parts.append(box(sgn * (W / 2 + 0.04), 0, zc, 0.12, 0.86, 1.06, GLASS))
    if p["door"]:
        parts.append(box(0, -(D / 2 + 0.03), 1.15, 1.3, 0.10, 2.3, TRIM))
        parts.append(box(0, -(D / 2 + 0.05), 1.05, 1.0, 0.12, 2.1, DOOR))
        parts.append(box(0, -(D / 2 + 0.45), 0.08, 1.8, 0.8, 0.16, STONE))
    # roof (+ chimney) built with the ridge along X, then turned when the house is deeper than wide
    ridge_x = W >= D
    L, S = (W, D) if ridge_x else (D, W)
    roof, rz = roof_mesh(p["roof"], L, S, p["roof_pitch"], H, ROOF)
    group = [roof]
    if p["chimney"]:
        cx = L * 0.25
        top = rz + 0.9
        group.append(box(cx, 0, (H + top) / 2, 0.8, 0.8, top - H, STONE))
        group.append(box(cx, 0, top + 0.06, 1.0, 1.0, 0.12, TRIM))
    g = merge(*group)
    if not ridge_x:
        g = rotate_z(g, 90.0)
    parts.append(g)
    return {"objects": [{"name": PREFIX + p["name"], "mesh": merge(*parts), "materials": mats,
                         "location": list(p["location"]), "rotation": [0.0, 0.0, p["rotation"]], "smooth": False}]}


# ---------------------------------------------------------------------------------------- props

def _crate(color: str, rng: random.Random) -> tuple[dict, list]:
    dark = shade(color, 0.55)
    mats = [material("wood", color, 0.85), material("trim", dark, 0.9)]
    parts = [box(0, 0, 0.45, 0.86, 0.86, 0.9, 1)]
    for k in range(3):  # three planks per side with gaps: the plank lines
        parts.append(box(0, 0, 0.15 + 0.3 * k, 0.9, 0.9, 0.28, 0))
    for sx in (-1, 1):
        for sy in (-1, 1):
            parts.append(box(sx * 0.45, sy * 0.45, 0.45, 0.1, 0.1, 0.9, 1))
    for z in (0.04, 0.86):
        for s in (-1, 1):
            parts.append(box(0, s * 0.45, z, 0.94, 0.08, 0.08, 1))
            parts.append(box(s * 0.45, 0, z, 0.08, 0.94, 0.08, 1))
    return merge(*parts), mats


def _barrel(color: str, rng: random.Random) -> tuple[dict, list]:
    mats = [material("wood", color, 0.8), material("band", "#3a3d42", 0.4, 0.8)]
    zs = [0.0, 0.15, 0.5, 0.85, 1.0]
    rs = [0.32, 0.40, 0.44, 0.40, 0.32]
    parts = [lathe(list(zip(rs, zs)), 14, 0)]
    for z, r in zip(zs[1:4], rs[1:4]):
        parts.append(lathe([(r + 0.025, z - 0.035), (r + 0.025, z + 0.035)], 14, 1))
    return merge(*parts), mats


def _lamp_post(color: str, rng: random.Random) -> tuple[dict, list]:
    mats = [material("iron", color, 0.5, 0.7), material("lamp", "#ffd98a", 0.3, 0.0, 6.0)]
    parts = [cylinder(0.2, 0.25, 10, 0.0, 0), cylinder(0.07, 3.0, 10, 0.25, 0), cylinder(0.12, 0.12, 10, 3.2, 0),
             uv_sphere(0.2, 10, 6, 1), lathe([(0.34, 0.0), (0.0, 0.28)], 10, 0)]
    parts[3] = translate(parts[3], 0, 0, 3.45)
    parts[4] = translate(parts[4], 0, 0, 3.7)
    return merge(*parts), mats


def _bench(color: str, rng: random.Random) -> tuple[dict, list]:
    mats = [material("wood", color, 0.8), material("iron", "#2e3136", 0.5, 0.6)]
    parts = [box(0, y, 0.46, 1.6, 0.15, 0.05, 0) for y in (-0.17, 0.0, 0.17)]
    parts += [box(0, 0.25, z, 1.6, 0.04, 0.12, 0) for z in (0.68, 0.84)]
    for sx in (-1, 1):
        parts.append(box(sx * 0.7, 0, 0.22, 0.06, 0.5, 0.44, 1))
        parts.append(box(sx * 0.7, 0.25, 0.65, 0.06, 0.05, 0.5, 1))
    return merge(*parts), mats


def _fence(color: str, rng: random.Random, length: float) -> tuple[dict, list]:
    mats = [material("wood", color, 0.85), material("post", shade(color, 0.7), 0.9)]
    parts = [box(-length / 2, 0, 0.55, 0.1, 0.1, 1.1, 1), box(length / 2, 0, 0.55, 0.1, 0.1, 1.1, 1)]
    for z in (0.32, 0.78):
        parts.append(box(0, 0.03, z, length, 0.04, 0.08, 1))
    n = max(2, int(length / 0.22))
    for i in range(n):
        x = -length / 2 + length * (i + 0.5) / n
        parts.append(box(x, -0.02, 0.45, min(0.12, length / n * 0.7), 0.03, 0.9, 0))
    return merge(*parts), mats


def _rock(color: str, rng: random.Random) -> tuple[dict, list]:
    mats = [material("rock", color, 0.95)]
    m = ico_sphere(0.5, 2, 0)
    sx, sy, sz = 0.9 + rng.random() * 0.5, 0.8 + rng.random() * 0.5, 0.5 + rng.random() * 0.4
    verts = []
    for x, y, z in m["verts"]:
        k = 0.75 + 0.5 * rng.random()
        verts.append([x * k * sx, y * k * sy, max(z * k * sz, -0.28 * sz)])
    zmin = min(v[2] for v in verts)
    m = {"verts": [[x, y, z - zmin] for x, y, z in verts], "faces": m["faces"], "mat": m["mat"]}
    return m, mats


DEFAULT_COLORS = {"crate": "#a9743c", "barrel": "#8a5a2b", "lamp_post": "#2f3338", "bench": "#9a6a3a",
                  "fence": "#c9a46a", "rock": "#7d7a75"}
_BUILDERS = {"crate": _crate, "barrel": _barrel, "lamp_post": _lamp_post, "bench": _bench, "rock": _rock}


def layout(count: int, spacing: float, kind: str) -> list[tuple[float, float]]:
    """Centred local (x, y) positions: one row for fences and up to 8 items, else a square-ish grid."""
    if kind == "fence" or count <= 8:
        return [((i - (count - 1) / 2) * spacing, 0.0) for i in range(count)]
    cols = math.ceil(math.sqrt(count))
    rows = math.ceil(count / cols)
    return [((i % cols - (cols - 1) / 2) * spacing, (i // cols - (rows - 1) / 2) * spacing) for i in range(count)]


def plan_props(p: dict) -> dict:
    kind, n = p["kind"], p["count"]
    color = p["color"] or DEFAULT_COLORS[kind]
    rng = random.Random(p["seed"])
    c, s = math.cos(math.radians(p["rotation"])), math.sin(math.radians(p["rotation"]))
    lx, ly, lz = p["location"]
    objs = []
    for i, (x, y) in enumerate(layout(n, p["spacing"], kind)):
        yaw = 0.0 if kind == "fence" else rng.uniform(-14, 14) if kind != "rock" else rng.uniform(0, 360)
        if kind == "fence":
            mesh, mats = _fence(color, rng, p["spacing"])
        else:
            mesh, mats = _BUILDERS[kind](color, rng)
        objs.append({"name": "%s%s_%02d" % (PREFIX, kind.replace("_", " ").title().replace(" ", ""), i + 1),
                     "mesh": mesh, "materials": mats,
                     "location": [lx + x * c - y * s, ly + x * s + y * c, lz],
                     "rotation": [0.0, 0.0, p["rotation"] + yaw],
                     "smooth": kind in ("barrel", "lamp_post")})
    return {"objects": objs}


def plan_primitive(p: dict) -> dict:
    k = p["kind"]
    mesh = {"cube": lambda: box(0, 0, 0, 1, 1, 1), "cylinder": lambda: cylinder(0.5, 1.0, 16, -0.5),
            "cone": lambda: lathe([(0.5, -0.5), (0.0, 0.5)], 16), "uv_sphere": lambda: uv_sphere(0.5, 16, 10),
            "ico_sphere": lambda: ico_sphere(0.5, 2), "plane": lambda: plane(1, 1),
            "torus": lambda: torus(0.35, 0.15, 20, 10)}[k]()
    return {"objects": [{"name": PREFIX + p["name"], "mesh": mesh, "materials": [material("color", p["color"], 0.6)],
                         "location": list(p["location"]), "rotation": list(p["rotation"]), "scale": list(p["scale"]),
                         "smooth": k in ("uv_sphere", "ico_sphere", "cylinder", "cone", "torus")}]}


def plan(tool: str, params: dict) -> dict:
    return {"build_house": plan_house, "build_props": plan_props, "add_primitive": plan_primitive}[tool](params)
