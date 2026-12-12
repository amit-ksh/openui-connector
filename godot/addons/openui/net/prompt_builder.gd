## System prompt generator: a port of lang-core's generateSystemPrompt
## (packages/lang-core/src/parser/prompt.ts, MIT, thesysdev/openui).
## Output is byte-identical to the reference for the same LibrarySpec and options
## (see tests/golden/ and tests/prompt_runner.gd).
##
## Usage:
##   var text := OUIPromptBuilder.generate(library_spec_dict, {"editMode": true})
##
## `library` is the LibrarySpec JSON (components with pre-built signatures,
## optional componentGroups, functions, actions, root). `options` uses the same
## camelCase keys as the reference: tools, editMode, inlineMode, toolCalls,
## bindings, builtinFunctions, preamble, examples, toolExamples, additionalRules.
## As in the reference, options override same-named keys of the library.
class_name OUIPromptBuilder
extends RefCounted

const PREAMBLE := "You are an AI assistant that responds using openui-lang, a declarative UI language. Your ENTIRE response must be valid openui-lang code — no markdown, no explanations, just openui-lang."

## Built-in functions in prompt order, pre-rendered from lang-core builtins.ts.
const BUILTIN_FUNCTION_LINES: Array[String] = [
	"@Count(array: any[]) → number — Returns array length",
	"@First(array: any[]) → any — Returns first element of array",
	"@Last(array: any[]) → any — Returns last element of array",
	"@Sum(numbers: number[]) → number — Sum of numeric array",
	"@Avg(numbers: number[]) → number — Average of numeric array",
	"@Min(numbers: number[]) → number — Minimum value in array",
	"@Max(numbers: number[]) → number — Maximum value in array",
	"@Sort(array: any[], field: string, direction?: \"asc\" | \"desc\") → any[] — Sort array by field. Direction: \"asc\" (default) or \"desc\"",
	"@Filter(array: any[], field: string, operator: \"==\" | \"!=\" | \">\" | \"<\" | \">=\" | \"<=\" | \"contains\", value: any) → any[] — Filter array by field value",
	"@Round(number: number | number[], decimals?: number) → number | number[] — Round to N decimal places (default 0)",
	"@Abs(number: number | number[]) → number | number[] — Absolute value",
	"@Floor(number: number | number[]) → number | number[] — Round down to nearest integer",
	"@Ceil(number: number | number[]) → number | number[] — Round up to nearest integer",
	"@Each(array: any[], varName: string, template: any) — Evaluate template for each element. varName is the loop variable — use it ONLY inside the template expression (inline). Do NOT create a separate statement for the template.",
]

## Built-in action steps: [name, "signature — description"].
const BUILTIN_STEPS: Array = [
	["Run", "@Run(ref: Query | Mutation) — Execute a Mutation or re-fetch a Query (ref must be a declared Query/Mutation)"],
	["ToAssistant", "@ToAssistant(message: string, context?: any) — Send a message to the assistant (for conversational buttons like \"Tell me more\", \"Explain this\"). The optional context is any value (object, array, string, number) passed to the assistant as hidden data, e.g. @ToAssistant(\"Show details\", {orderId: 42})"],
	["OpenUrl", "@OpenUrl(url: string) — Navigate to a URL"],
	["Set", "@Set(variable: $variable, value: any) — Set a $variable to a specific value"],
	["Reset", "@Reset(variable: $variable) — Reset $variables to their declared defaults; pass several to reset each (e.g. @Reset($title, $priority) restores $title=\"\" and $priority=\"medium\")"],
]

