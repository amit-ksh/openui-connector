// AST evaluator (language.md 3, 6.3). Host-agnostic.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    /// <summary>A custom library function: schema for params (and optional returns) plus the implementation.</summary>
    public sealed class LibFunction
    {
        public OMap Params = new OMap();
        public bool HasReturns;
        public object Returns;
        public Func<OMap, object> Fn;
    }

    /// <summary>Evaluation context.</summary>
    public sealed class EvalCtx
    {
        public Func<string, object> GetState;
        /// <summary>Statement and query/mutation references.</summary>
        public Func<string, object> ResolveRefFn;
        /// <summary>Loop variables from @Each.</summary>
        public Dictionary<string, object> Scope = new Dictionary<string, object>();
        public Dictionary<string, LibFunction> Functions = new Dictionary<string, LibFunction>();
        /// <summary>Custom actions: name -> schema def (with "params").</summary>
        public OMap Actions = new OMap();
        public Action<string> ReportError;
        /// <summary>Library, for bindable prop lookup.</summary>
        public Library Lib;

        public object State(string name) { return GetState != null ? GetState(name) : null; }

        public object ResolveRef(string name)
        {
            object v;
            if (Scope.TryGetValue(name, out v)) return v;
            return ResolveRefFn != null ? ResolveRefFn(name) : null;
        }

        public EvalCtx Child(string varName, object item)
        {
            EvalCtx c = Copy();
            c.Scope = new Dictionary<string, object>(Scope);
            c.Scope[varName] = item;
            return c;
        }

        public EvalCtx WithReporter(Action<string> reporter)
        {
            EvalCtx c = Copy();
            c.ReportError = reporter;
            return c;
        }

        private EvalCtx Copy()
        {
            EvalCtx c = new EvalCtx();
            c.GetState = GetState; c.ResolveRefFn = ResolveRefFn; c.Scope = Scope;
            c.Functions = Functions; c.Actions = Actions; c.ReportError = ReportError; c.Lib = Lib;
            return c;
        }

        public void Report(string msg) { if (ReportError != null) ReportError(msg); }
    }

    public static class Evaluator
    {
        /// <summary>obj.field for any value (null when absent).</summary>
        public static object MemberOf(object obj, string field)
        {
            OMap m = obj as OMap;
            if (m != null) return m.Get(field);
            List<object> list = obj as List<object>;
            if (list != null)
            {
                if (field == "length") return (double)list.Count;
                int i;
                if (IsIndex(field, out i)) return i < list.Count ? list[i] : null;
                return null;
            }
            string s = obj as string;
            if (s != null)
            {
                if (field == "length") return (double)s.Length;
                int i;
                if (IsIndex(field, out i)) return i < s.Length ? s[i].ToString() : null;
            }
            return null;
        }

        /// <summary>True for canonical non-negative integer strings ("0", "12"; not "01" or "-1").</summary>
        private static bool IsIndex(string f, out int i)
        {
            i = 0;
            if (f.Length == 0 || f.Length > 9) return false;
            if (f.Length > 1 && f[0] == '0') return false;
            foreach (char c in f) if (c < '0' || c > '9') return false;
            i = int.Parse(f, System.Globalization.CultureInfo.InvariantCulture);
            return true;
        }

        public static object Evaluate(Node node, EvalCtx ctx, bool schema)
        {
            switch (node.K)
            {
                case "Str": case "Num": case "Bool": return node.V;
                case "Null": case "Ph": return null;
                case "StateRef": return ctx.State(node.N);
                case "Ref": case "RuntimeRef": return ctx.ResolveRef(node.N);
                case "Arr":
                    {
                        List<object> o = new List<object>();
                        foreach (Node e in node.Els) o.Add(Evaluate(e, ctx, false));
                        return o;
                    }
                case "Obj":
                    {
                        OMap o = new OMap();
                        foreach (KeyValuePair<string, Node> e in node.Entries) o.Set(e.Key, Evaluate(e.Value, ctx, false));
                        return o;
                    }
                case "Comp": return EvalComp(node, ctx, schema);
                case "BinOp": return EvalBinOp(node, ctx);
                case "UnaryOp":
                    if (node.Op == "!") return !Ecma.Truthy(Evaluate(node.Operand, ctx, false));
                    if (node.Op == "-") return -Ecma.ToNumber(Evaluate(node.Operand, ctx, false));
                    return null;
                case "Ternary":
                    return Ecma.Truthy(Evaluate(node.Cond, ctx, false))
                        ? Evaluate(node.Then, ctx, false) : Evaluate(node.Else, ctx, false);
                case "Member":
                    {
                        object obj = Evaluate(node.Obj, ctx, false);
                        if (obj == null) return null;
                        List<object> list = obj as List<object>;
                        if (list != null)
                        {
                            if (node.Field == "length") return (double)list.Count;
                            List<object> plucked = new List<object>();
                            foreach (object item in list) plucked.Add(MemberOf(item, node.Field));
                            return plucked;
                        }
                        return MemberOf(obj, node.Field);
                    }
                case "Index":
                    {
                        object obj = Evaluate(node.Obj, ctx, false);
                        object idx = Evaluate(node.Idx, ctx, false);
                        if (obj == null || idx == null) return null;
                        List<object> list = obj as List<object>;
                        if (list != null)
                        {
                            double f = Ecma.ToNumber(idx);
                            if (f != Math.Floor(f) || f < 0 || f >= list.Count) return null;
                            return list[(int)f];
                        }
                        return MemberOf(obj, Ecma.ToJsString(idx));
                    }
                case "Assign":
                    return Ast.MakeAssign(node.Target, node.Val);
            }
            return null;
        }

        private static object EvalBinOp(Node node, EvalCtx ctx)
        {
            string op = node.Op;
            if (op == "&&")
            {
                object l = Evaluate(node.Left, ctx, false);
                return Ecma.Truthy(l) ? Evaluate(node.Right, ctx, false) : l;
            }
            if (op == "||")
            {
                object l = Evaluate(node.Left, ctx, false);
                return Ecma.Truthy(l) ? l : Evaluate(node.Right, ctx, false);
            }
            object left = Evaluate(node.Left, ctx, false);
            object right = Evaluate(node.Right, ctx, false);
            switch (op)
            {
                case "+":
                    if (left is string || right is string)
                        return Ecma.ToJsStringOrEmpty(left) + Ecma.ToJsStringOrEmpty(right);
                    return Ecma.ToNumber(left) + Ecma.ToNumber(right);
                case "-": return Ecma.ToNumber(left) - Ecma.ToNumber(right);
                case "*": return Ecma.ToNumber(left) * Ecma.ToNumber(right);
                case "/":
                    {
                        double d = Ecma.ToNumber(right);
                        return d == 0.0 ? 0.0 : Ecma.ToNumber(left) / d;
                    }
                case "%":
                    {
                        double d = Ecma.ToNumber(right);
                        return d == 0.0 ? 0.0 : Ecma.ToNumber(left) % d;
                    }
                case "==": return Ecma.LooseEquals(left, right);
                case "!=": return !Ecma.LooseEquals(left, right);
                case ">": return Ecma.ToNumber(left) > Ecma.ToNumber(right);
                case "<": return Ecma.ToNumber(left) < Ecma.ToNumber(right);
                case ">=": return Ecma.ToNumber(left) >= Ecma.ToNumber(right);
                case "<=": return Ecma.ToNumber(left) <= Ecma.ToNumber(right);
            }
            return null;
        }

        private static object EvalComp(Node node, EvalCtx ctx, bool schema)
        {
            string name = node.Name;
            if (Builtins.IsBuiltinFunction(name))
            {
                if (name == "Each") return EvalEach(node.Args, ctx, schema);
                return Builtins.CallFunction(name, EvalArgs(node, ctx, Builtins.BuiltinParams(name)));
            }
            if (Builtins.IsStep(name)) return EvalActionCall(node, ctx);
            LibFunction lf;
            if (ctx.Functions.TryGetValue(name, out lf)) return CallLibraryFunction(name, lf, node, ctx);
            if (ctx.Actions.Has(name))
            {
                OMap def = ctx.Actions.Get(name) as OMap ?? new OMap();
                OMap ps = def.Get("params") as OMap ?? new OMap();
                OMap args = CallArgs(node, ctx, ps);
                if (MissesRequired(args, ps)) return Ast.MakePlan(new List<object>());
                object checkedV = CheckValue(args, ps, name, "", ctx, true);
                if (Ast.IsInvalid(checkedV)) return Ast.MakePlan(new List<object>());
                OMap step = new OMap();
                step.Set("type", "custom_action");
                step.Set("name", name);
                step.Set("params", checkedV);
                step.Set("__own", Ast.OwnStep);
                List<object> steps = new List<object>();
                steps.Add(step);
                return Ast.MakePlan(steps);
            }
            if (node.MappedProps != null)
            {
                OMap props = new OMap();
                foreach (KeyValuePair<string, Node> kv in node.MappedProps)
                {
                    Node val = kv.Value;
                    bool bindable = ctx.Lib != null && ctx.Lib.IsBindable(name, kv.Key);
                    if (val.K == "StateRef" && schema && bindable)
                        props.Set(kv.Key, Ast.MakeAssign(val.N, Node.StateRef("$value")));
                    else if (val.K == "StateRef")
                        props.Set(kv.Key, schema ? ctx.State(val.N) : (object)val);
                    else props.Set(kv.Key, Evaluate(val, ctx, schema));
                }
                OMap el = Ast.MakeElement(name, props, false, true);
                if (node.ComponentId != null) el.Set("componentId", node.ComponentId);
                if (schema)
                {
                    foreach (string key in props.Keys())
                    {
                        object v = props.Get(key);
                        if (Ast.IsElement(v)) props.Set(key, EvaluateElement((OMap)v, ctx, null));
                        else if (v is List<object>)
                        {
                            List<object> arr = new List<object>();
                            foreach (object item in (List<object>)v)
                                arr.Add(Ast.IsElement(item) ? EvaluateElement((OMap)item, ctx, null) : item);
                            props.Set(key, arr);
                        }
                    }
                }
                return el;
            }
            return null;
        }

        private static OMap EvalArgs(Node node, EvalCtx ctx, List<ParamDef> ps)
        {
            OrderedMap<Node> named = node.MappedProps != null ? node.MappedProps : Materialize.NameArgs(node.Args, ps);
            OMap args = new OMap();
            foreach (KeyValuePair<string, Node> kv in named) args.Set(kv.Key, Evaluate(kv.Value, ctx, false));
            return args;
        }

        private static OMap CallArgs(Node node, EvalCtx ctx, OMap ps)
        {
            OMap propsMap = ps.Get("properties") as OMap ?? new OMap();
            List<ParamDef> plist = new List<ParamDef>();
            foreach (string n in propsMap.Keys()) { ParamDef p = new ParamDef(); p.Name = n; plist.Add(p); }
            OMap args = EvalArgs(node, ctx, plist);
            List<object> required = ps.Get("required") as List<object> ?? new List<object>();
            foreach (string key in args.Keys())
                if (args.Get(key) == null && !Ast.ContainsString(required, key)) args.Remove(key);
            return args;
        }

        private static object CheckValue(object value, object schema, string name, string path, EvalCtx ctx, bool strict)
        {
            MatCtx vctx = new MatCtx();
            object checkedV = Validation.ValidateValue(value, schema, name, path, vctx);
            foreach (OMap e in vctx.Errors) ctx.Report("@" + name + ": " + e.Get("message"));
            if (strict && vctx.Errors.Count > 0) return Ast.Invalid;
            return checkedV;
        }

        private static bool MissesRequired(OMap args, OMap ps)
        {
            OMap props = ps.Get("properties") as OMap ?? new OMap();
            List<object> required = ps.Get("required") as List<object> ?? new List<object>();
            foreach (object ko in required)
            {
                string key = ko as string;
                if (key == null) continue;
                if (args.Get(key) == null)
                {
                    OMap p = props.Get(key) as OMap;
                    if (!(p != null && p.Has("default"))) return true;
                }
            }
            return false;
        }

        private static object CallLibraryFunction(string name, LibFunction def, Node node, EvalCtx ctx)
        {
            OMap ps = def.Params;
            OMap raw = CallArgs(node, ctx, ps);
            if (MissesRequired(raw, ps)) return null;
            object args = CheckValue(raw, ps, name, "", ctx, false);
            if (Ast.IsInvalid(args)) return null;
            if (def.Fn == null)
            {
                ctx.Report("@" + name + " has no implementation");
                return null;
            }
            object result = def.Fn((OMap)args);
            if (!def.HasReturns) return result;
            object checkedV = CheckValue(result, def.Returns, name, "/returns", ctx, false);
            return Ast.IsInvalid(checkedV) ? null : checkedV;
        }

        private static bool IsForeignCustomStep(object s)
        {
            OMap m = s as OMap;
            return m != null && "custom_action".Equals(m.Get("type")) && !ReferenceEquals(m.Get("__own"), Ast.OwnStep);
        }

        /// <summary>Keep only custom steps that real calls made (data cannot pose as one).</summary>
        public static OMap OwnSteps(OMap plan)
        {
            List<object> steps = (List<object>)plan.Get("steps");
            bool allOwn = true;
            foreach (object s in steps) if (IsForeignCustomStep(s)) { allOwn = false; break; }
            if (allOwn) return plan;
            List<object> kept = new List<object>();
            foreach (object s in steps) if (!IsForeignCustomStep(s)) kept.Add(s);
            OMap copy = plan.Clone();
            copy.Set("steps", kept);
            return copy;
        }

        private static OMap FlattenPlans(List<object> values)
        {
            List<object> steps = new List<object>();
            foreach (object v in values)
            {
                if (Ast.IsActionPlan(v)) steps.AddRange((List<object>)((OMap)v).Get("steps"));
                else if (v is OMap && ((OMap)v).Has("type")) steps.Add(v);
            }
            return OwnSteps(Ast.MakePlan(steps));
        }

        private static OMap EvalActionCall(Node node, EvalCtx ctx)
        {
            string name = node.Name;
            List<Node> args = node.Args;
            if (name == "Action")
            {
                object list = args.Count > 0 ? Evaluate(args[0], ctx, false) : new List<object>();
                return FlattenPlans(list as List<object> ?? new List<object>());
            }
            OMap step = null;
            switch (name)
            {
                case "ToAssistant":
                    {
                        OMap a = EvalArgs(node, ctx, Builtins.BuiltinParams(name));
                        step = new OMap();
                        step.Set("type", "continue_conversation");
                        step.Set("message", a.Get("message") == null ? "" : Ecma.ToJsString(a.Get("message")));
                        if (a.Get("context") != null) step.Set("context", a.Get("context"));
                        break;
                    }
                case "OpenUrl":
                    {
                        OMap a = EvalArgs(node, ctx, Builtins.BuiltinParams(name));
                        step = new OMap();
                        step.Set("type", "open_url");
                        step.Set("url", a.Get("url") == null ? "" : Ecma.ToJsString(a.Get("url")));
                        break;
                    }
                case "Run":
                    if (args.Count > 0 && args[0].K == "RuntimeRef")
                    {
                        step = new OMap();
                        step.Set("type", "run");
                        step.Set("statementId", args[0].N);
                        step.Set("refType", args[0].RefType);
                    }
                    break;
                case "Set":
                    if (args.Count >= 2 && args[0].K == "StateRef")
                    {
                        step = new OMap();
                        step.Set("type", "set");
                        step.Set("target", args[0].N);
                        step.Set("valueAST", args[1]);
                    }
                    break;
                case "Reset":
                    {
                        List<object> targets = new List<object>();
                        foreach (Node a in args) if (a.K == "StateRef") targets.Add(a.N);
                        if (targets.Count > 0)
                        {
                            step = new OMap();
                            step.Set("type", "reset");
                            step.Set("targets", targets);
                        }
                        break;
                    }
            }
            List<object> steps = new List<object>();
            if (step != null) steps.Add(step);
            return Ast.MakePlan(steps);
        }

        private static List<Node> SubstList(List<Node> src, string varName, object value)
        {
            List<Node> o = new List<Node>();
            foreach (Node e in src) o.Add(SubstituteRef(e, varName, value));
            return o;
        }

        public static Node SubstituteRef(Node node, string varName, object value)
        {
            switch (node.K)
            {
                case "Ref":
                    return node.N == varName ? Ast.ToLiteralAst(value) : node;
                case "Member":
                    {
                        Node sub = SubstituteRef(node.Obj, varName, value);
                        if (sub.K == "Obj")
                        {
                            foreach (KeyValuePair<string, Node> e in sub.Entries)
                                if (e.Key == node.Field) return e.Value;
                        }
                        Node m = new Node("Member"); m.Obj = sub; m.Field = node.Field;
                        return m;
                    }
                case "Index":
                    {
                        Node o = new Node("Index");
                        o.Obj = SubstituteRef(node.Obj, varName, value); o.Idx = SubstituteRef(node.Idx, varName, value);
                        return o;
                    }
                case "BinOp":
                    {
                        Node o = new Node("BinOp"); o.Op = node.Op;
                        o.Left = SubstituteRef(node.Left, varName, value); o.Right = SubstituteRef(node.Right, varName, value);
                        return o;
                    }
                case "UnaryOp":
                    {
                        Node o = new Node("UnaryOp"); o.Op = node.Op; o.Operand = SubstituteRef(node.Operand, varName, value);
                        return o;
                    }
                case "Ternary":
                    {
                        Node o = new Node("Ternary");
                        o.Cond = SubstituteRef(node.Cond, varName, value);
                        o.Then = SubstituteRef(node.Then, varName, value);
                        o.Else = SubstituteRef(node.Else, varName, value);
                        return o;
                    }
                case "Arr":
                    {
                        Node o = new Node("Arr"); o.Els = SubstList(node.Els, varName, value);
                        return o;
                    }
                case "Obj":
                    {
                        Node o = new Node("Obj"); o.Entries = new List<KeyValuePair<string, Node>>();
                        foreach (KeyValuePair<string, Node> e in node.Entries)
                            o.Entries.Add(new KeyValuePair<string, Node>(e.Key, SubstituteRef(e.Value, varName, value)));
                        return o;
                    }
                case "Comp":
                    {
                        Node copy = node.Clone();
                        copy.Args = SubstList(node.Args, varName, value);
                        if (node.MappedProps != null)
                        {
                            OrderedMap<Node> mp = new OrderedMap<Node>();
                            foreach (KeyValuePair<string, Node> kv in node.MappedProps)
                                mp.Set(kv.Key, SubstituteRef(kv.Value, varName, value));
                            copy.MappedProps = mp;
                        }
                        return copy;
                    }
                case "Assign":
                    {
                        Node o = new Node("Assign"); o.Target = node.Target; o.Val = SubstituteRef(node.Val, varName, value);
                        return o;
                    }
            }
            return node;
        }

        private static object EvalEach(List<Node> args, EvalCtx ctx, bool schema)
        {
            if (args.Count < 3) return new List<object>();
            List<object> arr = Evaluate(args[0], ctx, false) as List<object>;
            if (arr == null) return new List<object>();
            string varName = null;
            if (args[1].K == "Ref") varName = args[1].N;
            else if (args[1].K == "Str") varName = (string)args[1].V;
            if (string.IsNullOrEmpty(varName)) return new List<object>();
            List<object> o = new List<object>();
            foreach (object item in arr)
            {
                Node sub = SubstituteRef(args[2], varName, item);
                EvalCtx child = ctx.Child(varName, item);
                object result = Evaluate(sub, child, schema);
                if (schema && Ast.IsElement(result)) result = EvaluateElement((OMap)result, child, null);
                o.Add(result);
            }
            return o;
        }

        // ---- tree evaluation (evaluate-tree / evaluate-prop) ----------------------

        /// <summary>Evaluate an element's props with bindings resolved. errors collects runtime errors.</summary>
        public static OMap EvaluateElement(OMap el, EvalCtx ctx, List<OMap> errors)
        {
            object dyn = el.Get("hasDynamicProps");
            if (dyn is bool && !(bool)dyn) return el;
            string typeName = (string)el.Get("typeName");
            OMap evaluated = new OMap();
            string[] curKey = new string[] { "" };
            EvalCtx pctx = ctx;
            if (errors != null)
            {
                pctx = ctx.WithReporter(delegate(string msg)
                {
                    OMap e = new OMap();
                    e.Set("source", "runtime");
                    e.Set("code", "runtime-error");
                    e.Set("component", typeName);
                    e.Set("statementId", el.Get("statementId"));
                    e.Set("message", "Evaluating prop \"" + curKey[0] + "\" on " + typeName + " failed: " + msg);
                    e.Set("hint", "Check the expression used for prop \"" + curKey[0] + "\"");
                    errors.Add(e);
                });
            }
            OMap props = (OMap)el.Get("props");
            foreach (KeyValuePair<string, object> kv in props)
            {
                curKey[0] = kv.Key;
                bool bindable = ctx.Lib != null && ctx.Lib.IsBindable(typeName, kv.Key);
                evaluated.Set(kv.Key, EvalProp(kv.Value, pctx, bindable, errors));
            }
            OMap copy = el.Clone();
            copy.Set("props", evaluated);
            return copy;
        }

        public static object EvalProp(object value, EvalCtx ctx, bool bindable, List<OMap> errors)
        {
            object r = EvalPropInner(value, ctx, bindable, errors);
            return Ast.IsActionPlan(r) ? OwnSteps((OMap)r) : r;
        }

        private static object EvalPropInner(object value, EvalCtx ctx, bool bindable, List<OMap> errors)
        {
            if (value == null) return value;
            Node node = value as Node;
            List<object> list = value as List<object>;
            OMap map = value as OMap;
            if (node == null && list == null && map == null) return value;
            if (Ast.IsReactiveAssign(value))
                return bindable ? value : ctx.State((string)map.Get("target"));
            if (node != null)
            {
                if (node.K == "StateRef" && bindable) return Ast.MakeAssign(node.N, Node.StateRef("$value"));
                object result = Evaluate(node, ctx, true);
                if (Ast.IsElement(result)) return EvaluateElement((OMap)result, ctx, errors);
                List<object> rl = result as List<object>;
                if (rl != null)
                {
                    List<object> arr = new List<object>();
                    foreach (object item in rl)
                        arr.Add(Ast.IsElement(item) ? EvaluateElement((OMap)item, ctx, errors) : item);
                    return arr;
                }
                if (Ast.IsReactiveAssign(result) && !bindable) return ctx.State((string)((OMap)result).Get("target"));
                return result;
            }
            if (list != null)
            {
                List<object> arr = new List<object>();
                foreach (object v in list) arr.Add(EvalProp(v, ctx, bindable, errors));
                return arr;
            }
            if (Ast.IsElement(map)) return EvaluateElement(map, ctx, errors);
            if (Ast.IsActionPlan(map)) return map;
            bool needs = false;
            foreach (object v in map.Values())
                if (v is OMap || v is List<object> || v is Node) { needs = true; break; }
            if (needs)
            {
                OMap o = new OMap();
                foreach (KeyValuePair<string, object> kv in map) o.Set(kv.Key, EvalProp(kv.Value, ctx, bindable, errors));
                return o;
            }
            return value;
        }
    }
}
