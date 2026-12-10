# 10: Testing and Conformance

## Layer 1: official program fixtures (59 cases)

Areas: actions (10), editing (5), entry (7), errors (12), evaluation (9), grammar (7), state (5), streaming (4). Format is in `spec-fixtures/1.0/README.md`.

`godot/tests/conformance_runner.gd`, run as:
```
godot --headless --path godot --script res://tests/conformance_runner.gd -- --fixtures ../spec-fixtures/1.0 [--case grammar/003-*] [--json]
```
For each case: load `library.json`, parse `input.oui` (or push `chunks.json` chunks, then `end()`), evaluate at stream end, print the canonical JSON `{root, errors:[{code, statementId}], unresolved, orphans, incomplete, state, statements}`, then compare:
- `errors` as a multiset (an entry without `statementId` matches any)
- `unresolved` and `orphans` as sets, everything else exact
- streaming cases: streamed result **and** batch parse of the joined chunks must both match
- `*-roundtrip-*`: serialize the tree, re-parse, same `root`
- editing: merge `patch.oui` first. `statements` comes from the merged text.
- validation cases: `validation.json` → pass/fail per case
- runner supplies `@Upper`

Exit code non-zero on any failure. Output a summary line `program 59/59`.

## Layer 2: interaction fixtures (12 cases)

`interaction_runner.gd` mounts the program with **headless test renderers** for Form, Input and Button (real runtime, fake widgets), replays `{click}`, `{type}` and `{tool}` interactions, and compares `events` (listed keys only), `state` (key by key), and `toolCalls`. Then the same replay runs against the **real Godot Controls** in a hidden `SubViewport`, to prove the real renderer is wired the same way.

## Layer 3: our own tests

- `tests/unit/ecma_test.gd`: to_number, loose_equals, number_to_string (table of about 100 JS-generated cases from `tools/gen-ecma-cases.mjs`), Math.round, stable sort, localeCompare-like order.
- `tests/golden/`: extra `.oui` → canonical JSON cases shared by every port (Godot, Python, C#).
- Streaming fuzz: for each fixture and sample, split the input at every byte offset (and at random multi-splits). `end()` must equal the batch parse, and no crash.
- Hostile input: deep nesting, 1 MB source, unterminated strings, BBCode injection, huge `@Each`. Expect diagnostics, no crash, no hang.
- Reconciler: widget identity is kept across chunks (same `instance_id`), focus is kept, and a typed value survives re-parse.
- Prompt golden: byte-compare with the lang-core output.

## Layer 4: host smoke tests

- Plugin enable/disable 10× without errors or leaks (`Performance.OBJECT_ORPHAN_NODE_COUNT` is stable).
- Exported demo (Windows, Linux) runs a replay headless and exits 0.
- Fresh-machine install test, manual: new Godot project, copy the addon, enable it, offline sample renders. **Under 2 minutes** is the README promise.

## CI (GitHub Actions)

- Download a pinned Godot headless binary, run conformance + interaction + unit, upload the summary, update the badge.
- Workflow badge + a static `OpenUI conformance 59/59 + 12/12` badge in the README, matching what the competitors show.

## Manual scenario list (before recording)

Generate a form · type, then the stream re-parses (value kept) · refine via edit mode · cancel mid-stream · disconnect the network · malformed output → diagnostics + fix · unknown tool · deny a mutation · apply, then Ctrl+Z · change selection mid-generation · narrow dock and high-DPI · keyboard/controller only in runtime.