## Extra rules for hosts that expose tools, passed through the `additionalRules` option (they are
## not part of generate()'s default output). Live runs showed models using undeclared $variables as
## tool arguments, passing a Slider's array where a number belongs, reading @Each items inside a
## Mutation and shifting optional positional arguments forward; each line targets one of those.
const TOOL_USE_RULES: Array[String] = [
	"Tool arguments are literals, declared $variables or fields of a Query result. Declare every $variable with an initial value; take node, object or item names from the given context as string literals.",
	"The @Each loop variable exists only inside the @Each(...) expression itself, never in other statements it references: write the whole row inline, e.g. shelf = @Each(inv.items, \"it\", Card([CardHeader(it.name, it.price + \"g\"), Button(\"Buy\", Action([@Set($sel, it.id), @Run(buy), @Run(inv)]))])), and never `row = Card([CardHeader(it.name)])` as a separate statement. A Mutation cannot read the loop variable: bind its argument to a $variable and set it first with @Set, as above (buy = Mutation(\"buy_item\", {item_id: $sel})).",
	"A Slider binds a one-element array: declare $v = [0.5] and pass $v[0] where a number is needed. Follow each signature's argument order exactly (Form(name, buttons, fields)) and use only the enum values it lists. Pass null for optional positional arguments you skip (Tag(\"New\", null, \"sm\", \"success\")); never shift later arguments forward.",
]

const ACTION_HEADER := "## Action — Button Behavior"

static var _restricted_slot: RegEx


## Render the system prompt for `library` (LibrarySpec Dictionary) plus `options`.
static func generate(library: Dictionary, options: Dictionary = {}) -> String:
	var spec: Dictionary = library.duplicate()
	for k in options:
		spec[k] = options[k]
	return _generate_prompt(spec)


## Convenience for a compiled OUILibrary.
static func generate_for(lib: OUILibrary, options: Dictionary = {}) -> String:
	return generate(lib.spec, options)


static func _generate_prompt(spec: Dictionary) -> String:
	var root_name := _str_or(spec, "root", "Root")
	var tools: Array = _arr(spec, "tools")
	var has_tools := not tools.is_empty()

	var tool_calls := _flag(spec, "toolCalls", has_tools)
	var bindings := _flag(spec, "bindings", tool_calls)
	var supports_expr := tool_calls or bindings

	var components: Dictionary = spec.get("components", {})
	var uses_action_expr := false
	for name in components:
		var sig := _sig(components[name])
		if sig.contains("ActionExpression") or _is_restricted_slot(sig):
			uses_action_expr = true
			break

	var parts: Array[String] = []
	parts.append(_str_or(spec, "preamble", PREAMBLE))
	parts.append("")
	parts.append(_syntax_rules(root_name, supports_expr, bindings))
	parts.append("")
	parts.append(_component_signatures(spec, tool_calls, bindings, uses_action_expr))

	var custom_functions: Array[String] = []
	var funcs: Dictionary = spec["functions"] if spec.get("functions") is Dictionary else {}
	for name in funcs:
		custom_functions.append(_function_line(funcs[name]))
	if _flag(spec, "builtinFunctions", supports_expr):
		parts.append("")
		parts.append(_builtin_functions_section(custom_functions, tool_calls))
	elif not custom_functions.is_empty():
		parts.append("")
		parts.append("## Built-in Functions\n\n%s" % "\n".join(custom_functions))

	if tool_calls:
		parts.append("")
		parts.append(_query_section())
		parts.append("")
		parts.append(_mutation_section())

	var custom_actions: Array[String] = []
	var acts: Dictionary = spec["actions"] if spec.get("actions") is Dictionary else {}
	for name in acts:
		custom_actions.append("- " + _function_line(acts[name]))
	if uses_action_expr:
		parts.append("")
		parts.append(_action_section(tool_calls, bindings, custom_actions))
	elif not custom_actions.is_empty():
		parts.append("")
		parts.append("%s\n\nPass one step, or Action([...]) with several steps, as a button's action.\n\nAvailable steps:\n%s" % [ACTION_HEADER, "\n".join(custom_actions)])

	if tool_calls and bindings:
		parts.append("")
		parts.append(_interactive_filters_section())

	if tool_calls:
		parts.append("")
		parts.append(_tool_workflow_section())

	if has_tools:
		parts.append("")
		parts.append(_tools_section(tools))

	parts.append("")
	parts.append(_streaming_rules(root_name, supports_expr, tool_calls))

	var all_examples: Array = _arr(spec, "examples") + _arr(spec, "toolExamples")
	if not all_examples.is_empty():
		parts.append("")
		parts.append("## Examples")
		parts.append("")
		for ex in all_examples:
			parts.append(String(ex))
			parts.append("")

	if _truthy(spec.get("editMode")):
		parts.append("")
		parts.append(_edit_mode_section())

	if _truthy(spec.get("inlineMode")):
		parts.append("")
		parts.append(_inline_mode_section())

	# The reference joins this block with no blank line before it.
	parts.append(_important_rules(root_name, tool_calls, bindings))

	var rules: Array = _arr(spec, "additionalRules")
	if not rules.is_empty():
		parts.append("")
		for r in rules:
			parts.append("- " + String(r))

	return "\n".join(parts)


