// OpenUI Lang parser: batch (Parse) and streaming (Parser.Stream).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    public sealed class ParseMeta
    {
        public bool Incomplete = true;
        public List<string> Unresolved = new List<string>();
        public List<string> Orphaned = new List<string>();
        public int StatementCount;
        /// <summary>Error objects: code, component, path, message, statementId, hint?, severity?.</summary>
        public List<OMap> Errors = new List<OMap>();
    }

    public sealed class QueryStatement
    {
        public string StatementId;
        public Node ToolAST, ArgsAST, DefaultsAST, RefreshAST;
        public bool Complete = true;
        public List<string> Deps = new List<string>();
        public List<string> WaitFor = new List<string>();
    }

    public sealed class MutationStatement
    {
        public string StatementId;
        public Node ToolAST, ArgsAST;
    }

    /// <summary>The result of a parse: always valid, even for partial input.</summary>
    public sealed class ParseResult
    {
        /// <summary>Root element map, or null.</summary>
        public OMap Root;
        /// <summary>Set only when the entry is a runtime expression such as a ternary.</summary>
        public Node RootExpression;
        public ParseMeta Meta = new ParseMeta();
        /// <summary>"$name" -> default value.</summary>
        public OMap StateDeclarations = new OMap();
        public List<QueryStatement> QueryStatements = new List<QueryStatement>();
        public List<MutationStatement> MutationStatements = new List<MutationStatement>();
        /// <summary>name -> expression AST as parsed (for tooling).</summary>
        public OMap Statements = new OMap();
    }

    /// <summary>A classified statement: Kind is value, state, query or mutation.</summary>
    public sealed class Stmt
    {
        public string Kind;
        public string Id;
        public Node Expr;
    }

    public sealed class Parser
    {
        private readonly Library _lib;

        public Parser(Library library) { _lib = library; }

        public static ParseResult EmptyResult(bool incomplete)
        {
            ParseResult r = new ParseResult();
            r.Meta.Incomplete = incomplete;
            return r;
        }

        public static List<string> CollectStateRefs(Node node)
        {
            List<string> refs = new List<string>();
            if (node == null) return refs;
            Ast.Walk(node, delegate(Node cur)
            {
                if (cur.K == "StateRef" && !refs.Contains(cur.N)) refs.Add(cur.N);
            });
            return refs;
        }

        private static List<string> CollectQueryReads(Node[] nodes)
        {
            List<string> reads = new List<string>();
            foreach (Node node in nodes)
            {
                if (node == null) continue;
                Ast.Walk(node, delegate(Node cur)
                {
                    if (cur.K == "RuntimeRef" && cur.RefType == "query" && !reads.Contains(cur.N)) reads.Add(cur.N);
                });
            }
            return reads;
        }

        private static List<List<string>> FindQueryCycles(List<QueryStatement> queries)
        {
            Dictionary<string, int> order = new Dictionary<string, int>();
            Dictionary<string, List<string>> reads = new Dictionary<string, List<string>>();
            for (int i = 0; i < queries.Count; i++)
            {
                order[queries[i].StatementId] = i;
                reads[queries[i].StatementId] = queries[i].WaitFor;
            }
            HashSet<string> done = new HashSet<string>();
            List<string> path = new List<string>();
            List<List<string>> cycles = new List<List<string>>();
            Action<string> visit = null;
            visit = delegate(string id)
            {
                path.Add(id);
                foreach (string dep in reads[id])
                {
                    int at = path.IndexOf(dep);
                    if (at >= 0)
                    {
                        List<string> cyc = path.GetRange(at, path.Count - at);
                        Ecma.StableSort(cyc, delegate(string a, string b) { return order[a].CompareTo(order[b]); });
                        cycles.Add(cyc);
                    }
                    else if (reads.ContainsKey(dep) && !done.Contains(dep)) visit(dep);
                }
                path.RemoveAt(path.Count - 1);
                done.Add(id);
            };
            foreach (QueryStatement q in queries)
                if (!done.Contains(q.StatementId)) visit(q.StatementId);
            return cycles;
        }

        private static bool OnlyBuiltinFunctions(Node node)
        {
            bool ok = true;
            Ast.Walk(node, delegate(Node cur)
            {
                if (cur.K == "Comp" && !Builtins.IsBuiltinFunction(cur.Name)) ok = false;
            });
            return ok;
        }

        private static object StateDefault(object value, OMap declared)
        {
            Node node = value as Node;
            if (node != null)
            {
                if (!OnlyBuiltinFunctions(node)) return null;
                EvalCtx ectx = new EvalCtx();
                ectx.GetState = delegate(string name) { return declared.Get(name); };
                ectx.ResolveRefFn = delegate(string name) { return null; };
                return Evaluator.Evaluate(node, ectx, false);
            }
            List<object> list = value as List<object>;
            if (list != null)
            {
                List<object> o = new List<object>();
                foreach (object item in list) o.Add(StateDefault(item, declared));
                return o;
            }
            OMap map = value as OMap;
            if (map != null && !Ast.IsElement(map))
            {
                OMap o = new OMap();
                foreach (KeyValuePair<string, object> kv in map) o.Set(kv.Key, StateDefault(kv.Value, declared));
                return o;
            }
            return value;
        }

        /// <summary>Classify a raw statement.</summary>
        public static Stmt Classify(RawStmt raw, Node expr)
        {
            Stmt s = new Stmt();
            s.Id = raw.Id;
            s.Expr = expr;
            if (expr.K == "Comp" && expr.Name == "Query") s.Kind = "query";
            else if (expr.K == "Comp" && expr.Name == "Mutation") s.Kind = "mutation";
            else if (raw.IdT == T.STATEVAR) s.Kind = "state";
            else s.Kind = "value";
            return s;
        }

        private static bool IsComponentCall(Node node)
        {
            return node != null && node.K == "Comp" && !node.Fn && !Builtins.IsBuiltin(node.Name) && !Builtins.IsReserved(node.Name);
        }

        private sealed class Entry { public string Id; public bool Fallback; }

        private Entry PickEntry(OrderedMap<Stmt> stmtMap)
        {
            Entry e = new Entry();
            if (stmtMap.Has("root")) { e.Id = "root"; e.Fallback = false; return e; }
            foreach (KeyValuePair<string, Stmt> kv in stmtMap)
            {
                Stmt s = kv.Value;
                if (s.Kind == "value" && IsComponentCall(s.Expr) && _lib != null && s.Expr.Name == _lib.RootName)
                {
                    e.Id = kv.Key; e.Fallback = true;
                    return e;
                }
            }
            return null;
        }

        private static bool ResolvesToComponentCall(Node node, Dictionary<string, Node> syms)
        {
            HashSet<string> seen = new HashSet<string>();
            while (node != null && node.K == "Ref" && !seen.Contains(node.N))
            {
                seen.Add(node.N);
                Node next;
                node = syms.TryGetValue(node.N, out next) ? next : null;
            }
            return IsComponentCall(node);
        }

        private static bool ContainsComponent(Node node)
        {
            bool found = false;
            Ast.Walk(node, delegate(Node cur) { if (IsComponentCall(cur)) found = true; });
            return found;
        }

        /// <summary>The $variable being typed at the end of a partial statement.</summary>
        private sealed class PartialRef
        {
            public string Name;
            public List<Stmt> Stmts;
        }

        private sealed class Extracted
        {
            public OMap State = new OMap();
            public List<QueryStatement> Queries = new List<QueryStatement>();
            public List<MutationStatement> Mutations = new List<MutationStatement>();
        }

        private Extracted ExtractStatements(List<Stmt> stmts, MatCtx ctx, PartialRef partialRef)
        {
            Extracted ex = new Extracted();
            foreach (Stmt stmt in stmts)
            {
                if (stmt.Kind == "state")
                {
                    ex.State.Set(stmt.Id, StateDefault(Materialize.MaterializeValue(stmt.Expr, ctx), ex.State));
                }
                else if (stmt.Kind == "query" || stmt.Kind == "mutation")
                {
                    string prev = ctx.CurrentStatementId;
                    ctx.CurrentStatementId = stmt.Id;
                    List<Node> args = new List<Node>();
                    foreach (Node a in stmt.Expr.Args) args.Add(Materialize.MaterializeExpr(a, ctx));
                    ctx.CurrentStatementId = prev;
                    Node a0 = args.Count > 0 ? args[0] : null;
                    Node a1 = args.Count > 1 ? args[1] : null;
                    if (stmt.Kind == "query")
                    {
                        QueryStatement q = new QueryStatement();
                        q.StatementId = stmt.Id;
                        q.ToolAST = a0; q.ArgsAST = a1;
                        q.DefaultsAST = args.Count > 2 ? args[2] : null;
                        q.RefreshAST = args.Count > 3 ? args[3] : null;
                        q.Deps = CollectStateRefs(a1);
                        q.WaitFor = CollectQueryReads(new Node[] { a0, a1 });
                        ex.Queries.Add(q);
                    }
                    else
                    {
                        MutationStatement m = new MutationStatement();
                        m.StatementId = stmt.Id; m.ToolAST = a0; m.ArgsAST = a1;
                        ex.Mutations.Add(m);
                    }
                }
            }
            foreach (List<string> cycle in FindQueryCycles(ex.Queries))
            {
                string prev = ctx.CurrentStatementId;
                ctx.CurrentStatementId = cycle[0];
                Issue i = new Issue("query-cycle"); i.Cycle = cycle;
                Validation.PushIssue(ctx, "Query", "", i);
                ctx.CurrentStatementId = prev;
            }
            foreach (Stmt stmt in stmts)
            {
                List<Node> nodes = new List<Node>();
                if (stmt.Kind == "state" || stmt.Kind == "value") nodes.Add(stmt.Expr);
                else nodes = stmt.Expr.Args;
                foreach (Node node in nodes)
                {
                    foreach (string dep in CollectStateRefs(node))
                    {
                        if (partialRef != null && dep == partialRef.Name && partialRef.Stmts.Contains(stmt)) continue;
                        if (!ex.State.Has(dep)) ex.State.Set(dep, null);
                    }
                }
            }
            return ex;
        }

        private static void StampComponentIds(string id, Node expr)
        {
            if (expr.Stamped) return;
            expr.Stamped = true;
            int n = 0;
            Ast.Walk(expr, delegate(Node node)
            {
                if (IsComponentCall(node))
                {
                    if (ReferenceEquals(node, expr)) node.ComponentId = id;
                    else { node.ComponentId = id + "." + n.ToString(CultureInfo.InvariantCulture); n++; }
                }
            });
        }

        private ParseResult BuildResult(OrderedMap<Stmt> stmtMap, bool incomplete, int count, PartialRef partialRef)
        {
            Entry entry = PickEntry(stmtMap);
            Dictionary<string, Node> syms = new Dictionary<string, Node>();
            OMap symsOrdered = new OMap();
            foreach (KeyValuePair<string, Stmt> kv in stmtMap)
            {
                Node expr = kv.Value.Expr;
                syms[kv.Key] = expr;
                symsOrdered.Set(kv.Key, expr);
                StampComponentIds(kv.Key, expr);
            }
            List<string> unreached = new List<string>();
            foreach (KeyValuePair<string, Stmt> kv in stmtMap)
            {
                if (entry != null && kv.Key == entry.Id) continue;
                string kind = kv.Value.Kind;
                if (kind == "state" || kind == "query" || kind == "mutation") continue;
                unreached.Add(kv.Key);
            }
            MatCtx ctx = new MatCtx();
            ctx.Syms = syms;
            ctx.Lib = _lib;
            ctx.Partial = incomplete;
            ctx.CurrentStatementId = entry != null ? entry.Id : null;
            ctx.Unreached = unreached;
            OMap root = null;
            Node rootExpression = null;
            if (entry != null)
            {
                object m = Materialize.MaterializeValue(syms[entry.Id], ctx);
                if (Ast.IsElement(m)) root = Materialize.WithStatementId((OMap)m, entry.Id);
                else if (m is Node && ContainsComponent((Node)m)) rootExpression = (Node)m;
            }
            Extracted ex = ExtractStatements(stmtMap.Values(), ctx, partialRef);
            ctx.CurrentStatementId = entry != null ? entry.Id : null;
            string component = _lib != null ? _lib.RootName : "";
            if (entry == null)
            {
                Issue i = new Issue("no-root"); i.Reason = "missing";
                Validation.PushIssue(ctx, component, "", i);
            }
            else if (root == null && rootExpression == null && !ResolvesToComponentCall(syms[entry.Id], syms))
            {
                Issue i = new Issue("no-root"); i.Reason = "not-component";
                Validation.PushIssue(ctx, component, "", i);
            }
            else if (entry.Fallback)
            {
                Issue i = new Issue("no-root"); i.Reason = root != null ? "fallback" : "missing";
                Validation.PushIssue(ctx, component, "", i);
            }
            ParseResult r = new ParseResult();
            r.Root = root;
            r.Meta.Incomplete = incomplete;
            r.Meta.Unresolved = ctx.Unres;
            r.Meta.Orphaned = entry != null ? unreached : new List<string>();
            r.Meta.StatementCount = count;
            r.Meta.Errors = ctx.Errors;
            r.StateDeclarations = ex.State;
            r.QueryStatements = ex.Queries;
            r.MutationStatements = ex.Mutations;
            r.Statements = symsOrdered;
            r.RootExpression = rootExpression;
            return r;
        }

        /// <summary>Parse a complete program.</summary>
        public ParseResult Parse(string input)
        {
            string trimmed = Source.Preprocess(input);
            if (trimmed == "") return EmptyResult(true);
            AutoCloseResult closed = Source.AutoClose(trimmed);
            List<RawStmt> raws = Source.Split(Lexer.Tokenize(closed.Text));
            if (raws.Count == 0) return EmptyResult(closed.Incomplete);
            OrderedMap<Stmt> stmtMap = new OrderedMap<Stmt>();
            foreach (RawStmt r in raws) stmtMap.Set(r.Id, Classify(r, ExprParser.Parse(r.Tokens)));
            return BuildResult(stmtMap, closed.Incomplete, stmtMap.Count, null);
        }

        public Stream NewStream() { return new Stream(this); }

        /// <summary>Streaming parser (language.md 4). Push returns a valid result after every chunk.</summary>
        public sealed class Stream
        {
            private static readonly Regex TailRe = new Regex(@"\$[A-Za-z0-9_]+$");
            private readonly Parser _p;
            private string _buf = "";
            private string _cleaned = "";
            private int _completedEnd;
            private OrderedMap<Stmt> _completed = new OrderedMap<Stmt>();
            private int _completedCount;

            internal Stream(Parser p) { _p = p; }

            public ParseResult Push(string chunk, bool complete)
            {
                _buf += chunk;
                return Result(complete);
            }

            public ParseResult SetText(string full, bool complete)
            {
                if (full.Length < _buf.Length || !full.StartsWith(_buf, StringComparison.Ordinal)) Reset();
                string delta = full.Substring(_buf.Length);
                if (delta != "") _buf += delta;
                return Result(complete);
            }

            public void Reset()
            {
                _buf = ""; _cleaned = ""; _completedEnd = 0;
                _completed = new OrderedMap<Stmt>();
                _completedCount = 0;
            }

            public string Text { get { return _buf; } }

            private void AddStmt(string textIn)
            {
                string t = Source.JsTrim(textIn);
                if (t == "") return;
                foreach (RawStmt r in Source.Split(Lexer.Tokenize(t)))
                {
                    _completed.Set(r.Id, Parser.Classify(r, ExprParser.Parse(r.Tokens)));
                    _completedCount++;
                }
            }

            private void RefreshCleaned()
            {
                string next = Source.Preprocess(_buf);
                string prefix = _cleaned.Substring(0, Math.Min(_completedEnd, _cleaned.Length));
                if (!next.StartsWith(prefix, StringComparison.Ordinal))
                {
                    _completedEnd = 0;
                    _completed = new OrderedMap<Stmt>();
                    _completedCount = 0;
                }
                _cleaned = next;
            }

            private int ScanNewCompleted()
            {
                int depth = 0, ternary = 0;
                char inStr = '\0';
                bool esc = false;
                int stmtStart = _completedEnd;
                int n = _cleaned.Length;
                int i = _completedEnd;
                while (i < n)
                {
                    char c = _cleaned[i];
                    if (esc) { esc = false; i++; continue; }
                    if (c == '\\' && inStr != '\0') { esc = true; i++; continue; }
                    if (inStr != '\0')
                    {
                        if (c == inStr) inStr = '\0';
                        i++;
                        continue;
                    }
                    if (c == '"' || c == '\'') { inStr = c; i++; continue; }
                    if (c == '(' || c == '[' || c == '{') depth++;
                    else if (c == ')' || c == ']' || c == '}') depth = Math.Max(0, depth - 1);
                    else if (c == '?' && depth == 0) ternary++;
                    else if (c == ':' && depth == 0 && ternary > 0) ternary--;
                    else if (c == '\n' && depth <= 0 && ternary <= 0)
                    {
                        int peek = i + 1;
                        while (peek < n && (_cleaned[peek] == ' ' || _cleaned[peek] == '\t' || _cleaned[peek] == '\r' || _cleaned[peek] == '\n')) peek++;
                        if (peek < n && (_cleaned[peek] == '?' || (_cleaned[peek] == ':' && ternary > 0))) { i++; continue; }
                        string t = Source.JsTrim(_cleaned.Substring(stmtStart, i - stmtStart));
                        if (t != "") AddStmt(t);
                        stmtStart = i + 1;
                        _completedEnd = i + 1;
                    }
                    i++;
                }
                return stmtStart;
            }

            private static OrderedMap<Stmt> CopyMap(OrderedMap<Stmt> m)
            {
                OrderedMap<Stmt> c = new OrderedMap<Stmt>();
                foreach (KeyValuePair<string, Stmt> kv in m) c.Set(kv.Key, kv.Value);
                return c;
            }

            public ParseResult Result(bool complete)
            {
                RefreshCleaned();
                int pendingStart = ScanNewCompleted();
                string pending = Source.JsTrim(_cleaned.Substring(Math.Min(pendingStart, _cleaned.Length)));
                if (pending == "")
                {
                    if (_completedCount == 0) return Parser.EmptyResult(true);
                    return _p.BuildResult(CopyMap(_completed), false, _completedCount, null);
                }
                AutoCloseResult closed = Source.AutoClose(pending);
                List<RawStmt> raws = Source.Split(Lexer.Tokenize(closed.Text));
                if (raws.Count == 0)
                {
                    if (_completedCount == 0) return Parser.EmptyResult(closed.Incomplete);
                    return _p.BuildResult(CopyMap(_completed), closed.Incomplete, _completedCount, null);
                }
                OrderedMap<Stmt> all = CopyMap(_completed);
                List<Stmt> pendingStmts = new List<Stmt>();
                foreach (RawStmt r in raws)
                {
                    if (_completed.Has(r.Id) && closed.Incomplete) continue;
                    Stmt stmt = Parser.Classify(r, ExprParser.Parse(r.Tokens));
                    all.Set(r.Id, stmt);
                    pendingStmts.Add(stmt);
                }
                PartialRef partialRef = null;
                if (!complete)
                {
                    Match m = TailRe.Match(_buf);
                    if (m.Success)
                    {
                        string tail = m.Value;
                        if (pending.EndsWith(tail, StringComparison.Ordinal))
                        {
                            string before = pending.Substring(0, pending.Length - tail.Length);
                            Regex again = new Regex(Regex.Escape(tail) + "(?![A-Za-z0-9_])");
                            if (!again.IsMatch(before))
                            {
                                partialRef = new PartialRef();
                                partialRef.Name = tail;
                                partialRef.Stmts = pendingStmts;
                            }
                        }
                    }
                }
                return _p.BuildResult(all, closed.Incomplete, _completedCount + raws.Count, partialRef);
            }
        }
    }
}
