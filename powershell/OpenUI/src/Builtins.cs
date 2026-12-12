// Built-in functions, action steps and reserved call names (language.md 3.4, 6.3).
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    /// <summary>One positional parameter of a component, function or action.</summary>
    public sealed class ParamDef
    {
        public string Name;
        public bool Required;
        public object Schema;
        public bool HasDefault;
        public object Default;
    }

    /// <summary>A callable name: built-in function or step, library function or action.</summary>
    public sealed class CallDef
    {
        public string Kind;            // "function" | "action"
        public List<ParamDef> Params;
        public bool Builtin;
        public bool Lazy;
        public object Schema;
    }

    public static class Builtins
    {
        private sealed class Spec
        {
            public string Kind; public string[] Params; public bool Lazy;
            public Spec(string kind, string[] p, bool lazy) { Kind = kind; Params = p; Lazy = lazy; }
        }

        // Insertion order matters for nothing here, but keep the reference order.
        private static readonly string[] Names = new string[] {
            "Count", "First", "Last", "Sum", "Avg", "Min", "Max", "Sort", "Filter", "Round", "Abs",
            "Floor", "Ceil", "Each", "Run", "ToAssistant", "OpenUrl", "Set", "Reset", "Action" };

        private static readonly Dictionary<string, Spec> Calls = BuildCalls();

        private static Dictionary<string, Spec> BuildCalls()
        {
            Dictionary<string, Spec> c = new Dictionary<string, Spec>();
            c["Count"] = new Spec("function", new string[] { "array" }, false);
            c["First"] = new Spec("function", new string[] { "array" }, false);
            c["Last"] = new Spec("function", new string[] { "array" }, false);
            c["Sum"] = new Spec("function", new string[] { "numbers" }, false);
            c["Avg"] = new Spec("function", new string[] { "numbers" }, false);
            c["Min"] = new Spec("function", new string[] { "numbers" }, false);
            c["Max"] = new Spec("function", new string[] { "numbers" }, false);
            c["Sort"] = new Spec("function", new string[] { "array", "field", "direction" }, false);
            c["Filter"] = new Spec("function", new string[] { "array", "field", "operator", "value" }, false);
            c["Round"] = new Spec("function", new string[] { "number", "decimals" }, false);
            c["Abs"] = new Spec("function", new string[] { "number" }, false);
            c["Floor"] = new Spec("function", new string[] { "number" }, false);
            c["Ceil"] = new Spec("function", new string[] { "number" }, false);
            c["Each"] = new Spec("function", new string[] { "array", "varName", "template" }, true);
            c["Run"] = new Spec("action", new string[] { "ref" }, true);
            c["ToAssistant"] = new Spec("action", new string[] { "message", "context" }, false);
            c["OpenUrl"] = new Spec("action", new string[] { "url" }, false);
            c["Set"] = new Spec("action", new string[] { "variable", "value" }, true);
            c["Reset"] = new Spec("action", new string[] { "variable" }, true);
            c["Action"] = new Spec("action", new string[] { "steps" }, true);
            return c;
        }

        /// <summary>Action $defs every library has (used to classify $refs as data, not components).</summary>
        public static readonly string[] ActionDefNames = new string[] { "ActionExpression", "OpenUrl", "ToAssistant" };

        public static bool IsBuiltin(string name) { return Calls.ContainsKey(name); }
        public static bool IsReserved(string name) { return name == "Query" || name == "Mutation"; }
        public static bool IsBuiltinFunction(string name) { Spec s; return Calls.TryGetValue(name, out s) && s.Kind == "function"; }
        public static bool IsStep(string name) { Spec s; return Calls.TryGetValue(name, out s) && s.Kind == "action"; }

        public static string[] ParamNames(string name) { return Calls[name].Params; }

        public static List<ParamDef> BuiltinParams(string name)
        {
            List<ParamDef> ps = new List<ParamDef>();
            foreach (string p in Calls[name].Params)
            {
                ParamDef d = new ParamDef();
                d.Name = p; d.Required = name == "Action";
                ps.Add(d);
            }
            return ps;
        }

        public static Dictionary<string, CallDef> BuiltinCallDefs()
        {
            Dictionary<string, CallDef> o = new Dictionary<string, CallDef>();
            foreach (string name in Names)
            {
                CallDef d = new CallDef();
                d.Kind = Calls[name].Kind;
                d.Params = BuiltinParams(name);
                d.Builtin = true;
                d.Lazy = Calls[name].Lazy;
                o[name] = d;
            }
            return o;
        }

        private static object ResolveField(object obj, string path)
        {
            if (path == "" || obj == null) return null;
            object cur = obj;
            foreach (string p in path.Split('.'))
            {
                if (cur == null) return null;
                cur = Evaluator.MemberOf(cur, p);
            }
            return cur;
        }

        private static bool IsNumericValue(object v)
        {
            if (v is double) return true;
            string s = v as string;
            return s != null && s != "" && !double.IsNaN(Ecma.StringToNumber(s));
        }

        private static object Elementwise(object value, Func<double, double> fn)
        {
            List<object> list = value as List<object>;
            if (list != null)
            {
                List<object> o = new List<object>();
                foreach (object item in list) o.Add(Elementwise(item, fn));
                return o;
            }
            return fn(Ecma.ToNumber(value));
        }

        private static double SumOf(List<object> arr)
        {
            double s = 0.0;
            foreach (object v in arr) s += Ecma.ToNumber(v);
            return s;
        }

        /// <summary>Runs a non-lazy built-in function on named, evaluated args.</summary>
        public static object CallFunction(string name, OMap args)
        {
            switch (name)
            {
                case "Count":
                    { List<object> a = args.Get("array") as List<object>; return a != null ? (double)a.Count : 0.0; }
                case "First":
                    { List<object> a = args.Get("array") as List<object>; return a != null && a.Count > 0 ? a[0] : null; }
                case "Last":
                    { List<object> a = args.Get("array") as List<object>; return a != null && a.Count > 0 ? a[a.Count - 1] : null; }
                case "Sum":
                    { List<object> a = args.Get("numbers") as List<object>; return a != null ? SumOf(a) : 0.0; }
                case "Avg":
                    { List<object> a = args.Get("numbers") as List<object>; return a != null && a.Count > 0 ? SumOf(a) / a.Count : 0.0; }
                case "Min":
                case "Max":
                    {
                        List<object> a = args.Get("numbers") as List<object>;
                        if (a == null || a.Count == 0) return 0.0;
                        double acc = Ecma.ToNumber(a[0]);
                        foreach (object v in a)
                        {
                            double x = Ecma.ToNumber(v);
                            acc = name == "Min" ? Math.Min(acc, x) : Math.Max(acc, x);
                        }
                        return acc;
                    }
                case "Sort": return SortImpl(args);
                case "Filter": return FilterImpl(args);
                case "Round":
                    {
                        object dv = args.Get("decimals");
                        double d = dv != null ? Ecma.ToNumber(dv) : 0.0;
                        double factor = Math.Pow(10.0, d);
                        return Elementwise(args.Get("number"), delegate(double x) { return Ecma.MathRound(x * factor) / factor; });
                    }
                case "Abs": return Elementwise(args.Get("number"), delegate(double x) { return Math.Abs(x); });
                case "Floor": return Elementwise(args.Get("number"), delegate(double x) { return Math.Floor(x); });
                case "Ceil": return Elementwise(args.Get("number"), delegate(double x) { return Math.Ceiling(x); });
            }
            return null;
        }

        private sealed class SortItem { public object Value; public int Index; }

        private static object SortImpl(OMap args)
        {
            List<object> arr = args.Get("array") as List<object>;
            if (arr == null) return args.Get("array");
            string f = args.Get("field") == null ? "" : Ecma.ToJsString(args.Get("field"));
            object dir = args.Get("direction");
            bool desc = (dir != null ? Ecma.ToJsString(dir) : "asc") == "desc";
            List<SortItem> items = new List<SortItem>();
            for (int i = 0; i < arr.Count; i++) { SortItem it = new SortItem(); it.Value = arr[i]; it.Index = i; items.Add(it); }
            Ecma.StableSort(items, delegate(SortItem x, SortItem y)
            {
                object av = f != "" ? ResolveField(x.Value, f) : x.Value;
                object bv = f != "" ? ResolveField(y.Value, f) : y.Value;
                double cmp;
                if (IsNumericValue(av) && IsNumericValue(bv)) cmp = Ecma.ToNumber(av) - Ecma.ToNumber(bv);
                else
                {
                    string sa = av == null ? "" : Ecma.ToJsString(av);
                    string sb = bv == null ? "" : Ecma.ToJsString(bv);
                    cmp = Ecma.LocaleCompare(sa, sb);
                }
                if (desc) cmp = -cmp;
                if (cmp == 0.0) return x.Index < y.Index ? -1 : 1;
                return cmp < 0.0 ? -1 : 1;
            });
            List<object> o = new List<object>();
            foreach (SortItem it in items) o.Add(it.Value);
            return o;
        }

        private static object FilterImpl(OMap args)
        {
            List<object> arr = args.Get("array") as List<object>;
            if (arr == null) return new List<object>();
            string f = args.Get("field") == null ? "" : Ecma.ToJsString(args.Get("field"));
            string o = args.Get("operator") == null ? "==" : Ecma.ToJsString(args.Get("operator"));
            object value = args.Get("value");
            List<object> outp = new List<object>();
            foreach (object item in arr)
            {
                object v = f != "" ? ResolveField(item, f) : item;
                bool keep = false;
                switch (o)
                {
                    case "==": keep = Ecma.LooseEquals(v, value); break;
                    case "!=": keep = !Ecma.LooseEquals(v, value); break;
                    case ">": keep = Ecma.ToNumber(v) > Ecma.ToNumber(value); break;
                    case "<": keep = Ecma.ToNumber(v) < Ecma.ToNumber(value); break;
                    case ">=": keep = Ecma.ToNumber(v) >= Ecma.ToNumber(value); break;
                    case "<=": keep = Ecma.ToNumber(v) <= Ecma.ToNumber(value); break;
                    case "contains":
                        {
                            string sv = v == null ? "" : Ecma.ToJsString(v);
                            string sq = value == null ? "" : Ecma.ToJsString(value);
                            keep = sv.IndexOf(sq, StringComparison.Ordinal) >= 0;
                            break;
                        }
                }
                if (keep) outp.Add(item);
            }
            return outp;
        }
    }
}