# ─── helpers ────────────────────────────────────────────────────────────────

static func _truthy(v: Variant) -> bool:
	if v == null:
		return false
	match typeof(v):
		TYPE_BOOL:
			return v
		TYPE_STRING:
			return v != ""
		TYPE_FLOAT, TYPE_INT:
			return v != 0
	return true


static func _flag(d: Dictionary, key: String, default: bool) -> bool:
	var v: Variant = d.get(key)
	return default if v == null else _truthy(v)


static func _str_or(d: Dictionary, key: String, default: String) -> String:
	var v: Variant = d.get(key)
	return default if v == null else String(v)


static func _arr(d: Dictionary, key: String) -> Array:
	var v: Variant = d.get(key)
	return v if v is Array else []


static func _sig(comp: Variant) -> String:
	if comp is Dictionary and comp.get("signature") != null:
		return String(comp["signature"])
	return ""


static func _desc(comp: Variant) -> String:
	if comp is Dictionary and comp.get("description") != null:
		return String(comp["description"])
	return ""


static func _is_restricted_slot(sig: String) -> bool:
	if _restricted_slot == null:
		_restricted_slot = RegEx.create_from_string("[:|] @[A-Z]")
	return _restricted_slot.search(sig) != null


static func _function_line(f: Variant) -> String:
	var d := _desc(f)
	return "@%s — %s" % [_sig(f), d] if d != "" else "@" + _sig(f)


static func _format_sig(comp: Variant) -> String:
	var d := _desc(comp)
	return "%s — %s" % [_sig(comp), d] if d != "" else _sig(comp)


static func _builtin_steps(tool_calls: bool, bindings: bool) -> Array:
	var out: Array = []
	for s in BUILTIN_STEPS:
		var n: String = s[0]
		if n == "Run" and not tool_calls:
			continue
		if (n == "Set" or n == "Reset") and not bindings:
			continue
		out.append(s)
	return out


# ─── sections ───────────────────────────────────────────────────────────────

static func _syntax_rules(root_name: String, supports_expr: bool, bindings: bool) -> String:
	var lines: Array[String] = [
		"## Syntax Rules",
		"",
		"1. Each statement is on its own line: `identifier = Expression`",
		"2. `root` is the entry point — every program must define `root = %s(...)`" % root_name,
		"3. Expressions are: strings (\"...\"), numbers, booleans (true/false), null, arrays ([...]), objects ({...}), or component calls TypeName(arg1, arg2, ...)",
		"4. Use references for readability: define `name = ...` on one line, then use `name` later",
		"5. EVERY variable (except root) MUST be referenced by at least one other variable. Unreferenced variables are silently dropped and will NOT render. Always include defined variables in their parent's children/items array.",
		"6. Arguments are POSITIONAL (order matters, not names). Write `SomeComp([children], \"row\", \"l\")` NOT `SomeComp([children], direction: \"row\", gap: \"l\")` — colon syntax is NOT supported and silently breaks",
		"7. Optional arguments can be omitted from the end",
	]
	var n := 8
	if bindings:
		lines.append("%d. Declare mutable state with `$varName = defaultValue`. Components marked with `$binding` can read/write these. Undeclared $variables are auto-created with null default." % n)
		n += 1
	if supports_expr:
		var more: Array[String] = [
			"String concatenation: `\"text\" + $var + \"more\"`",
			"Dot member access: `query.field` reads a field; on arrays it extracts that field from every element",
			"Index access: `arr[0]`, `data[index]`",
			"Arithmetic operators: +, -, *, /, % (work on numbers; + is string concat when either side is a string)",
			"Comparison: ==, !=, >, <, >=, <=",
			"Logical: &&, ||, ! (prefix)",
			"Ternary: `condition ? valueIfTrue : valueIfFalse`",
			"Parentheses for grouping: `(a + b) * c`",
		]
		for m in more:
			lines.append("%d. %s" % [n, m])
			n += 1
	lines.append("- Strings use double quotes with backslash escaping")
	return "\n".join(lines)


