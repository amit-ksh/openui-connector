# 03: OpenUI Lang Implementation Notes

Pinned target: **OpenUI Lang 1.0** (released 2026-10-12), with fixtures from `thesysdev/openui` at `spec/fixtures/1.0/`. Note that `spec/language.md`'s header says 1.1. Treat the **fixtures as the authority** and record the pinned commit SHA in `spec-fixtures/PINNED.md`.

Primary sources. Read them in full before coding. This page is a map, not a substitute.
- https://github.com/thesysdev/openui/blob/main/spec/language.md (grammar §1, evaluation §3, streaming §4, state §5, queries and actions §6, edit merge §7, errors §8, fixtures Appendix B)
- https://github.com/thesysdev/openui/blob/main/spec/prompt.md (LibrarySpec, signatures, system prompt generation, stored messages)
- https://github.com/thesysdev/openui/tree/main/spec/fixtures/1.0 (README, library.json, 8 areas)
- Reference implementation: `packages/lang-core` (TypeScript, MIT). Read it whenever the spec is ambiguous.
- Ports to cross-check against (MIT): `wenod/openui-lang` (Rust, claims full conformance)

## Must-implement checklist

### Source preparation
- [ ] Fence extraction (triple backtick, optional tag; skip `openui-js`; an unterminated fence runs to end of text)
- [ ] Comments: `//` **and `#`** to end of line, never inside strings
- [ ] Strip `]]>openui:` marker lines

### Lexer (never fails; skips unknown characters)
- [ ] Identifiers. Uppercase first letter means component in call position. `$name` is state. `@name` is a function or action.
- [ ] Keywords `true false null` only. Reserved names list (Query, Mutation, Action, built-ins, built-in actions).
- [ ] Strings: double-quoted with JSON escapes. Single-quoted with `\' \\ \n \t` only, other escapes kept as-is. Raw newlines are allowed.
- [ ] Numbers: `.` belongs to a number only before a digit. `-` starts a negative literal only before a digit **and** when the previous token is not a value (`[1 -2]` is two elements).
- [ ] A single `&` or `|` is treated as `&&` or `||`.

### Statements
- [ ] `name = expr` or `$name = expr`. Other lines are skipped silently.
- [ ] Continuation: inside unclosed `([{`, inside an unterminated string, an open ternary, or a next line starting with `?`. **Batch, streaming and merge must agree exactly.**
- [ ] Classification order: Query, Mutation, state declaration, value.
- [ ] Entry: `root`. Otherwise fall back to the first value statement calling the library root, with a `no-root` warning. A fatal `no-root` if `root` is not a component.
- [ ] Hoisting and forward refs. Unresolved refs: null in expressions, nothing in slots, dropped from arrays. Cycles are unresolved.
- [ ] Orphans (unreachable value statements) go into metadata.
- [ ] Last definition wins. A pending (implicitly closed) statement never replaces a completed one.

### Expressions
- [ ] Precedence: ternary < `||` < `&&` < `== !=` < relational < `+ -` < `* / %` < unary < postfix `.x [i]` < primary
- [ ] Positional args mapped by **schema property key order**. `null` skips an optional arg. Commas are optional. Trailing commas are fine.
- [ ] Only `@calls` and `Action([...])` are function or action calls. `Count(x)` is the reference `Count`.
- [ ] Member access: arrays pluck field-wise, `.length`, null-safe, `m.0` field "0".

