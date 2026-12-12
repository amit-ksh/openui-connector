"""System prompt generator: a port of lang-core's generateSystemPrompt
(packages/lang-core/src/parser/prompt.ts, MIT, thesysdev/openui).
Output is byte-identical to the reference for the same LibrarySpec and options
(see blender/tests/run_prompt.py and godot/tests/golden/).

    text = generate(library_spec_dict, {"editMode": True})

`library` is the LibrarySpec JSON (components with pre-built signatures,
optional componentGroups, functions, actions, root). `options` uses the same
camelCase keys as the reference: tools, editMode, inlineMode, toolCalls,
bindings, builtinFunctions, preamble, examples, toolExamples, additionalRules.
As in the reference, options override same-named keys of the library.
"""
from __future__ import annotations

import re
from typing import Any

from . import _prompt_texts as TX
from .json_compact import stringify as _json

PREAMBLE = ("You are an AI assistant that responds using openui-lang, a declarative UI language. Your ENTIRE "
            "response must be valid openui-lang code — no markdown, no explanations, just openui-lang.")

# Extra rules for hosts that expose tools, passed through the `additionalRules` option (not part of
# generate()'s default output). Live runs showed models using undeclared $variables as tool
# arguments, passing a Slider's array where a number belongs, reading @Each items inside a Mutation
# and shifting optional positional arguments forward; each line targets one of those.
TOOL_USE_RULES = [
    "Tool arguments are literals, declared $variables or fields of a Query result. Declare every $variable with an initial value; take node, object or item names from the given context as string literals.",
    "The @Each loop variable exists only inside the @Each(...) expression itself, never in other statements it references: write the whole row inline, e.g. shelf = @Each(inv.items, \"it\", Card([CardHeader(it.name, it.price + \"g\"), Button(\"Buy\", Action([@Set($sel, it.id), @Run(buy), @Run(inv)]))])), and never `row = Card([CardHeader(it.name)])` as a separate statement. A Mutation cannot read the loop variable: bind its argument to a $variable and set it first with @Set, as above (buy = Mutation(\"buy_item\", {item_id: $sel})).",
    "A Slider binds a one-element array: declare $v = [0.5] and pass $v[0] where a number is needed. Follow each signature's argument order exactly (Form(name, buttons, fields)) and use only the enum values it lists. Pass null for optional positional arguments you skip (Tag(\"New\", null, \"sm\", \"success\")); never shift later arguments forward.",
]