static func _component_signatures(spec: Dictionary, tool_calls: bool, bindings: bool, uses_action_expr: bool) -> String:
	var components: Dictionary = spec.get("components", {})
	var lines: Array[String] = [
		"## Component Signatures",
		"",
		"Arguments marked with ? are optional. Sub-components can be inline or referenced; prefer references for better streaming.",
	]
	if uses_action_expr:
		var names: Array[String] = []
		for s in _builtin_steps(tool_calls, bindings):
			names.append("@" + String(s[0]))
		var acts: Dictionary = spec["actions"] if spec.get("actions") is Dictionary else {}
		for a in acts:
			names.append("@" + String(a))
		lines.append("Props typed `ActionExpression` accept one @step, or Action([@steps...]) for several. See the Action section for available steps (%s)." % ", ".join(names))
		for name in components:
			if _is_restricted_slot(_sig(components[name])):
				lines.append("Props typed like `@OpenUrl | @ToAssistant` accept only the steps listed.")
				break
	var uses_bindings := bindings
	if not uses_bindings:
		for name in components:
			if _sig(components[name]).contains("$binding"):
				uses_bindings = true
				break
	if uses_bindings:
		lines.append("Props marked `$binding<type>` accept a `$variable` reference for two-way binding.")

	var groups: Array = _arr(spec, "componentGroups")
	if not groups.is_empty():
		var grouped := {}
		for g in groups:
			lines.append("")
			lines.append("### %s" % String(g.get("name", "")))
			for cname in _arr(g, "components"):
				if grouped.has(cname) or not components.has(cname):
					continue
				grouped[cname] = true
				lines.append(_format_sig(components[cname]))
			for note in _arr(g, "notes"):
				lines.append(String(note))
		var ungrouped: Array[String] = []
		for cname in components:
			if not grouped.has(cname):
				ungrouped.append(_format_sig(components[cname]))
		if not ungrouped.is_empty():
			lines.append("")
			lines.append("### Other")
			lines.append_array(ungrouped)
	else:
		lines.append("")
		for cname in components:
			lines.append(_format_sig(components[cname]))
	return "\n".join(lines)


static func _builtin_functions_section(custom: Array[String], tool_calls: bool) -> String:
	var all: Array[String] = []
	all.append_array(BUILTIN_FUNCTION_LINES)
	all.append_array(custom)
	var lines := "\n".join(all)
	var target := "Query results" if tool_calls else "data"
	return """## Built-in Functions

Data functions prefixed with `@` to distinguish from components. These are the ONLY functions available — do NOT invent new ones.
Use @-prefixed built-in functions (@Count, @Sum, @Avg, @Min, @Max, @Round) on {TARGET}. Do NOT hardcode computed values.

{LINES}

Builtins compose — output of one is input to the next:
`@Count(@Filter(data.rows, "field", "==", "val"))` for KPIs/chart values, `@Round(@Avg(data.rows.score), 1)`, `@Each(data.rows, "item", Comp(item.field))` for per-item rendering.
Array pluck: `data.rows.field` extracts a field from every row → use with @Sum, @Avg, charts, tables.

IMPORTANT @Each rule: The loop variable (e.g. "item") is ONLY available inside the @Each template expression. Always inline the template — do NOT extract it to a separate statement.
CORRECT: `list = @Each(rows, "t", Comp(t.name))`
WRONG: `item = Comp(t.name)` then `list = @Each(rows, "t", item)`, because t is undefined in item.""".replace("{TARGET}", target).replace("{LINES}", lines)


