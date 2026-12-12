"""Edit-mode merge (language.md 7): patch statements replace by name, new
names append, `name = null` deletes, unreachable statements are removed."""
from __future__ import annotations

from . import ast as oast
from . import expr_parser, lexer, source


def _parse_statements(text: str) -> list[dict]:
    out: list[dict] = []
    for s in source.split(lexer.tokenize(text)):
        end = s["end"] if s["end"] >= 0 else len(text)
        out.append({
            "id": s["id"],
            "ast": expr_parser.parse(s["tokens"]),
            "raw": text[s["start"]:end].rstrip(" \t\r\n"),
        })
    return out


def _collect_refs(node: dict, out: dict) -> None:
    def visit(cur: dict) -> None:
        if cur.get("k") in ("Ref", "RuntimeRef"):
            out[cur["n"]] = True
    oast.walk(node, visit)


def merge(existing: str, patch: str, root_id: str = "root") -> str:
    ex = _parse_statements(existing)
    pa = _parse_statements(source.strip_fences(patch))
    if not ex:
        return "\n".join(s["raw"] for s in pa)
    if not pa:
        return existing
    merged: dict[str, str] = {}
    asts: dict[str, dict] = {}
    order: list[str] = []
    for s in ex:
        if s["id"] not in merged:
            order.append(s["id"])
        merged[s["id"]] = s["raw"]
        asts[s["id"]] = s["ast"]
    for s in pa:
        if s["ast"].get("k") == "Null":
            merged.pop(s["id"], None)
            asts.pop(s["id"], None)
            if s["id"] in order:
                order.remove(s["id"])
            continue
        if s["id"] not in merged:
            order.append(s["id"])
        merged[s["id"]] = s["raw"]
        asts[s["id"]] = s["ast"]
    if root_id in asts:
        reachable = {root_id: True}
        queue = [root_id]
        while queue:
            ident = queue.pop()
            if ident not in asts:
                continue
            refs: dict = {}
            _collect_refs(asts[ident], refs)
            for r in refs:
                if r not in reachable and r in asts:
                    reachable[r] = True
                    queue.append(r)
        for ident in order:
            if ident.startswith("$"):
                reachable[ident] = True
        for i in range(len(order) - 1, -1, -1):
            if order[i] not in reachable:
                merged.pop(order[i], None)
                del order[i]
    return "\n".join(merged[i] for i in order if i in merged)
