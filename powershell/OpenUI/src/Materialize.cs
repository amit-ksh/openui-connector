// Schema-aware lowering of statement ASTs (references resolved, positional args mapped to
// named props, props validated). Literal values become plain data, components become
// element maps, runtime expressions stay as AST nodes.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public static class Materialize
    {
        public static bool ContainsDynamic(object v)
        {
            if (v == null) return false;
            if (Ast.IsAst(v)) return true;
            List<object> list = v as List<object>;
            if (list != null)
            {
                foreach (object x in list) if (ContainsDynamic(x)) return true;
                return false;
            }
            OMap m = v as OMap;
            if (m == null) return false;
            if (Ast.IsElement(m))
            {
                if (m.Has("hasDynamicProps")) { object h = m.Get("hasDynamicProps"); return h is bool && (bool)h; }
                foreach (object x in ((OMap)m.Get("props")).Values()) if (ContainsDynamic(x)) return true;
                return false;
            }
            if (m.Get("steps") is List<object>) return true;
            foreach (object x in m.Values()) if (ContainsDynamic(x)) return true;
            return false;
        }

        public static OMap WithStatementId(OMap el, string id)
        {
            if (!el.Has("statementId") || id.Equals(el.Get("statementId")))
            {
                el.Set("statementId", id);
                return el;
            }
            OMap copy = el.Clone();
            copy.Set("statementId", id);
            return copy;
        }

        public static object ResolveRef(string name, MatCtx ctx, string mode)
        {
            Node target;
            if (ctx.Visited.Contains(name) || !ctx.Syms.TryGetValue(name, out target))
            {
                ctx.Unres.Add(name);
                if (mode == "expr") { return Node.Ph(name); }
                return null;
            }
            if (ctx.Unreached != null) ctx.Unreached.Remove(name);
            if (target.K == "Comp" && Builtins.IsReserved(target.Name))
            {
                Node rr = new Node("RuntimeRef");
                rr.N = name;
                rr.RefType = target.Name == "Mutation" ? "mutation" : "query";
                return rr;
            }
            string key = mode + ":" + name;
            object cached;
            if (ctx.Memo.TryGetValue(key, out cached)) return cached;
            ctx.Visited.Add(name);
            string prev = ctx.CurrentStatementId;
            ctx.CurrentStatementId = name;
            int before = ctx.Unres.Count;
            object value;
            if (mode == "value")
            {
                value = MaterializeValue(target, ctx);
                if (Ast.IsElement(value)) value = WithStatementId((OMap)value, name);
            }
            else value = MaterializeExpr(target, ctx);
            if (ctx.Unres.Count == before) ctx.Memo[key] = value;
            ctx.CurrentStatementId = prev;
            ctx.Visited.Remove(name);
            return value;
        }

        public static bool IsRuntimeCall(string name, MatCtx ctx)
        {
            return CallDefsOf(ctx).ContainsKey(name) || Builtins.IsReserved(name);
        }

        private static Dictionary<string, CallDef> CallDefsOf(MatCtx ctx)
        {
            return ctx.Lib != null ? ctx.Lib.CallDefs : Builtins.BuiltinCallDefs();
        }

        public static OrderedMap<Node> NameArgs(List<Node> args, List<ParamDef> ps)
        {
            OrderedMap<Node> named = new OrderedMap<Node>();
            int n = Math.Min(ps.Count, args.Count);
            for (int i = 0; i < n; i++) named.Set(ps[i].Name, args[i]);
            return named;
        }

        /// <summary>Check a library call's literal args. Returns the named args or null when invalid.</summary>
        public static OrderedMap<Node> MapCallArgs(string name, List<Node> args, CallDef def, MatCtx ctx)
        {
            List<ParamDef> ps = def.Params;
            if (args.Count > ps.Count)
            {
                Issue ex = new Issue("excess-args"); ex.Declared = ps.Count; ex.Got = args.Count;
                Validation.PushIssue(ctx, name, "", ex);
            }
            OrderedMap<Node> mapped = NameArgs(args, ps);
            bool invalid = false;
            int errorsBefore = ctx.Errors.Count;
            foreach (ParamDef p in ps)
            {
                bool hasArg = mapped.Has(p.Name);
                Lit lit = hasArg ? Ast.LiteralValue(mapped.Get(p.Name)) : new Lit(null);
                if (lit == null) continue;
                if (lit.V == null)
                {
                    if (!p.Required || p.HasDefault) continue;
                    Issue ni = new Issue(hasArg ? "null-required" : "missing-required");
                    ni.Signature = Validation.ParamsSignature(name, ps);
                    Validation.PushIssue(ctx, name, "/" + p.Name, ni);
                    invalid = true;
                    continue;
                }
                object next = Validation.ValidateValue(lit.V, p.Schema, name, "/" + p.Name, ctx);
                if (Ast.IsInvalid(next)) next = Validation.ResolveInvalid(p.Required, p.HasDefault, p.Default);
                if (Ast.IsInvalid(next)) invalid = true;
                else if (Ast.IsUndefined(next)) mapped.Remove(p.Name);
                else if (!Ast.Same(next, lit.V)) mapped.Set(p.Name, Ast.ToLiteralAst(next));
            }
            if (def.Kind == "action" && ctx.Errors.Count > errorsBefore) invalid = true;
            return invalid ? null : mapped;
        }

        private static Node MaterializeCall(Node node, MatCtx ctx, HashSet<string> scoped)
        {
            List<Node> args = new List<Node>();
            foreach (Node a in node.Args) args.Add(Expr(a, ctx, scoped));
            CallDef def;
            CallDefsOf(ctx).TryGetValue(node.Name, out def);
            Node copy = node.Clone();
            copy.Args = args;
            if (def == null || def.Lazy) return copy;
            OrderedMap<Node> mapped = def.Builtin ? NameArgs(args, def.Params) : MapCallArgs(node.Name, args, def, ctx);
            if (mapped != null) { copy.MappedProps = mapped; return copy; }
            if (def.Kind == "action")
            {
                List<Node> inner = new List<Node>();
                Node arr = new Node("Arr"); arr.Els = new List<Node>();
                inner.Add(arr);
                return Node.Comp("Action", inner);
            }
            return Node.Null();
        }

        private static Node MaterializeLazy(Node node, MatCtx ctx, HashSet<string> scoped)
        {
            CallDef def;
            CallDefsOf(ctx).TryGetValue(node.Name, out def);
            if (def == null || def.Kind != "function" || !def.Lazy || node.Args.Count < 3) return null;
            Node varArg = node.Args[1];
            string varName = null;
            if (varArg.K == "Ref") varName = varArg.N;
            else if (varArg.K == "Str") varName = (string)varArg.V;
            if (string.IsNullOrEmpty(varName)) return null;
            HashSet<string> next = new HashSet<string>(scoped);
            next.Add(varName);
            List<Node> args = new List<Node>();
            for (int i = 0; i < node.Args.Count; i++)
                args.Add(i == 1 ? node.Args[i] : Expr(node.Args[i], ctx, next));
            Node copy = node.Clone();
            copy.Args = args;
            return copy;
        }

        private static List<string> Available(MatCtx ctx)
        {
            return ctx.Lib != null ? new List<string>(ctx.Lib.ComponentNames) : new List<string>();
        }

        private static Node Expr(Node node, MatCtx ctx, HashSet<string> scoped)
        {
            switch (node.K)
            {
                case "Ref":
                    return scoped.Contains(node.N) ? node : (Node)ResolveRef(node.N, ctx, "expr");
                case "Ph":
                    return node;
                case "Comp":
                    {
                        string name = node.Name;
                        if (node.Fn && !IsRuntimeCall(name, ctx))
                        {
                            Validation.PushIssue(ctx, name, "", new Issue("unknown-function"));
                            return Node.Null();
                        }
                        Node lazy = MaterializeLazy(node, ctx, scoped);
                        if (lazy != null) return lazy;
                        if (IsRuntimeCall(name, ctx)) return MaterializeCall(node, ctx, scoped);
                        List<Node> rec = new List<Node>();
                        foreach (Node a in node.Args) rec.Add(Expr(a, ctx, scoped));
                        Node copy = node.Clone();
                        copy.Args = rec;
                        if (ctx.Lib != null && ctx.Lib.HasComponent(name))
                        {
                            copy.MappedProps = NameArgs(rec, ctx.Lib.Components[name]);
                            return copy;
                        }
                        Issue uc = new Issue("unknown-component"); uc.Available = Available(ctx);
                        Validation.PushIssue(ctx, name, "", uc);
                        return copy;
                    }
                case "Arr":
                    {
                        Node o = new Node("Arr"); o.Els = new List<Node>();
                        foreach (Node e in node.Els) o.Els.Add(Expr(e, ctx, scoped));
                        return o;
                    }
                case "Obj":
                    {
                        Node o = new Node("Obj"); o.Entries = new List<KeyValuePair<string, Node>>();
                        foreach (KeyValuePair<string, Node> e in node.Entries)
                            o.Entries.Add(new KeyValuePair<string, Node>(e.Key, Expr(e.Value, ctx, scoped)));
                        return o;
                    }
                case "BinOp":
                    {
                        Node o = new Node("BinOp"); o.Op = node.Op;
                        o.Left = Expr(node.Left, ctx, scoped); o.Right = Expr(node.Right, ctx, scoped);
                        return o;
                    }
                case "UnaryOp":
                    {
                        Node o = new Node("UnaryOp"); o.Op = node.Op; o.Operand = Expr(node.Operand, ctx, scoped);
                        return o;
                    }
                case "Ternary":
                    {
                        Node o = new Node("Ternary");
                        o.Cond = Expr(node.Cond, ctx, scoped); o.Then = Expr(node.Then, ctx, scoped); o.Else = Expr(node.Else, ctx, scoped);
                        return o;
                    }
                case "Member":
                    {
                        Node o = new Node("Member"); o.Obj = Expr(node.Obj, ctx, scoped); o.Field = node.Field;
                        return o;
                    }
                case "Index":
                    {
                        Node o = new Node("Index"); o.Obj = Expr(node.Obj, ctx, scoped); o.Idx = Expr(node.Idx, ctx, scoped);
                        return o;
                    }
                case "Assign":
                    {
                        Node o = new Node("Assign"); o.Target = node.Target; o.Val = Expr(node.Val, ctx, scoped);
                        return o;
                    }
            }
            return node;
        }

        public static Node MaterializeExpr(Node node, MatCtx ctx)
        {
            return Expr(node, ctx, new HashSet<string>());
        }

        public static object MaterializeValue(Node node, MatCtx ctx)
        {
            switch (node.K)
            {
                case "Ref": return ResolveRef(node.N, ctx, "value");
                case "Str": case "Num": case "Bool": return node.V;
                case "Null": case "Ph": return null;
                case "Arr":
                    {
                        List<object> items = new List<object>();
                        foreach (Node e in node.Els)
                        {
                            if (e.K == "Ph") continue;
                            object v = MaterializeValue(e, ctx);
                            if (v == null && (e.K == "Comp" || e.K == "Ref")) continue;
                            items.Add(v);
                        }
                        return items;
                    }
                case "Obj":
                    {
                        OMap o = new OMap();
                        foreach (KeyValuePair<string, Node> e in node.Entries) o.Set(e.Key, MaterializeValue(e.Value, ctx));
                        return o;
                    }
                case "Comp": return MaterializeComponent(node, ctx);
            }
            if (Ast.IsRuntimeExpr(node)) return MaterializeExpr(node, ctx);
            return node;
        }

        private static object MaterializeComponent(Node node, MatCtx ctx)
        {
            string name = node.Name;
            List<Node> args = node.Args;
            if (node.Fn && !IsRuntimeCall(name, ctx))
            {
                Validation.PushIssue(ctx, name, "", new Issue("unknown-function"));
                return null;
            }
            if (Builtins.IsReserved(name))
            {
                Validation.PushIssue(ctx, name, "", new Issue("inline-reserved"));
                return null;
            }
            if (IsRuntimeCall(name, ctx))
            {
                Node lazy = MaterializeLazy(node, ctx, new HashSet<string>());
                if (lazy != null) return lazy;
                return MaterializeCall(node, ctx, new HashSet<string>());
            }
            if (ctx.Lib == null || !ctx.Lib.HasComponent(name))
            {
                Issue uc = new Issue("unknown-component"); uc.Available = Available(ctx);
                Validation.PushIssue(ctx, name, "", uc);
                return null;
            }
            List<ParamDef> ps = ctx.Lib.Components[name];
            OMap props = new OMap();
            bool drop = false;
            int n = Math.Min(ps.Count, args.Count);
            for (int i = 0; i < n; i++)
            {
                ParamDef p = ps[i];
                object value = MaterializeValue(args[i], ctx);
                props.Set(p.Name, value);
                if (p.Schema == null) continue;
                object next = Validation.ValidateValue(value, p.Schema, name, "/" + p.Name, ctx);
                if (Ast.IsInvalid(next))
                {
                    next = Validation.ResolveInvalid(p.Required, p.HasDefault, p.Default);
                    if (Ast.IsInvalid(next)) drop = true;
                    else if (Ast.IsUndefined(next)) props.Remove(p.Name);
                }
                if (!Ast.IsInvalid(next) && !Ast.IsUndefined(next)) props.Set(p.Name, next);
            }
            if (args.Count > ps.Count)
            {
                Issue ex = new Issue("excess-args"); ex.Declared = ps.Count; ex.Got = args.Count;
                Validation.PushIssue(ctx, name, "", ex);
            }
            List<ParamDef> stillInvalid = new List<ParamDef>();
            foreach (ParamDef p in ps)
            {
                if (p.Required && (!props.Has(p.Name) || props.Get(p.Name) == null))
                {
                    if (p.HasDefault) props.Set(p.Name, p.Default);
                    else stillInvalid.Add(p);
                }
            }
            if (stillInvalid.Count > 0)
            {
                foreach (ParamDef p in stillInvalid)
                {
                    Issue ni = new Issue(props.Has(p.Name) ? "null-required" : "missing-required");
                    ni.Signature = Validation.ParamsSignature(name, ps);
                    Validation.PushIssue(ctx, name, "/" + p.Name, ni);
                }
                return null;
            }
            if (drop) return null;
            bool dynamic = false;
            foreach (object v in props.Values())
                if (ContainsDynamic(v)) { dynamic = true; break; }
            OMap el = Ast.MakeElement(name, props, ctx.Partial, dynamic);
            if (node.ComponentId != null) el.Set("componentId", node.ComponentId);
            return el;
        }
    }
}