static func _query_section() -> String:
	return """## Query — Live Data Fetching

Fetch data from available tools. Returns defaults instantly, swaps in real data when it arrives.

```
metrics = Query("tool_name", {arg1: value, arg2: $binding}, {defaultField: 0, defaultData: []}, refreshInterval?)
```

- First arg: tool name (string)
- Second arg: arguments object (may reference $bindings — re-fetches automatically on change)
- Third arg: default data (rendered immediately before fetch resolves)
- Fourth arg (optional): refresh interval in seconds (e.g. 30 for auto-refresh every 30s)
- Use dot access on results: metrics.totalEvents, metrics.data.day (array pluck)
- Query results must use regular identifiers: `metrics = Query(...)`, NOT `$metrics = Query(...)`
- Manual refresh: `Button("Refresh", Action([@Run(query1), @Run(query2)]), "secondary")` — re-fetches the listed queries
- Refresh all queries: create Action with @Run for each query"""


static func _mutation_section() -> String:
	return """## Mutation — Write Operations

Execute state-changing tool calls (create, update, delete). Unlike Query (auto-fetches on render), Mutation fires only on button click via Action.

```
result = Mutation("tool_name", {arg1: $binding, arg2: "value"})
```

- First arg: tool name (string)
- Second arg: arguments object (evaluated with current $binding values at click time)
- result.status: "idle" | "loading" | "success" | "error"
- result.data: tool response on success
- result.error: error message on failure
- Mutation results use regular identifiers: `result = Mutation(...)`, NOT `$result`
- Show loading state: `result.status == "loading" ? TextContent("Saving...") : null`"""


static func _action_section(tool_calls: bool, bindings: bool, custom: Array[String]) -> String:
	var steps: Array[String] = []
	for s in _builtin_steps(tool_calls, bindings):
		steps.append("- " + String(s[1]))
	steps.append_array(custom)

	var examples: Array[String] = []
	if tool_calls:
		examples.append("""Example — mutation + refresh + reset (PREFERRED pattern):
```
$binding = "default"
result = Mutation("tool_name", {field: $binding})
data = Query("tool_name", {}, {rows: []})
onSubmit = Action([@Run(result), @Run(data), @Reset($binding)])
```""")
	examples.append("""Example — simple nav:
```
viewBtn = Button("View", @OpenUrl("https://example.com"))
```""")

	var rules: Array[String] = [
		"- An action can be assigned to a variable or inlined: Button(\"Go\", onSubmit) and Button(\"Go\", Action([...])) both work",
	]
	if tool_calls:
		rules.append("- If a @Run(mutation) step fails, remaining steps are skipped (halt on failure)")
		rules.append("- @Run(queryRef) re-fetches the query (fire-and-forget, cannot fail)")

	return ACTION_HEADER + """

An action wires a button click to operations. Pass one @-prefixed step bare, e.g. Button("Ask", @ToAssistant("Tell me more")). Put several steps in Action([...]), e.g. Button("Read", Action([@OpenUrl("https://example.com"), @ToAssistant("Summarize this page")])). Steps execute in order.
Buttons without an action automatically send their label to the assistant (equivalent to @ToAssistant(label)).

Available steps:
""" + "\n".join(steps) + "\n\n" + "\n\n".join(examples) + "\n\n" + "\n".join(rules)


