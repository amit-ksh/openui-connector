// Schema validation of materialized props and call args (language.md 8). Mirrors the
// reference lang-core validator: report every violation, then at each edge use the
// schema default, drop an optional value, or invalidate.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace OpenUI.Core
{
    /// <summary>A validation problem before it becomes an error object.</summary>
    public sealed class Issue
    {
        public string Code;
        public string Expected, Actual;
        public string Signature;
        public List<string> Available;
        public int Declared, Got;
        public List<string> Cycle;
        public string Reason;
        public Issue(string code) { Code = code; }
    }

    /// <summary>Materialization context.</summary>
    public sealed class MatCtx
    {
        public Dictionary<string, Node> Syms = new Dictionary<string, Node>();
        public Library Lib;
        public List<OMap> Errors = new List<OMap>();
        public List<string> Unres = new List<string>();
        public HashSet<string> Visited = new HashSet<string>();
        public bool Partial;
        public string CurrentStatementId;
        public List<string> Unreached;            // ordered set, or null
        public Dictionary<string, object> Memo = new Dictionary<string, object>();
    }

    public static class Validation
    {
        private sealed class Leaf
        {
            public List<object> Enum;
            public string Type;
        }

        public static string JsTypeof(object v)
        {
            if (v is string) return "string";
            if (v is double) return "number";
            if (v is bool) return "boolean";
            return "object";
        }

        public static string JsType(object v) { return v is List<object> ? "array" : JsTypeof(v); }

        private static string JsonOf(object v)
        {
            if (v is double) return Ecma.NumberToString((double)v);
            return Json.Stringify(v);
        }

        public static string RefName(OMap s)
        {
            string r = s.Get("$ref") as string;
            if (r == null) return null;
            string[] parts = r.Split('/');
            return parts[parts.Length - 1];
        }

        public static bool IsComposite(OMap s)
        {
            return s.Has("$ref") || s.Has("anyOf") || s.Has("oneOf") || s.Has("allOf");
        }

        private static Leaf ScalarInfo(OMap s)
        {
            Leaf l = new Leaf();
            List<object> en = s.Get("enum") as List<object>;
            if (en != null) { l.Enum = en; return l; }
            if (s.Has("const")) { l.Enum = new List<object>(); l.Enum.Add(s.Get("const")); return l; }
            string t = s.Get("type") as string;
            if (t == "string") { l.Type = "string"; return l; }
            if (t == "number" || t == "integer") { l.Type = "number"; return l; }
            if (t == "boolean") { l.Type = "boolean"; return l; }
            return null;
        }

        public static string TypeFromSchema(object prop)
        {
            OMap p = prop as OMap;
            if (p == null) return null;
            string r = RefName(p);
            if (r != null) return r;
            Leaf leaf = ScalarInfo(p);
            if (leaf != null && leaf.Enum != null)
            {
                List<string> parts = new List<string>();
                foreach (object v in leaf.Enum) parts.Add(JsonOf(v));
                return string.Join("|", parts.ToArray());
            }
            if (leaf != null && leaf.Type != null) return leaf.Type;
            return p.Get("type") as string;
        }

        public static string ParamsSignature(string component, List<ParamDef> ps)
        {
            List<string> parts = new List<string>();
            foreach (ParamDef p in ps)
            {
                string t = TypeFromSchema(p.Schema);
                string marked = p.Required ? p.Name + "*" : p.Name;
                parts.Add(t != null ? marked + ": " + t : marked);
            }
            return component + "(" + string.Join(", ", parts.ToArray()) + ")";
        }

        private static string Fmt(string f, params object[] a) { return string.Format(CultureInfo.InvariantCulture, f, a); }

        private static string MessageFor(string component, string path, Issue issue)
        {
            switch (issue.Code)
            {
                case "type-mismatch":
                    return Fmt("field \"{0}\" expects {1} but got {2}", path, issue.Expected ?? "", issue.Actual ?? "");
                case "missing-required":
                    return Fmt("missing required field \"{0}\"{1}", path, issue.Signature != null ? " \u2014 signature: " + issue.Signature : "");
                case "null-required":
                    return Fmt("required field \"{0}\" cannot be null{1}", path, issue.Signature != null ? " \u2014 signature: " + issue.Signature : "");
                case "unknown-component":
                    return Fmt("Unknown component \"{0}\" \u2014 not found in catalog or builtins{1}", component,
                        issue.Available != null && issue.Available.Count > 0 ? ". Available components: " + string.Join(", ", issue.Available.ToArray()) : "");
                case "inline-reserved":
                    return component + "() must be declared as a top-level statement, not used inline as a value";
                case "excess-args":
                    return Fmt("{0} takes {1} arg(s), got {2} ({3} excess dropped)", component, issue.Declared, issue.Got, issue.Got - issue.Declared);
                case "unknown-function":
                    return Fmt("Unknown function \"@{0}\": not a built-in or action step. The call evaluates to null", component);
                case "query-cycle":
                    return Fmt("Queries {0} read each other's results, so none of them can run first. They do not run", string.Join(", ", issue.Cycle.ToArray()));
                case "no-root":
                    if (issue.Reason == "not-component") return "root does not evaluate to a component";
                    if (issue.Reason == "fallback") return Fmt("No root statement. Rendering the first statement that calls the root component {0}", component);
                    return component != "" ? Fmt("No root statement, and no statement calls the root component {0}", component) : "No root statement";
            }
            return issue.Code;
        }

        public static void PushIssue(MatCtx ctx, string component, string path, Issue issue)
        {
            OMap e = new OMap();
            e.Set("code", issue.Code);
            e.Set("component", component);
            e.Set("path", path);
            e.Set("message", MessageFor(component, path, issue));
            e.Set("statementId", ctx.CurrentStatementId);
            if (issue.Signature != null) e.Set("hint", "Signature: " + issue.Signature);
            if (issue.Code == "no-root" && issue.Reason == "fallback") e.Set("severity", "warning");
            ctx.Errors.Add(e);
        }

        /// <summary>Default on invalid: schema default, else INVALID when required, else UNDEFINED (omit).</summary>
        public static object ResolveInvalid(bool required, bool hasDefault, object defaultValue)
        {
            if (hasDefault) return defaultValue;
            return required ? (object)Ast.Invalid : Ast.Undefined;
        }

        private static bool SchemaDefault(object prop, out object value)
        {
            OMap p = prop as OMap;
            if (p != null && p.Has("default")) { value = p.Get("default"); return true; }
            value = null;
            return false;
        }

        private static List<string> SlotRefNames(OMap s)
        {
            List<object> opts = s.Get("anyOf") as List<object>;
            if (opts == null) opts = s.Get("oneOf") as List<object>;
            if (opts == null) { opts = new List<object>(); opts.Add(s); }
            List<string> o = new List<string>();
            foreach (object x in opts)
            {
                OMap m = x as OMap;
                o.Add(m != null ? RefName(m) : null);
            }
            return o;
        }

        private static bool OnlyComponentSlot(OMap s, MatCtx ctx)
        {
            List<string> names = SlotRefNames(s);
            if (names.Count == 0) return false;
            foreach (string n in names)
                if (n == null || ctx.Lib == null || !ctx.Lib.HasComponent(n)) return false;
            return true;
        }

        private static bool ValidateElementPosition(OMap el, OMap s, string component, string path, MatCtx ctx)
        {
            if (IsComposite(s)) return false;
            if (s.Get("type") is string || s.Get("enum") is List<object> || s.Has("const"))
            {
                Issue i = new Issue("type-mismatch");
                i.Expected = s.Get("type") is string ? (string)s.Get("type") : "a literal value";
                i.Actual = "component \"" + (string)el.Get("typeName") + "\"";
                PushIssue(ctx, component, path, i);
                return true;
            }
            return false;
        }

        private static object ValidateObject(object value, OMap s, string component, string path, MatCtx ctx)
        {
            OMap obj = value as OMap;
            if (obj == null)
            {
                Issue i = new Issue("type-mismatch"); i.Expected = "object"; i.Actual = JsType(value);
                PushIssue(ctx, component, path, i);
                return Ast.Invalid;
            }
            OMap outp = null;
            OMap props = s.Get("properties") as OMap ?? new OMap();
            List<object> required = s.Get("required") as List<object> ?? new List<object>();
            bool invalid = false;
            if (!ctx.Partial)
            {
                foreach (object ko in required)
                {
                    string key = ko as string;
                    if (key == null) continue;
                    bool present = obj.Has(key);
                    if (!present || obj.Get(key) == null)
                    {
                        object dv;
                        if (SchemaDefault(props.Get(key), out dv))
                        {
                            if (outp == null) outp = obj.Clone();
                            outp.Set(key, dv);
                            continue;
                        }
                        PushIssue(ctx, component, path + "/" + key, new Issue(present ? "null-required" : "missing-required"));
                        invalid = true;
                    }
                }
            }
            foreach (KeyValuePair<string, object> kv in props)
            {
                string key = kv.Key;
                if (!obj.Has(key)) continue;
                object next = ValidateValue(obj.Get(key), kv.Value, component, path + "/" + key, ctx);
                if (Ast.IsInvalid(next))
                {
                    object dv;
                    bool has = SchemaDefault(kv.Value, out dv);
                    next = ResolveInvalid(Ast.ContainsString(required, key), has, dv);
                    if (Ast.IsInvalid(next)) { invalid = true; continue; }
                }
                if (Ast.Same(next, obj.Get(key))) continue;
                if (outp == null) outp = obj.Clone();
                if (Ast.IsUndefined(next)) outp.Remove(key); else outp.Set(key, next);
            }
            if (invalid) return Ast.Invalid;
            return outp != null ? outp : obj;
        }

        private static object ValidateArray(object value, OMap s, string component, string path, MatCtx ctx)
        {
            List<object> arr = value as List<object>;
            if (arr == null)
            {
                Issue i = new Issue("type-mismatch"); i.Expected = "array"; i.Actual = JsType(value);
                PushIssue(ctx, component, path, i);
                return Ast.Invalid;
            }
            OMap items = s.Get("items") as OMap;
            if (items == null) return value;
            List<object> outp = null;
            for (int i = 0; i < arr.Count; i++)
            {
                object next = ValidateValue(arr[i], items, component, path + "/" + i.ToString(CultureInfo.InvariantCulture), ctx);
                if (outp == null && !Ast.Same(next, arr[i])) outp = arr.GetRange(0, i);
                if (outp != null && !Ast.IsInvalid(next)) outp.Add(next);
            }
            return outp != null ? (object)outp : value;
        }

        private static bool CheckMismatch(object value, Leaf info, out string expected, out string actual)
        {
            string act = JsTypeof(value);
            expected = null; actual = null;
            if (info.Enum != null)
            {
                if (act != "string" && act != "number" && act != "boolean") return false;
                foreach (object ev in info.Enum)
                    if (Ecma.StrictEquals(ev, value)) return false;
                List<string> parts = new List<string>();
                foreach (object ev in info.Enum) parts.Add(JsonOf(ev));
                expected = "one of [" + string.Join(", ", parts.ToArray()) + "]";
                actual = JsonOf(value);
                return true;
            }
            if (info.Type != null && info.Type != act)
            {
                expected = info.Type;
                actual = JsType(value);
                return true;
            }
            return false;
        }

        private static bool ValidateLeaf(object value, OMap s, string component, string path, MatCtx ctx)
        {
            Leaf leaf = ScalarInfo(s);
            if (leaf == null) return false;
            if (leaf.Enum != null && ctx.Partial) return false;
            string expected, actual;
            if (CheckMismatch(value, leaf, out expected, out actual))
            {
                Issue i = new Issue("type-mismatch"); i.Expected = expected; i.Actual = actual;
                PushIssue(ctx, component, path, i);
                return true;
            }
            return false;
        }

        /// <summary>
        /// Validate a value against a JSON Schema fragment. Returns the value, a cleaned copy,
        /// or Ast.Invalid. Never mutates its input.
        /// </summary>
        public static object ValidateValue(object value, object schema, string component, string path, MatCtx ctx)
        {
            OMap s = schema as OMap;
            if (s == null) return value;
            if (value == null || value is Sentinel) return value;
            if (Ast.IsAst(value)) return value;
            if (Ast.IsElement(value))
                return ValidateElementPosition((OMap)value, s, component, path, ctx) ? (object)Ast.Invalid : value;
            if (IsComposite(s))
            {
                if (!OnlyComponentSlot(s, ctx)) return value;
                List<string> names = new List<string>();
                foreach (string n in SlotRefNames(s)) names.Add(n ?? "undefined");
                Issue i = new Issue("type-mismatch");
                i.Expected = string.Join(" | ", names.ToArray());
                i.Actual = value is List<object> ? "array" : (value is OMap ? "plain object" : JsTypeof(value));
                PushIssue(ctx, component, path, i);
                return Ast.Invalid;
            }
            object to = s.Get("type");
            string t = null;
            List<object> union = to as List<object>;
            if (union != null)
            {
                // JSON Schema type unions such as ["number", "null"]: a single remaining type is
                // validated as usual, wider unions are not checked.
                List<object> rest = new List<object>();
                foreach (object x in union) if (!"null".Equals(x)) rest.Add(x);
                t = rest.Count == 1 ? rest[0] as string : null;
            }
            else t = to as string;
            if (t == "object") return ValidateObject(value, s, component, path, ctx);
            if (t == "array") return ValidateArray(value, s, component, path, ctx);
            return ValidateLeaf(value, s, component, path, ctx) ? (object)Ast.Invalid : value;
        }
    }
}