# Built-in functions in prompt order, pre-rendered from lang-core builtins.ts.
BUILTIN_FUNCTION_LINES = [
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

# Built-in action steps: (name, "signature — description").
BUILTIN_STEPS = [
    ("Run", "@Run(ref: Query | Mutation) — Execute a Mutation or re-fetch a Query (ref must be a declared Query/Mutation)"),
    ("ToAssistant", "@ToAssistant(message: string, context?: any) — Send a message to the assistant (for conversational buttons like \"Tell me more\", \"Explain this\"). The optional context is any value (object, array, string, number) passed to the assistant as hidden data, e.g. @ToAssistant(\"Show details\", {orderId: 42})"),
    ("OpenUrl", "@OpenUrl(url: string) — Navigate to a URL"),
    ("Set", "@Set(variable: $variable, value: any) — Set a $variable to a specific value"),
    ("Reset", "@Reset(variable: $variable) — Reset $variables to their declared defaults; pass several to reset each (e.g. @Reset($title, $priority) restores $title=\"\" and $priority=\"medium\")"),
]

ACTION_HEADER = "## Action — Button Behavior"

_RESTRICTED_SLOT = re.compile(r"[:|] @[A-Z]")


def generate(library: dict, options: dict | None = None) -> str:
    """Render the system prompt for `library` (LibrarySpec dict) plus `options`."""
    spec = dict(library)
    for k, v in (options or {}).items():
        spec[k] = v
    return _generate_prompt(spec)


def generate_for(lib: Any, options: dict | None = None) -> str:
    """Convenience for a compiled core.library.Library."""
    return generate(lib.spec, options)


def _generate_prompt(spec: dict) -> str:
    root_name = _str_or(spec, "root", "Root")
    tools = _arr(spec, "tools")
    has_tools = len(tools) > 0

    tool_calls = _flag(spec, "toolCalls", has_tools)
    bindings = _flag(spec, "bindings", tool_calls)
    supports_expr = tool_calls or bindings

    components = spec.get("components", {})
    uses_action_expr = False
    for comp in components.values():
        sig = _sig(comp)
        if "ActionExpression" in sig or _is_restricted_slot(sig):
            uses_action_expr = True
            break

    parts: list[str] = []
    parts.append(_str_or(spec, "preamble", PREAMBLE))
    parts.append("")
    parts.append(_syntax_rules(root_name, supports_expr, bindings))
    parts.append("")
    parts.append(_component_signatures(spec, tool_calls, bindings, uses_action_expr))

    funcs = spec["functions"] if isinstance(spec.get("functions"), dict) else {}
    custom_functions = [_function_line(f) for f in funcs.values()]
    if _flag(spec, "builtinFunctions", supports_expr):
        parts.append("")
        parts.append(_builtin_functions_section(custom_functions, tool_calls))
    elif custom_functions:
        parts.append("")
        parts.append("## Built-in Functions\n\n%s" % "\n".join(custom_functions))

    if tool_calls:
        parts.append("")
        parts.append(TX.QUERY_SECTION_1)
        parts.append("")
        parts.append(TX.MUTATION_SECTION_1)

    acts = spec["actions"] if isinstance(spec.get("actions"), dict) else {}
    custom_actions = ["- " + _function_line(a) for a in acts.values()]
    if uses_action_expr:
        parts.append("")
        parts.append(_action_section(tool_calls, bindings, custom_actions))
    elif custom_actions:
        parts.append("")
        parts.append("%s\n\nPass one step, or Action([...]) with several steps, as a button's action.\n\nAvailable steps:\n%s"
                     % (ACTION_HEADER, "\n".join(custom_actions)))

    if tool_calls and bindings:
        parts.append("")
        parts.append(TX.INTERACTIVE_FILTERS_SECTION_1)

    if tool_calls:
        parts.append("")
        parts.append(TX.TOOL_WORKFLOW_SECTION_1)

    if has_tools:
        parts.append("")
        parts.append(_tools_section(tools))

    parts.append("")
    parts.append(_streaming_rules(root_name, supports_expr, tool_calls))

    all_examples = _arr(spec, "examples") + _arr(spec, "toolExamples")
    if all_examples:
        parts.append("")
        parts.append("## Examples")
        parts.append("")
        for ex in all_examples:
            parts.append(str(ex))
            parts.append("")

    if _truthy(spec.get("editMode")):
        parts.append("")
        parts.append(TX.EDIT_MODE_SECTION_1)

    if _truthy(spec.get("inlineMode")):
        parts.append("")
        parts.append(TX.INLINE_MODE_SECTION_1)

    # The reference joins this block with no blank line before it.
    parts.append(_important_rules(root_name, tool_calls, bindings))

    rules = _arr(spec, "additionalRules")
    if rules:
        parts.append("")
        for r in rules:
            parts.append("- " + str(r))

    return "\n".join(parts)


# helpers

def _truthy(v: Any) -> bool:
    if v is None:
        return False
    if isinstance(v, bool):
        return v
    if isinstance(v, str):
        return v != ""
    if isinstance(v, (int, float)):
        return v != 0
    return True


def _flag(d: dict, key: str, default: bool) -> bool:
    v = d.get(key)
    return default if v is None else _truthy(v)


def _str_or(d: dict, key: str, default: str) -> str:
    v = d.get(key)
    return default if v is None else str(v)


def _arr(d: dict, key: str) -> list:
    v = d.get(key)
    return v if isinstance(v, list) else []


def _sig(comp: Any) -> str:
    if isinstance(comp, dict) and comp.get("signature") is not None:
        return str(comp["signature"])
    return ""


def _desc(comp: Any) -> str:
    if isinstance(comp, dict) and comp.get("description") is not None:
        return str(comp["description"])
    return ""


def _is_restricted_slot(sig: str) -> bool:
    return _RESTRICTED_SLOT.search(sig) is not None


def _function_line(f: Any) -> str:
    d = _desc(f)
    return "@%s — %s" % (_sig(f), d) if d != "" else "@" + _sig(f)


def _format_sig(comp: Any) -> str:
    d = _desc(comp)
    return "%s — %s" % (_sig(comp), d) if d != "" else _sig(comp)


def _builtin_steps(tool_calls: bool, bindings: bool) -> list:
    out = []
    for s in BUILTIN_STEPS:
        n = s[0]
        if n == "Run" and not tool_calls:
            continue
        if n in ("Set", "Reset") and not bindings:
            continue
        out.append(s)
    return out


# sections

def _syntax_rules(root_name: str, supports_expr: bool, bindings: bool) -> str:
    lines = [
        "## Syntax Rules",
        "",
        "1. Each statement is on its own line: `identifier = Expression`",
        "2. `root` is the entry point — every program must define `root = " + root_name + "(...)`",
        "3. Expressions are: strings (\"...\"), numbers, booleans (true/false), null, arrays ([...]), objects ({...}), or component calls TypeName(arg1, arg2, ...)",
        "4. Use references for readability: define `name = ...` on one line, then use `name` later",
        "5. EVERY variable (except root) MUST be referenced by at least one other variable. Unreferenced variables are silently dropped and will NOT render. Always include defined variables in their parent's children/items array.",
        "6. Arguments are POSITIONAL (order matters, not names). Write `SomeComp([children], \"row\", \"l\")` NOT `SomeComp([children], direction: \"row\", gap: \"l\")` — colon syntax is NOT supported and silently breaks",
        "7. Optional arguments can be omitted from the end",
    ]
    n = 8
    if bindings:
        lines.append(str(n) + ". Declare mutable state with `$varName = defaultValue`. Components marked with `$binding` can read/write these. Undeclared $variables are auto-created with null default.")
        n += 1
    if supports_expr:
        more = [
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
            lines.append(str(n) + ". " + m)
            n += 1
    lines.append("- Strings use double quotes with backslash escaping")
    return "\n".join(lines)


def _component_signatures(spec: dict, tool_calls: bool, bindings: bool, uses_action_expr: bool) -> str:
    components = spec.get("components", {})
    lines = [
        "## Component Signatures",
        "",
        "Arguments marked with ? are optional. Sub-components can be inline or referenced; prefer references for better streaming.",
    ]
    if uses_action_expr:
        names = ["@" + s[0] for s in _builtin_steps(tool_calls, bindings)]
        acts = spec["actions"] if isinstance(spec.get("actions"), dict) else {}
        for a in acts:
            names.append("@" + str(a))
        lines.append("Props typed `ActionExpression` accept one @step, or Action([@steps...]) for several. See the Action section for available steps (" + ", ".join(names) + ").")
        for comp in components.values():
            if _is_restricted_slot(_sig(comp)):
                lines.append("Props typed like `@OpenUrl | @ToAssistant` accept only the steps listed.")
                break
    uses_bindings = bindings
    if not uses_bindings:
        for comp in components.values():
            if "$binding" in _sig(comp):
                uses_bindings = True
                break
    if uses_bindings:
        lines.append("Props marked `$binding<type>` accept a `$variable` reference for two-way binding.")

    groups = _arr(spec, "componentGroups")
    if groups:
        grouped: dict = {}
        for g in groups:
            lines.append("")
            lines.append("### %s" % str(g.get("name", "")))
            for cname in _arr(g, "components"):
                if cname in grouped or cname not in components:
                    continue
                grouped[cname] = True
                lines.append(_format_sig(components[cname]))
            for note in _arr(g, "notes"):
                lines.append(str(note))
        ungrouped = [_format_sig(c) for n, c in components.items() if n not in grouped]
        if ungrouped:
            lines.append("")
            lines.append("### Other")
            lines.extend(ungrouped)
    else:
        lines.append("")
        for comp in components.values():
            lines.append(_format_sig(comp))
    return "\n".join(lines)


def _builtin_functions_section(custom: list, tool_calls: bool) -> str:
    lines = "\n".join(BUILTIN_FUNCTION_LINES + custom)
    target = "Query results" if tool_calls else "data"
    return TX.BUILTIN_FUNCTIONS_SECTION_1.replace("{TARGET}", target).replace("{LINES}", lines)


def _action_section(tool_calls: bool, bindings: bool, custom: list) -> str:
    steps = ["- " + s[1] for s in _builtin_steps(tool_calls, bindings)]
    steps.extend(custom)
    examples = []
    if tool_calls:
        examples.append(TX.ACTION_SECTION_1)
    examples.append(TX.ACTION_SECTION_2)
    rules = ["- An action can be assigned to a variable or inlined: Button(\"Go\", onSubmit) and Button(\"Go\", Action([...])) both work"]
    if tool_calls:
        rules.append("- If a @Run(mutation) step fails, remaining steps are skipped (halt on failure)")
        rules.append("- @Run(queryRef) re-fetches the query (fire-and-forget, cannot fail)")
    return (ACTION_HEADER + TX.ACTION_SECTION_3 + "\n".join(steps) + "\n\n" + "\n\n".join(examples) + "\n\n"
            + "\n".join(rules))


def _streaming_rules(root_name: str, supports_expr: bool, tool_calls: bool) -> str:
    steps = ["1. `root = %s(...)` — UI shell appears immediately" % root_name]
    if supports_expr:
        steps.append("2. $variable declarations — state ready for bindings")
        if tool_calls:
            steps.append("3. Query statements — defaults resolve immediately so components render with data")
        n = len(steps)
        steps.append("%d. Component definitions — fill in with data already available" % (n + 1))
        steps.append("%d. Data values — leaf content last" % (n + 2))
    else:
        steps.append("2. Component definitions — fill in as they stream")
        steps.append("3. Data values — leaf content last")
    return TX.STREAMING_RULES_1 + "\n".join(steps) + TX.STREAMING_RULES_2 + root_name + TX.STREAMING_RULES_3


def _important_rules(root_name: str, tool_calls: bool, bindings: bool) -> str:
    verify = [
        "1. root = %s(...) is the FIRST line (for optimal streaming)." % root_name,
        "2. Every referenced name is defined. Every defined name (other than root) is reachable from root.",
    ]
    if tool_calls:
        verify.append("3. Every Query result is referenced by at least one component.")
    if bindings:
        verify.append("%s. Every $binding appears in at least one component or expression." % ("4" if tool_calls else "3"))
    if tool_calls and bindings:
        verify.append("5. Every visible filter $binding appears in at least one Query args object.")
    return TX.IMPORTANT_RULES_1 + "\n".join(verify)


# tools

def _tools_section(tools: list) -> str:
    string_tools = [t for t in tools if isinstance(t, str)]
    spec_tools = [t for t in tools if not isinstance(t, str)]
    lines = [
        "## Available Tools",
        "",
        "Use these with Query() for read operations or Mutation() for write operations. The LLM decides which is appropriate based on the tool's purpose.",
        "",
    ]
    for t in string_tools:
        lines.append("- " + t)
    for t in spec_tools:
        lines.append(_tool_signature(t))
    with_output = [t for t in spec_tools if t.get("outputSchema") is not None]
    if with_output:
        lines.append("")
        lines.append("### Default values for Query results")
        lines.append("")
        lines.append("Use these shapes as minimal Query defaults:")
        for t in with_output:
            lines.append("- %s: `%s`" % (str(t.get("name", "")), _json(_default_for_schema(t["outputSchema"]))))
    lines.append("")
    lines.append("CRITICAL: Use ONLY the tools listed above in Query() and Mutation() calls. Do NOT invent or guess tool names. If the user asks for functionality that doesn't match any available tool, use realistic mock data instead of fabricating a tool call.")
    return "\n".join(lines)


def _tool_signature(tool: dict) -> str:
    args = ""
    inp = tool.get("inputSchema")
    if isinstance(inp, dict):
        props = inp.get("properties")
        required = _arr(inp, "required")
        if isinstance(props, dict) and props:
            args = ", ".join("%s%s: %s" % (k, "" if k in required else "?", _schema_type(v)) for k, v in props.items())
    ret = ""
    if tool.get("outputSchema") is not None:
        ret = " → " + _schema_type(tool["outputSchema"])
    line = "- %s(%s)%s" % (str(tool.get("name", "")), args, ret)
    d = _desc(tool)
    if d != "":
        line += "\n  " + d
    return line


def _schema_type(schema: Any) -> str:
    if not isinstance(schema, dict):
        return "any"
    t = schema.get("type")
    if t == "string":
        ev = schema.get("enum")
        if isinstance(ev, list):
            return " | ".join('"%s"' % str(v) for v in ev)
        return "string"
    if t in ("number", "integer"):
        return "number"
    if t == "boolean":
        return "boolean"
    if t == "array":
        items = schema.get("items")
        if isinstance(items, dict):
            return _schema_type(items) + "[]"
        return "any[]"
    if t == "object":
        props = schema.get("properties")
        if isinstance(props, dict) and props:
            required = _arr(schema, "required")
            return "{%s}" % ", ".join("%s%s: %s" % (k, "" if k in required else "?", _schema_type(v)) for k, v in props.items())
        return "object"
    return "any"


def _default_for_schema(schema: Any) -> Any:
    if not isinstance(schema, dict):
        return None
    t = schema.get("type")
    if t == "string":
        return ""
    if t in ("number", "integer"):
        return 0
    if t == "boolean":
        return False
    if t == "array":
        return []
    if t == "object":
        props = schema.get("properties")
        result: dict = {}
        if isinstance(props, dict) and props:
            for k, v in props.items():
                result[k] = _default_for_schema(v)
        return result
    return None