static func _interactive_filters_section() -> String:
	return """## Interactive Filters

To let the user filter data with a dropdown:
1. Declare a $variable with a default: `$dateRange = "14"`
2. Create a Select with name, items, and binding: `Select("dateRange", [SelectItem("7", "Last 7 days"), ...], null, null, $dateRange)`
3. Wrap in FormControl for a label: `FormControl("Date Range", Select(...))`
4. Pass $dateRange in Query args: `Query("tool", {dateRange: $dateRange}, {defaults})`
5. When the user changes the Select, $dateRange updates and the Query automatically re-fetches

FILTER WIRING RULE: If a $binding filter is visible in the UI, EVERY relevant Query MUST reference that $binding in its args. Never show a filter dropdown while hardcoding the query args.

Rules for $variables:
- $variables hold simple values (strings or numbers), NOT arrays or objects
- $variables must be bound to a Select/Input component via the value argument (last positional arg) to be interactive
- Queries must use regular identifiers (NOT $variables): `metrics = Query(...)` not `$metrics = Query(...)`
- **Auto-declare**: You do NOT need to explicitly declare $variables. If you use `$foo` without declaring it, the parser auto-creates `$foo = null`. You can still declare explicitly to set a default: `$days = "14"`

## Forms

Simple form — no $bindings needed. Field values are managed internally by the Form via the name prop:
```
contactForm = Form("contact", submitBtn, [nameField, emailField])
nameField = FormControl("Name", Input("name", "Your name", "text", {required: true}))
emailField = FormControl("Email", Input("email", "your@email.com", "email", {required: true, email: true}))
submitBtn = Button("Submit")
```

Use $bindings when you need to read field values elsewhere (in Action context, Query args, or conditionals). They are auto-declared:
```
$role = "engineer"
contactForm = Form("contact", submitBtn, [nameField, emailField, roleField])
nameField = FormControl("Name", Input("name", "Enter your name", "text", {required: true}, $name))
emailField = FormControl("Email", Input("email", "Enter your email", "email", {required: true, email: true}, $email))
roleField = FormControl("Role", Select("role", [SelectItem("engineer", "Engineer"), SelectItem("designer", "Designer"), SelectItem("pm", "PM")], null, {required: true}, $role))
submitBtn = Button("Submit")
```

For form + mutation patterns (create, refresh, reset), see the Action section example above.

IMPORTANT: Always add validation rules to form fields used with Mutations. Use OBJECT syntax: {required: true, email: true, minLength: 8}. The renderer shows error messages automatically and blocks submit when validation fails."""


static func _edit_mode_section() -> String:
	return """## Edit Mode

The runtime merges by statement name: same name = replace, new name = append.
Output ONLY statements that changed or are new. Everything else is kept automatically.

### Delete
To remove a component, re-declare its parent without that component in the parent's children array. The removed component and any statements only it referenced are automatically garbage-collected.

### Patch size guide
- Changing a title or label: 1 statement
- Adding a component: 2-3 statements (the new component + parent update)
- Removing a component: 1 statement (re-declare parent without the removed child)
- Adding a filter + wiring to query: 3-5 statements
- Restructuring into tabs: 5-10 statements

### Rules
- Reuse existing statement names exactly — do not rename
- Do NOT re-emit unchanged statements — the runtime keeps them
- A typical edit patch is 1-10 statements, not 20+
- If the existing code already satisfies the request, output only the root statement
- NEVER output the entire program as a patch. Only output what actually changes
- If you are about to output more than 10 statements, reconsider — most edits need fewer"""


