// System prompt generator: a port of lang-core's generateSystemPrompt
// (packages/lang-core/src/parser/prompt.ts, MIT, thesysdev/openui). Output is
// byte-identical to the reference for the same LibrarySpec and options (see
// powershell/tests/Run-Prompt.ps1 and godot/tests/golden/).
//
// Options use the same camelCase keys as the reference: tools, editMode, inlineMode,
// toolCalls, bindings, builtinFunctions, preamble, examples, toolExamples,
// additionalRules. As in the reference, options override same-named keys of the library.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenUI.Net
{
    using OpenUI.Core;

    public static class PromptBuilder
    {
        private const string Preamble = "You are an AI assistant that responds using openui-lang, a declarative UI language. Your ENTIRE response must be valid openui-lang code \u2014 no markdown, no explanations, just openui-lang.";
        /// <summary>Extra rules for hosts that expose tools, passed through the additionalRules option (not part of the
        /// default output). Live runs showed models using undeclared $variables as tool arguments, passing a Slider's
        /// array where a number belongs, reading @Each items inside a Mutation and shifting optional positional
        /// arguments forward; each line targets one of those.</summary>
        public static readonly string[] ToolUseRules = new string[]
        {
            "Tool arguments are literals, declared $variables or fields of a Query result. Declare every $variable with an initial value; take node, object or item names from the given context as string literals.",
            "The @Each loop variable exists only inside the @Each(...) expression itself, never in other statements it references: write the whole row inline, e.g. shelf = @Each(inv.items, \"it\", Card([CardHeader(it.name, it.price + \"g\"), Button(\"Buy\", Action([@Set($sel, it.id), @Run(buy), @Run(inv)]))])), and never `row = Card([CardHeader(it.name)])` as a separate statement. A Mutation cannot read the loop variable: bind its argument to a $variable and set it first with @Set, as above (buy = Mutation(\"buy_item\", {item_id: $sel})).",
            "A Slider binds a one-element array: declare $v = [0.5] and pass $v[0] where a number is needed. Follow each signature's argument order exactly (Form(name, buttons, fields)) and use only the enum values it lists. Pass null for optional positional arguments you skip (Tag(\"New\", null, \"sm\", \"success\")); never shift later arguments forward."
        };

        private const string ActionHeader = "## Action \u2014 Button Behavior";
        private static readonly Regex RestrictedSlot = new Regex(@"[:|] @[A-Z]");

        public static string Generate(OMap library) { return Generate(library, null); }

        public static string Generate(OMap library, OMap options)
        {
            OMap spec = library.Clone();
            if (options != null) foreach (KeyValuePair<string, object> kv in options) spec.Set(kv.Key, kv.Value);
            return GeneratePrompt(spec);
        }

        public static string GenerateFor(Library lib, OMap options) { return Generate(lib.Spec, options); }

        private static string GeneratePrompt(OMap spec)
        {
            string rootName = StrOr(spec, "root", "Root");
            List<object> tools = Arr(spec, "tools");
            bool hasTools = tools.Count > 0;
            bool toolCalls = Flag(spec, "toolCalls", hasTools);
            bool bindings = Flag(spec, "bindings", toolCalls);
            bool supportsExpr = toolCalls || bindings;

            OMap components = spec.Get("components") as OMap ?? new OMap();
            bool usesActionExpr = false;
            foreach (KeyValuePair<string, object> kv in components)
            {
                string sig = Sig(kv.Value);
                if (sig.IndexOf("ActionExpression", StringComparison.Ordinal) >= 0 || IsRestrictedSlot(sig)) { usesActionExpr = true; break; }
            }

            List<string> parts = new List<string>();
            parts.Add(StrOr(spec, "preamble", Preamble));
            parts.Add("");
            parts.Add(SyntaxRules(rootName, supportsExpr, bindings));
            parts.Add("");
            parts.Add(ComponentSignatures(spec, toolCalls, bindings, usesActionExpr));

            List<string> customFunctions = new List<string>();
            OMap funcs = spec.Get("functions") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in funcs) customFunctions.Add(FunctionLine(kv.Value));
            if (Flag(spec, "builtinFunctions", supportsExpr))
            {
                parts.Add("");
                parts.Add(BuiltinFunctionsSection(customFunctions, toolCalls));
            }
            else if (customFunctions.Count > 0)
            {
                parts.Add("");
                parts.Add("## Built-in Functions\n\n" + string.Join("\n", customFunctions.ToArray()));
            }

            if (toolCalls)
            {
                parts.Add("");
                parts.Add(PromptTexts.T01);
                parts.Add("");
                parts.Add(PromptTexts.T02);
            }

            List<string> customActions = new List<string>();
            OMap acts = spec.Get("actions") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in acts) customActions.Add("- " + FunctionLine(kv.Value));
            if (usesActionExpr)
            {
                parts.Add("");
                parts.Add(ActionSection(toolCalls, bindings, customActions));
            }
            else if (customActions.Count > 0)
            {
                parts.Add("");
                parts.Add(ActionHeader + "\n\nPass one step, or Action([...]) with several steps, as a button's action.\n\nAvailable steps:\n" + string.Join("\n", customActions.ToArray()));
            }

            if (toolCalls && bindings)
            {
                parts.Add("");
                parts.Add(PromptTexts.T06);
            }
            if (toolCalls)
            {
                parts.Add("");
                parts.Add(PromptTexts.T12);
            }
            if (hasTools)
            {
                parts.Add("");
                parts.Add(ToolsSection(tools));
            }

            parts.Add("");
            parts.Add(StreamingRules(rootName, supportsExpr, toolCalls));

            List<object> allExamples = new List<object>(Arr(spec, "examples"));
            allExamples.AddRange(Arr(spec, "toolExamples"));
            if (allExamples.Count > 0)
            {
                parts.Add("");
                parts.Add("## Examples");
                parts.Add("");
                foreach (object ex in allExamples)
                {
                    parts.Add(Str(ex));
                    parts.Add("");
                }
            }

            if (Truthy(spec.Get("editMode")))
            {
                parts.Add("");
                parts.Add(PromptTexts.T07);
            }
            if (Truthy(spec.Get("inlineMode")))
            {
                parts.Add("");
                parts.Add(PromptTexts.T11);
            }

            // The reference joins this block with no blank line before it.
            parts.Add(ImportantRules(rootName, toolCalls, bindings));

            List<object> rules = Arr(spec, "additionalRules");
            if (rules.Count > 0)
            {
                parts.Add("");
                foreach (object r in rules) parts.Add("- " + Str(r));
            }
            return string.Join("\n", parts.ToArray());
        }

        // ---- helpers ------------------------------------------------------------------

        private static string Str(object v)
        {
            if (v == null) return "null";
            return Ecma.ToJsString(v);
        }

        private static bool Truthy(object v) { return Ecma.Truthy(v); }

        private static bool Flag(OMap d, string key, bool dflt)
        {
            object v = d.Get(key);
            return v == null ? dflt : Truthy(v);
        }

        private static string StrOr(OMap d, string key, string dflt)
        {
            object v = d.Get(key);
            return v == null ? dflt : Str(v);
        }

        private static List<object> Arr(OMap d, string key)
        {
            return d.Get(key) as List<object> ?? new List<object>();
        }

        private static string Sig(object comp)
        {
            OMap m = comp as OMap;
            return m != null && m.Get("signature") != null ? Str(m.Get("signature")) : "";
        }

        private static string Desc(object comp)
        {
            OMap m = comp as OMap;
            return m != null && m.Get("description") != null ? Str(m.Get("description")) : "";
        }

        private static bool IsRestrictedSlot(string sig) { return RestrictedSlot.IsMatch(sig); }

        private static string FunctionLine(object f)
        {
            string d = Desc(f);
            return d != "" ? "@" + Sig(f) + " \u2014 " + d : "@" + Sig(f);
        }

        private static string FormatSig(object comp)
        {
            string d = Desc(comp);
            return d != "" ? Sig(comp) + " \u2014 " + d : Sig(comp);
        }

        private static List<string[]> BuiltinStepsFor(bool toolCalls, bool bindings)
        {
            List<string[]> o = new List<string[]>();
            foreach (string[] s in PromptTexts.BuiltinSteps)
            {
                string n = s[0];
                if (n == "Run" && !toolCalls) continue;
                if ((n == "Set" || n == "Reset") && !bindings) continue;
                o.Add(s);
            }
            return o;
        }

        // ---- sections -----------------------------------------------------------------

        private static string SyntaxRules(string rootName, bool supportsExpr, bool bindings)
        {
            List<string> lines = new List<string>();
            lines.Add("## Syntax Rules");
            lines.Add("");
            lines.Add("1. Each statement is on its own line: `identifier = Expression`");
            lines.Add("2. `root` is the entry point \u2014 every program must define `root = " + rootName + "(...)`");
            lines.Add("3. Expressions are: strings (\"...\"), numbers, booleans (true/false), null, arrays ([...]), objects ({...}), or component calls TypeName(arg1, arg2, ...)");
            lines.Add("4. Use references for readability: define `name = ...` on one line, then use `name` later");
            lines.Add("5. EVERY variable (except root) MUST be referenced by at least one other variable. Unreferenced variables are silently dropped and will NOT render. Always include defined variables in their parent's children/items array.");
            lines.Add("6. Arguments are POSITIONAL (order matters, not names). Write `SomeComp([children], \"row\", \"l\")` NOT `SomeComp([children], direction: \"row\", gap: \"l\")` \u2014 colon syntax is NOT supported and silently breaks");
            lines.Add("7. Optional arguments can be omitted from the end");
            int n = 8;
            if (bindings)
            {
                lines.Add(n.ToString(CultureInfo.InvariantCulture) + ". Declare mutable state with `$varName = defaultValue`. Components marked with `$binding` can read/write these. Undeclared $variables are auto-created with null default.");
                n++;
            }
            if (supportsExpr)
            {
                string[] more = new string[] {
                    "String concatenation: `\"text\" + $var + \"more\"`",
                    "Dot member access: `query.field` reads a field; on arrays it extracts that field from every element",
                    "Index access: `arr[0]`, `data[index]`",
                    "Arithmetic operators: +, -, *, /, % (work on numbers; + is string concat when either side is a string)",
                    "Comparison: ==, !=, >, <, >=, <=",
                    "Logical: &&, ||, ! (prefix)",
                    "Ternary: `condition ? valueIfTrue : valueIfFalse`",
                    "Parentheses for grouping: `(a + b) * c`",
                };
                foreach (string m in more)
                {
                    lines.Add(n.ToString(CultureInfo.InvariantCulture) + ". " + m);
                    n++;
                }
            }
            lines.Add("- Strings use double quotes with backslash escaping");
            return string.Join("\n", lines.ToArray());
        }

        private static string ComponentSignatures(OMap spec, bool toolCalls, bool bindings, bool usesActionExpr)
        {
            OMap components = spec.Get("components") as OMap ?? new OMap();
            List<string> lines = new List<string>();
            lines.Add("## Component Signatures");
            lines.Add("");
            lines.Add("Arguments marked with ? are optional. Sub-components can be inline or referenced; prefer references for better streaming.");
            if (usesActionExpr)
            {
                List<string> names = new List<string>();
                foreach (string[] s in BuiltinStepsFor(toolCalls, bindings)) names.Add("@" + s[0]);
                OMap acts = spec.Get("actions") as OMap ?? new OMap();
                foreach (string a in acts.Keys()) names.Add("@" + a);
                lines.Add("Props typed `ActionExpression` accept one @step, or Action([@steps...]) for several. See the Action section for available steps (" + string.Join(", ", names.ToArray()) + ").");
                foreach (KeyValuePair<string, object> kv in components)
                {
                    if (IsRestrictedSlot(Sig(kv.Value)))
                    {
                        lines.Add("Props typed like `@OpenUrl | @ToAssistant` accept only the steps listed.");
                        break;
                    }
                }
            }
            bool usesBindings = bindings;
            if (!usesBindings)
            {
                foreach (KeyValuePair<string, object> kv in components)
                    if (Sig(kv.Value).IndexOf("$binding", StringComparison.Ordinal) >= 0) { usesBindings = true; break; }
            }
            if (usesBindings) lines.Add("Props marked `$binding<type>` accept a `$variable` reference for two-way binding.");

            List<object> groups = Arr(spec, "componentGroups");
            if (groups.Count > 0)
            {
                HashSet<string> grouped = new HashSet<string>();
                foreach (object go in groups)
                {
                    OMap g = go as OMap ?? new OMap();
                    lines.Add("");
                    lines.Add("### " + (g.Get("name") == null ? "" : Str(g.Get("name"))));
                    foreach (object co in Arr(g, "components"))
                    {
                        string cname = co as string;
                        if (cname == null || grouped.Contains(cname) || !components.Has(cname)) continue;
                        grouped.Add(cname);
                        lines.Add(FormatSig(components.Get(cname)));
                    }
                    foreach (object note in Arr(g, "notes")) lines.Add(Str(note));
                }
                List<string> ungrouped = new List<string>();
                foreach (KeyValuePair<string, object> kv in components)
                    if (!grouped.Contains(kv.Key)) ungrouped.Add(FormatSig(kv.Value));
                if (ungrouped.Count > 0)
                {
                    lines.Add("");
                    lines.Add("### Other");
                    lines.AddRange(ungrouped);
                }
            }
            else
            {
                lines.Add("");
                foreach (KeyValuePair<string, object> kv in components) lines.Add(FormatSig(kv.Value));
            }
            return string.Join("\n", lines.ToArray());
        }

        private static string BuiltinFunctionsSection(List<string> custom, bool toolCalls)
        {
            List<string> all = new List<string>(PromptTexts.BuiltinFunctionLines);
            all.AddRange(custom);
            string lines = string.Join("\n", all.ToArray());
            string target = toolCalls ? "Query results" : "data";
            return PromptTexts.T00.Replace("{TARGET}", target).Replace("{LINES}", lines);
        }

        private static string ActionSection(bool toolCalls, bool bindings, List<string> custom)
        {
            List<string> steps = new List<string>();
            foreach (string[] s in BuiltinStepsFor(toolCalls, bindings)) steps.Add("- " + s[1]);
            steps.AddRange(custom);
            List<string> examples = new List<string>();
            if (toolCalls) examples.Add(PromptTexts.T03);
            examples.Add(PromptTexts.T04);
            List<string> rules = new List<string>();
            rules.Add("- An action can be assigned to a variable or inlined: Button(\"Go\", onSubmit) and Button(\"Go\", Action([...])) both work");
            if (toolCalls)
            {
                rules.Add("- If a @Run(mutation) step fails, remaining steps are skipped (halt on failure)");
                rules.Add("- @Run(queryRef) re-fetches the query (fire-and-forget, cannot fail)");
            }
            return ActionHeader + PromptTexts.T05 + string.Join("\n", steps.ToArray()) + "\n\n"
                + string.Join("\n\n", examples.ToArray()) + "\n\n" + string.Join("\n", rules.ToArray());
        }

        private static string StreamingRules(string rootName, bool supportsExpr, bool toolCalls)
        {
            List<string> steps = new List<string>();
            steps.Add("1. `root = " + rootName + "(...)` \u2014 UI shell appears immediately");
            if (supportsExpr)
            {
                steps.Add("2. $variable declarations \u2014 state ready for bindings");
                if (toolCalls) steps.Add("3. Query statements \u2014 defaults resolve immediately so components render with data");
                int n = steps.Count;
                steps.Add((n + 1).ToString(CultureInfo.InvariantCulture) + ". Component definitions \u2014 fill in with data already available");
                steps.Add((n + 2).ToString(CultureInfo.InvariantCulture) + ". Data values \u2014 leaf content last");
            }
            else
            {
                steps.Add("2. Component definitions \u2014 fill in as they stream");
                steps.Add("3. Data values \u2014 leaf content last");
            }
            return PromptTexts.T08 + string.Join("\n", steps.ToArray()) + PromptTexts.T09 + rootName + PromptTexts.T10;
        }

        private static string ImportantRules(string rootName, bool toolCalls, bool bindings)
        {
            List<string> verify = new List<string>();
            verify.Add("1. root = " + rootName + "(...) is the FIRST line (for optimal streaming).");
            verify.Add("2. Every referenced name is defined. Every defined name (other than root) is reachable from root.");
            if (toolCalls) verify.Add("3. Every Query result is referenced by at least one component.");
            if (bindings) verify.Add((toolCalls ? "4" : "3") + ". Every $binding appears in at least one component or expression.");
            if (toolCalls && bindings) verify.Add("5. Every visible filter $binding appears in at least one Query args object.");
            return PromptTexts.T13 + string.Join("\n", verify.ToArray());
        }

        // ---- tools --------------------------------------------------------------------

        private static string ToolsSection(List<object> tools)
        {
            List<string> stringTools = new List<string>();
            List<OMap> specTools = new List<OMap>();
            foreach (object t in tools)
            {
                if (t is string) stringTools.Add((string)t);
                else specTools.Add(t as OMap ?? new OMap());
            }
            List<string> lines = new List<string>();
            lines.Add("## Available Tools");
            lines.Add("");
            lines.Add("Use these with Query() for read operations or Mutation() for write operations. The LLM decides which is appropriate based on the tool's purpose.");
            lines.Add("");
            foreach (string t in stringTools) lines.Add("- " + t);
            foreach (OMap t in specTools) lines.Add(ToolSignature(t));
            List<OMap> withOutput = new List<OMap>();
            foreach (OMap t in specTools) if (t.Get("outputSchema") != null) withOutput.Add(t);
            if (withOutput.Count > 0)
            {
                lines.Add("");
                lines.Add("### Default values for Query results");
                lines.Add("");
                lines.Add("Use these shapes as minimal Query defaults:");
                foreach (OMap t in withOutput)
                    lines.Add("- " + (t.Get("name") == null ? "" : Str(t.Get("name"))) + ": `" + Json.Stringify(DefaultForSchema(t.Get("outputSchema"))) + "`");
            }
            lines.Add("");
            lines.Add("CRITICAL: Use ONLY the tools listed above in Query() and Mutation() calls. Do NOT invent or guess tool names. If the user asks for functionality that doesn't match any available tool, use realistic mock data instead of fabricating a tool call.");
            return string.Join("\n", lines.ToArray());
        }

        private static string Fields(OMap props, List<object> required)
        {
            List<string> fields = new List<string>();
            foreach (KeyValuePair<string, object> kv in props)
                fields.Add(kv.Key + (Ast.ContainsString(required, kv.Key) ? "" : "?") + ": " + SchemaType(kv.Value));
            return string.Join(", ", fields.ToArray());
        }

        private static string ToolSignature(OMap tool)
        {
            string args = "";
            OMap input = tool.Get("inputSchema") as OMap;
            if (input != null)
            {
                OMap props = input.Get("properties") as OMap;
                if (props != null && props.Count > 0) args = Fields(props, Arr(input, "required"));
            }
            string ret = "";
            if (tool.Get("outputSchema") != null) ret = " \u2192 " + SchemaType(tool.Get("outputSchema"));
            string line = "- " + (tool.Get("name") == null ? "" : Str(tool.Get("name"))) + "(" + args + ")" + ret;
            string d = Desc(tool);
            if (d != "") line += "\n  " + d;
            return line;
        }

        private static string SchemaType(object schema)
        {
            OMap s = schema as OMap;
            if (s == null) return "any";
            string type = s.Get("type") as string;
            if (type == "string")
            {
                List<object> ev = s.Get("enum") as List<object>;
                if (ev != null)
                {
                    List<string> o = new List<string>();
                    foreach (object v in ev) o.Add("\"" + Str(v) + "\"");
                    return string.Join(" | ", o.ToArray());
                }
                return "string";
            }
            if (type == "number" || type == "integer") return "number";
            if (type == "boolean") return "boolean";
            if (type == "array")
            {
                OMap items = s.Get("items") as OMap;
                return items != null ? SchemaType(items) + "[]" : "any[]";
            }
            if (type == "object")
            {
                OMap props = s.Get("properties") as OMap;
                if (props != null && props.Count > 0) return "{" + Fields(props, Arr(s, "required")) + "}";
                return "object";
            }
            return "any";
        }

        private static object DefaultForSchema(object schema)
        {
            OMap s = schema as OMap;
            if (s == null) return null;
            string type = s.Get("type") as string;
            if (type == "string") return "";
            if (type == "number" || type == "integer") return 0.0;
            if (type == "boolean") return false;
            if (type == "array") return new List<object>();
            if (type == "object")
            {
                OMap props = s.Get("properties") as OMap;
                OMap result = new OMap();
                if (props != null) foreach (KeyValuePair<string, object> kv in props) result.Set(kv.Key, DefaultForSchema(kv.Value));
                return result;
            }
            return null;
        }
    }
}
