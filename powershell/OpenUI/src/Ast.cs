// AST nodes and element/plan helpers shared by the parser, evaluator and runtime.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    /// <summary>Marker objects: INVALID, UNDEFINED (JavaScript undefined) and OWN_STEP.</summary>
    public sealed class Sentinel
    {
        public readonly string Label;
        public Sentinel(string label) { Label = label; }
        public override string ToString() { return "<" + Label + ">"; }
    }

    /// <summary>
    /// One AST node. K is the kind: Comp, Str, Num, Bool, Null, Arr, Obj, Ref, Ph, StateRef,
    /// RuntimeRef, BinOp, UnaryOp, Ternary, Member, Index, Assign. Only the fields of the
    /// kind in use are set.
    /// </summary>
    public sealed class Node
    {
        public string K;
        public object V;                          // Str (string), Num (double), Bool (bool)
        public string Name;                       // Comp
        public List<Node> Args;                   // Comp
        public bool Fn;                           // Comp: written with a leading @
        public OrderedMap<Node> MappedProps;      // Comp: positional args mapped to names
        public string ComponentId;                // Comp
        public bool Stamped;                      // Comp: component ids were assigned
        public string N;                          // Ref, StateRef, RuntimeRef, Ph
        public string RefType;                    // RuntimeRef: "query" | "mutation"
        public string Op;                         // BinOp, UnaryOp
        public Node Left, Right;                  // BinOp
        public Node Operand;                      // UnaryOp
        public Node Cond, Then, Else;             // Ternary
        public Node Obj;                          // Member, Index
        public string Field;                      // Member
        public Node Idx;                          // Index
        public string Target;                     // Assign
        public Node Val;                          // Assign
        public List<Node> Els;                    // Arr
        public List<KeyValuePair<string, Node>> Entries;  // Obj

        public Node(string kind) { K = kind; }

        /// <summary>Shallow copy (like Dictionary.duplicate()).</summary>
        public Node Clone() { return (Node)MemberwiseClone(); }

        public static Node Null() { return new Node("Null"); }
        public static Node Str(string s) { Node n = new Node("Str"); n.V = s; return n; }
        public static Node Num(double d) { Node n = new Node("Num"); n.V = d; return n; }
        public static Node Bool(bool b) { Node n = new Node("Bool"); n.V = b; return n; }
        public static Node StateRef(string name) { Node n = new Node("StateRef"); n.N = name; return n; }
        public static Node Ph(string name) { Node n = new Node("Ph"); n.N = name; return n; }
        public static Node Ref(string name) { Node n = new Node("Ref"); n.N = name; return n; }
        public static Node Comp(string name, List<Node> args)
        {
            Node n = new Node("Comp"); n.Name = name; n.Args = args; return n;
        }
    }

    /// <summary>Literal wrapper so a literal null can be told apart from "not a literal".</summary>
    public sealed class Lit
    {
        public object V;
        public Lit(object v) { V = v; }
    }

    public static class Ast
    {
        /// <summary>Returned by validators for a value that cannot be used.</summary>
        public static readonly Sentinel Invalid = new Sentinel("invalid");
        /// <summary>Stands for JavaScript undefined (an absent value) where null is not the same.</summary>
        public static readonly Sentinel Undefined = new Sentinel("undefined");
        /// <summary>Marks action steps created by real custom-action calls.</summary>
        public static readonly Sentinel OwnStep = new Sentinel("own-step");

        public static bool IsInvalid(object v) { return ReferenceEquals(v, Invalid); }
        public static bool IsUndefined(object v) { return ReferenceEquals(v, Undefined); }
        public static bool IsAst(object v) { return v is Node; }

        public static bool IsRuntimeExpr(Node n)
        {
            switch (n.K)
            {
                case "StateRef": case "RuntimeRef": case "BinOp": case "UnaryOp":
                case "Ternary": case "Member": case "Index": case "Assign":
                    return true;
            }
            return false;
        }

        public static bool IsElement(object v)
        {
            OMap m = v as OMap;
            if (m == null) return false;
            return "element".Equals(m.Get("type")) && m.Get("typeName") is string
                && m.Get("props") is OMap && m.Get("partial") is bool;
        }

        public static bool IsActionPlan(object v)
        {
            OMap m = v as OMap;
            return m != null && m.Get("steps") is List<object>;
        }

        public static bool IsReactiveAssign(object v)
        {
            OMap m = v as OMap;
            return m != null && "assign".Equals(m.Get("__reactive"));
        }

        public static OMap MakeElement(string typeName, OMap props, bool partial, bool dynamic)
        {
            OMap e = new OMap();
            e.Set("type", "element");
            e.Set("typeName", typeName);
            e.Set("props", props);
            e.Set("partial", partial);
            e.Set("hasDynamicProps", dynamic);
            return e;
        }

        public static OMap MakeAssign(string target, Node expr)
        {
            OMap a = new OMap();
            a.Set("__reactive", "assign");
            a.Set("target", target);
            a.Set("expr", expr);
            return a;
        }

        public static OMap MakePlan(List<object> steps)
        {
            return new OMap().Put("steps", steps);
        }

        /// <summary>Visit every node (pre-order).</summary>
        public static void Walk(Node node, Action<Node> visit)
        {
            visit(node);
            switch (node.K)
            {
                case "Comp":
                    foreach (Node a in node.Args) Walk(a, visit);
                    if (node.MappedProps != null)
                        foreach (Node v in node.MappedProps.Values()) Walk(v, visit);
                    break;
                case "Arr":
                    foreach (Node e in node.Els) Walk(e, visit);
                    break;
                case "Obj":
                    foreach (KeyValuePair<string, Node> e in node.Entries) Walk(e.Value, visit);
                    break;
                case "BinOp":
                    Walk(node.Left, visit); Walk(node.Right, visit);
                    break;
                case "UnaryOp":
                    Walk(node.Operand, visit);
                    break;
                case "Ternary":
                    Walk(node.Cond, visit); Walk(node.Then, visit); Walk(node.Else, visit);
                    break;
                case "Member":
                    Walk(node.Obj, visit);
                    break;
                case "Index":
                    Walk(node.Obj, visit); Walk(node.Idx, visit);
                    break;
                case "Assign":
                    Walk(node.Val, visit);
                    break;
            }
        }

        public static Node ToLiteralAst(object value)
        {
            if (value == null) return Node.Null();
            if (value is string) return Node.Str((string)value);
            if (value is double) return Node.Num((double)value);
            if (value is bool) return Node.Bool((bool)value);
            List<object> list = value as List<object>;
            if (list != null)
            {
                Node n = new Node("Arr");
                n.Els = new List<Node>();
                foreach (object v in list) n.Els.Add(ToLiteralAst(v));
                return n;
            }
            OMap map = value as OMap;
            if (map != null)
            {
                Node n = new Node("Obj");
                n.Entries = new List<KeyValuePair<string, Node>>();
                foreach (KeyValuePair<string, object> kv in map)
                    n.Entries.Add(new KeyValuePair<string, Node>(kv.Key, ToLiteralAst(kv.Value)));
                return n;
            }
            return Node.Null();
        }

        /// <summary>Literal value of a literal-only AST wrapped in Lit; null when not literal.</summary>
        public static Lit LiteralValue(Node node)
        {
            switch (node.K)
            {
                case "Str": case "Num": case "Bool":
                    return new Lit(node.V);
                case "Null":
                    return new Lit(null);
                case "Arr":
                    List<object> arr = new List<object>();
                    foreach (Node e in node.Els)
                    {
                        Lit l = LiteralValue(e);
                        if (l == null) return null;
                        arr.Add(l.V);
                    }
                    return new Lit(arr);
                case "Obj":
                    OMap o = new OMap();
                    foreach (KeyValuePair<string, Node> e in node.Entries)
                    {
                        Lit l = LiteralValue(e.Value);
                        if (l == null) return null;
                        o.Set(e.Key, l.V);
                    }
                    return new Lit(o);
            }
            return null;
        }

        /// <summary>JavaScript === with identity for containers and sentinels.</summary>
        public static bool Same(object a, object b)
        {
            return Ecma.StrictEquals(a, b);
        }

        public static bool ContainsString(List<object> list, string s)
        {
            foreach (object o in list) if (s.Equals(o)) return true;
            return false;
        }
    }
}