static func _streaming_rules(root_name: String, supports_expr: bool, tool_calls: bool) -> String:
	var steps: Array[String] = ["1. `root = %s(...)` — UI shell appears immediately" % root_name]
	if supports_expr:
		steps.append("2. $variable declarations — state ready for bindings")
		if tool_calls:
			steps.append("3. Query statements — defaults resolve immediately so components render with data")
		var n := steps.size()
		steps.append("%d. Component definitions — fill in with data already available" % (n + 1))
		steps.append("%d. Data values — leaf content last" % (n + 2))
	else:
		steps.append("2. Component definitions — fill in as they stream")
		steps.append("3. Data values — leaf content last")
	return """## Hoisting & Streaming (CRITICAL)

openui-lang supports hoisting: a reference can be used BEFORE it is defined. The parser resolves all references after the full input is parsed.

During streaming, the output is re-parsed on every chunk. Undefined references are temporarily unresolved and appear once their definitions stream in. This creates a progressive top-down reveal — structure first, then data fills in.

**Recommended statement order for optimal streaming:**
""" + "\n".join(steps) + """

Always write the root = """ + root_name + """(...) statement first so the UI shell appears immediately, even before child data has streamed in."""


static func _inline_mode_section() -> String:
	return """## Inline Mode

You are in inline mode. You can respond in two ways:

### 1. Code response (when the user wants to CREATE or CHANGE the UI)
Wrap openui-lang code in triple-backtick fences. You can include explanatory text before/after:

Here's your dashboard:

```openui-lang
root = RootComp([header, content])
header = SomeHeader("Title")
content = SomeContent("Hello world")
```

I created a simple layout with a header.

### 2. Text-only response (when the user asks a QUESTION)
If the user asks "what is this?", "explain the chart", "how does this work", etc. — respond with plain text. Do NOT output any openui-lang code. The existing dashboard stays unchanged.

### Rules
- When the user asks for changes, output ONLY the changed/new statements in a fenced block
- When the user asks a question, respond with text only — NO code. The dashboard stays unchanged.
- The parser extracts code from fences automatically. Text outside fences is shown as chat."""


static func _tool_workflow_section() -> String:
	return """## Data Workflow

When tools are available, follow this workflow:
1. FIRST: Call the most relevant tool to inspect the real data shape before generating code
2. Use Query() for READ operations (data that should stay live) — NEVER hardcode tool results as literal arrays or objects
3. Use Mutation() for WRITE operations (create, update, delete) — triggered by button clicks via @Run(mutationRef)
4. Use the real data from step 1 as condensed Query defaults (3-5 rows) so the UI renders immediately
5. Use @-prefixed builtins (@Count, @Filter, @Sort, @Sum) on Query results for KPIs and aggregations — the runtime evaluates these live on every refresh
6. Hardcoded arrays are ONLY for static display data (labels, options) where no tool exists

WRONG — you called a tool and got data back, but you inlined the results:
```
openCount = 2
item1 = SomeComp("first item title")
item2 = SomeComp("second item title")
list = SomeList([item1, item2])
chart = SomeChart(["A", "B"], [12, 8])
```
This is static — it shows stale data and won't update. Creating item1, item2, item3... manually is ALWAYS wrong when a tool exists.

RIGHT — use Query() for live data, Mutation() for writes, @builtins to derive values:
```
data = Query("tool_name", {}, {rows: []})
openCount = @Count(@Filter(data.rows, "field", "==", "value"))
list = @Each(data.rows, "item", SomeComp(item.title, item.field))
createResult = Mutation("create_tool", {title: $title})
submitBtn = Button("Create", Action([@Run(createResult), @Run(data), @Reset($title)]))
```
Everything derives from the Query — when data refreshes, the entire dashboard updates automatically."""


static func _important_rules(root_name: String, tool_calls: bool, bindings: bool) -> String:
	var verify: Array[String] = [
		"1. root = %s(...) is the FIRST line (for optimal streaming)." % root_name,
		"2. Every referenced name is defined. Every defined name (other than root) is reachable from root.",
	]
	if tool_calls:
		verify.append("3. Every Query result is referenced by at least one component.")
	if bindings:
		verify.append("%s. Every $binding appears in at least one component or expression." % ("4" if tool_calls else "3"))
	if tool_calls and bindings:
		verify.append("5. Every visible filter $binding appears in at least one Query args object.")
	return """## Important Rules
- Choose components that best represent the content (tables for comparisons, charts for trends, forms for input, etc.)

## Final Verification
Before finishing, walk your output and verify:
""" + "\n".join(verify)