### ECMAScript semantics (biggest risk in GDScript and Python)
Write a single `ecma` module with unit tests and use it everywhere:
- [ ] `to_number`: number, numeric string (else 0, never NaN), true is 1, everything else 0. Check how the fixtures treat `" 12 "`, `"0x1F"` and `""`.
- [ ] `truthy`: JS ToBoolean (`0`, `""`, `null`, `false` are falsy; arrays, objects and components are truthy). Note: NaN is never produced.
- [ ] `loose_equals`: ECMA-262 IsLooselyEqual (`5 == "5"`, `null == null`, `null != 0`, `true == 1`...)
- [ ] `number_to_string`: **ECMA-262 Number::toString** (shortest round-trip, `1e21` threshold, `-0` is "0", integers without `.0`). GDScript `str(1.0)` gives `"1"`, but large and small exponents and precision differ. Implement the shortest-digits algorithm (e.g. try `%.{p}g` for p = 1..17 until it round-trips, then reformat to JS rules).
- [ ] `+`: string concatenation if either side is a string (null becomes ""). Division and modulo by zero give 0.
- [ ] Integer vs float: GDScript has distinct `int` and `float`. Normalize all numbers to `float` inside the core, and format via `number_to_string` on output.
- [ ] `@Sort`: stable sort, numeric when both values are numeric, otherwise **localeCompare-like** collation ("a" before "B"). Godot's `sort_custom` is **not stable**, so decorate with the index.
- [ ] `@Round`: `Math.round` semantics (half rounds toward +∞, so -2.5 gives -2). Godot's `round()` rounds half away from zero, which is different.
- [ ] Validation `pattern`: ECMAScript regex without flags. Godot `RegEx` is PCRE2, which is close enough for classes, quantifiers, anchors, groups and alternation (that is all the spec needs). `numeric` uses JS `parseFloat` prefix semantics (`"12abc"` passes).

### Built-ins
`@Count @First @Last @Sum @Avg @Min @Max @Filter @Sort @Round @Abs @Floor @Ceil @Each`. Field args take dot paths. `@Filter` ops: `== != > < >= <= contains`. Unknown op matches nothing.

### State and forms
- [ ] Flat store. Undeclared `$x` auto-declares as null. Defaults are evaluated once with earlier declarations only.
- [ ] **Re-parse never overwrites user-changed values and never deletes keys.**
- [ ] Two-way binding only on bindable props (signature shows `$binding<T>`. The schema has no marker, so read the signature string).
- [ ] Inputs inside `Form` write form fields `{value, componentType}`. Inputs outside write page state.
- [ ] Validation rules: `required email url numeric minLength maxLength min max pattern`. All but `required` skip empty values. The first failure wins.

### Queries, mutations, actions
- [ ] `Query(tool, args, defaults, refresh?)` runs **after stream end**, re-runs when the `$vars` its args read change, waits on dependent queries, reports `query-cycle`, keeps stale data while refetching, and drops out-of-order results.
- [ ] `Mutation(tool, args)` runs only via `@Run`. Value is `{status, data, error}`. A second run while loading is rejected.
- [ ] Actions: `@ToAssistant(msg, ctx?)`, `@OpenUrl`, `@Set`, `@Reset`, `@Run`, custom `@Name(args)`. `Action([...])` runs in sequence. A failed mutation stops the rest. An invalid built-in is skipped.
- [ ] Host event shape: `{type, humanFriendlyMessage, params, formName?, formState}`, with formState captured at the moment each action runs.

### Edit merge (§7)
- [ ] Merge the patch by statement name after the patch finishes streaming. `name = null` deletes. Remove unreachable statements after the merge, except state declarations.

### Errors
`unknown-component missing-required null-required type-mismatch excess-args inline-reserved unknown-function no-root parse-failed parse-exception tool-not-found tool-error mcp-error query-cycle runtime-error render-error`. Only `parse-failed`, `parse-exception` and an unrecoverable `no-root` are fatal. Never send warnings back to the model.

## Traps found while planning
- **Godot JSON key order:** verified on 4.7.2. `JSON.parse_string` keeps file order, so positional args can rely on it.
- **Verified on 4.7.2, GDScript differs from JS:** `str(1.0)` gives `"1.0"` (JS: `"1"`). `str(0.1+0.2)` gives `"0.3"` (JS: `"0.30000000000000004"`). `str(1e21)` gives `"1000000000000000000000.0"` (JS: `"1e+21"`). `round(-2.5)` gives `-3` (JS `Math.round`: `-2`). The `ecma` module is required. Never use `str()` on numbers in the core.
- **GDScript has no exceptions.** Every parse step returns a value or an error marker. Wrap the top level so any internal bug becomes `parse-exception` instead of a crashed editor.
- **Godot `String` indexing is by code point**, not UTF-16. JS `.length` on strings is UTF-16 units. Check whether any fixture depends on that (emoji). Probably none do.
- `int` division in GDScript truncates (`5/2 == 2`). Always use floats in the evaluator.
- Recursion depth: cap expression nesting (e.g. 128) and tree depth to avoid stack overflow on hostile input.
