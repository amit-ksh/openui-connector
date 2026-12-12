// Element tree -> OpenUI Lang source (language.md 9.2).
using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    public static class Serialize
    {
        private static readonly Regex KeyRe = new Regex(@"^[A-Za-z_$][A-Za-z0-9_$]*$");

        private static int Precedence(string op)
        {
            switch (op)
            {
                case "||": return 2;
                case "&&": return 3;
                case "==": case "!=": return 4;
                case ">": case "<": case ">=": case "<=": return 5;
                case "+": case "-": return 6;
                case "*": case "/": case "%": return 7;
            }
            return 0;
        }

        public static string AstToSource(Node node, Dictionary<string, CallDef> calls)
        {
            switch (node.K)
            {
                case "Str": return Json.Quote((string)node.V);
                case "Num": return Ecma.NumberToString((double)node.V);
                case "Bool": return (bool)node.V ? "true" : "false";
                case "Null": return "null";
                case "Ph": case "StateRef": case "RuntimeRef": case "Ref": return node.N;
                case "Arr":
                    {
                        List<string> parts = new List<string>();
                        foreach (Node e in node.Els) parts.Add(AstToSource(e, calls));
                        return "[" + string.Join(", ", parts.ToArray()) + "]";
                    }
                case "Obj":
                    {
                        List<string> parts = new List<string>();
                        foreach (KeyValuePair<string, Node> e in node.Entries)
                            parts.Add((KeyRe.IsMatch(e.Key) ? e.Key : Json.Quote(e.Key)) + ": " + AstToSource(e.Value, calls));
                        return "{" + string.Join(", ", parts.ToArray()) + "}";
                    }
                case "BinOp":
                    {
                        int prec = Precedence(node.Op);
                        return Operand(node.Left, prec, calls) + " " + node.Op + " " + Operand(node.Right, prec + 1, calls);
                    }
                case "UnaryOp": return node.Op + Operand(node.Operand, 8, calls);
                case "Ternary":
                    return Operand(node.Cond, 2, calls) + " ? " + Operand(node.Then, 2, calls) + " : " + Operand(node.Else, 2, calls);
                case "Member": return Operand(node.Obj, 9, calls) + "." + node.Field;
                case "Index": return Operand(node.Obj, 9, calls) + "[" + AstToSource(node.Idx, calls) + "]";
                case "Assign": return node.Target + " = " + AstToSource(node.Val, calls);
                case "Comp":
                    {
                        List<string> parts = new List<string>();
                        foreach (Node a in node.Args) parts.Add(AstToSource(a, calls));
                        string prefix = calls.ContainsKey(node.Name) && node.Name != "Action" ? "@" : "";
                        return prefix + node.Name + "(" + string.Join(", ", parts.ToArray()) + ")";
                    }
            }
            return "null";
        }

        private static string Operand(Node node, int minPrec, Dictionary<string, CallDef> calls)
        {
            string inner = AstToSource(node, calls);
            int prec = 10;
            switch (node.K)
            {
                case "Ternary": prec = 1; break;
                case "BinOp": prec = Precedence(node.Op); break;
                case "UnaryOp": prec = 8; break;
            }
            return prec < minPrec ? "(" + inner + ")" : inner;
        }

        private sealed class Collector
        {
            public HashSet<string> Ids = new HashSet<string>();
            public List<KeyValuePair<string, string>> Lines = new List<KeyValuePair<string, string>>();
        }

        private static string ValueSource(object v, Library lib, Collector col)
        {
            if (v == null) return "null";
            if (v is string) return Json.Quote((string)v);
            if (v is double) return Ecma.NumberToString((double)v);
            if (v is bool) return (bool)v ? "true" : "false";
            if (Ast.IsElement(v))
            {
                OMap el = (OMap)v;
                string sid = el.Get("statementId") as string;
                if (sid != null)
                {
                    if (!col.Ids.Contains(sid))
                    {
                        string expr = ElementExpr(el, lib, col);
                        if (!col.Ids.Contains(sid))
                        {
                            col.Ids.Add(sid);
                            col.Lines.Add(new KeyValuePair<string, string>(sid, sid + " = " + expr));
                        }
                    }
                    return sid;
                }
                return ElementExpr(el, lib, col);
            }
            Node node = v as Node;
            if (node != null) return AstToSource(node, lib.CallDefs);
            List<object> list = v as List<object>;
            if (list != null)
            {
                List<string> parts = new List<string>();
                foreach (object x in list) parts.Add(ValueSource(x, lib, col));
                return "[" + string.Join(", ", parts.ToArray()) + "]";
            }
            OMap map = v as OMap;
            if (map != null)
            {
                List<string> parts = new List<string>();
                foreach (KeyValuePair<string, object> kv in map) parts.Add(kv.Key + ": " + ValueSource(kv.Value, lib, col));
                return "{" + string.Join(", ", parts.ToArray()) + "}";
            }
            return "null";
        }

        private static string ElementExpr(OMap el, Library lib, Collector col)
        {
            string name = (string)el.Get("typeName");
            OMap props = (OMap)el.Get("props");
            List<ParamDef> ps;
            if (lib.Components.TryGetValue(name, out ps))
            {
                List<string> args = new List<string>();
                foreach (ParamDef p in ps) args.Add(ValueSource(props.Get(p.Name), lib, col));
                while (args.Count > 0 && args[args.Count - 1] == "null")
                {
                    ParamDef p = ps[args.Count - 1];
                    if (p.Required) break;
                    args.RemoveAt(args.Count - 1);
                }
                return name + "(" + string.Join(", ", args.ToArray()) + ")";
            }
            List<string> parts = new List<string>();
            foreach (KeyValuePair<string, object> kv in props) parts.Add(ValueSource(kv.Value, lib, col));
            return name + "(" + string.Join(", ", parts.ToArray()) + ")";
        }

        public static string TreeToSource(OMap root, Library lib) { return TreeToSource(root, lib, null); }

        public static string TreeToSource(OMap root, Library lib, OMap stateDecls)
        {
            Collector col = new Collector();
            string rootExpr = ElementExpr(root, lib, col);
            string rootId = root.Get("statementId") as string ?? "root";
            List<string> lines = new List<string>();
            lines.Add(rootId + " = " + rootExpr);
            foreach (KeyValuePair<string, string> e in col.Lines)
                if (e.Key != rootId) lines.Add(e.Value);
            if (stateDecls != null)
                foreach (KeyValuePair<string, object> kv in stateDecls)
                    if (kv.Value != null) lines.Add(kv.Key + " = " + ValueSource(kv.Value, lib, col));
            return string.Join("\n", lines.ToArray());
        }
    }
}