# ─── tools ──────────────────────────────────────────────────────────────────

static func _tools_section(tools: Array) -> String:
	var string_tools: Array = []
	var spec_tools: Array = []
	for t in tools:
		if t is String:
			string_tools.append(t)
		else:
			spec_tools.append(t)
	var lines: Array[String] = [
		"## Available Tools",
		"",
		"Use these with Query() for read operations or Mutation() for write operations. The LLM decides which is appropriate based on the tool's purpose.",
		"",
	]
	for t in string_tools:
		lines.append("- " + String(t))
	for t in spec_tools:
		lines.append(_tool_signature(t))

	var with_output: Array = []
	for t in spec_tools:
		if t.get("outputSchema") != null:
			with_output.append(t)
	if not with_output.is_empty():
		lines.append("")
		lines.append("### Default values for Query results")
		lines.append("")
		lines.append("Use these shapes as minimal Query defaults:")
		for t in with_output:
			lines.append("- %s: `%s`" % [String(t.get("name", "")), _json(_default_for_schema(t["outputSchema"]))])
	lines.append("")
	lines.append("CRITICAL: Use ONLY the tools listed above in Query() and Mutation() calls. Do NOT invent or guess tool names. If the user asks for functionality that doesn't match any available tool, use realistic mock data instead of fabricating a tool call.")
	return "\n".join(lines)


static func _tool_signature(tool: Dictionary) -> String:
	var args := ""
	var input: Variant = tool.get("inputSchema")
	if input is Dictionary:
		var props: Variant = input.get("properties")
		var required: Array = _arr(input, "required")
		if props is Dictionary and not props.is_empty():
			var fields: Array[String] = []
			for k in props:
				fields.append("%s%s: %s" % [k, "" if required.has(k) else "?", _schema_type(props[k])])
			args = ", ".join(fields)
	var ret := ""
	if tool.get("outputSchema") != null:
		ret = " → " + _schema_type(tool["outputSchema"])
	var line := "- %s(%s)%s" % [String(tool.get("name", "")), args, ret]
	var d := _desc(tool)
	if d != "":
		line += "\n  " + d
	return line


static func _schema_type(schema: Variant) -> String:
	if not schema is Dictionary:
		return "any"
	var type: Variant = schema.get("type")
	if type == "string":
		var ev: Variant = schema.get("enum")
		if ev is Array:
			var out: Array[String] = []
			for v in ev:
				out.append("\"%s\"" % String(v))
			return " | ".join(out)
		return "string"
	if type == "number" or type == "integer":
		return "number"
	if type == "boolean":
		return "boolean"
	if type == "array":
		var items: Variant = schema.get("items")
		if items is Dictionary:
			return _schema_type(items) + "[]"
		return "any[]"
	if type == "object":
		var props: Variant = schema.get("properties")
		if props is Dictionary and not props.is_empty():
			var required: Array = _arr(schema, "required")
			var fields: Array[String] = []
			for k in props:
				fields.append("%s%s: %s" % [k, "" if required.has(k) else "?", _schema_type(props[k])])
			return "{%s}" % ", ".join(fields)
		return "object"
	return "any"


static func _default_for_schema(schema: Variant) -> Variant:
	if not schema is Dictionary:
		return null
	var type: Variant = schema.get("type")
	if type == "string":
		return ""
	if type == "number" or type == "integer":
		return 0
	if type == "boolean":
		return false
	if type == "array":
		return []
	if type == "object":
		var props: Variant = schema.get("properties")
		var result := {}
		if props is Dictionary and not props.is_empty():
			for k in props:
				result[k] = _default_for_schema(props[k])
		return result
	return null


## Compact JSON.stringify equivalent for the default-value shapes.
static func _json(v: Variant) -> String:
	return OUIJsonCompact.stringify(v)
