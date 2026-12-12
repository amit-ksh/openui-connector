// Edit-mode merge (language.md 7): patch statements replace by name, new names append,
// `name = null` deletes, unreachable statements are removed.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public static class Merge
    {
        private sealed class ParsedStmt
        {
            public string Id;
            public Node Ast;
            public string Raw;
        }

        private static readonly char[] LineEnd = new char[] { ' ', '\t', '\r', '\n' };

        private static List<ParsedStmt> ParseStatements(string input)
        {
            List<ParsedStmt> o = new List<ParsedStmt>();
            foreach (RawStmt s in Source.Split(Lexer.Tokenize(input)))
            {
                int end = s.End >= 0 ? s.End : input.Length;
                ParsedStmt p = new ParsedStmt();
                p.Id = s.Id;
                p.Ast = ExprParser.Parse(s.Tokens);
                p.Raw = input.Substring(s.Start, end - s.Start).TrimEnd(LineEnd);
                o.Add(p);
            }
            return o;
        }

        private static void CollectRefs(Node node, HashSet<string> output)
        {
            OpenUI.Core.Ast.Walk(node, delegate(Node cur)
            {
                if (cur.K == "Ref" || cur.K == "RuntimeRef") output.Add(cur.N);
            });
        }

        public static string Apply(string existing, string patch) { return Apply(existing, patch, "root"); }

        public static string Apply(string existing, string patch, string rootId)
        {
            List<ParsedStmt> ex = ParseStatements(existing);
            List<ParsedStmt> pa = ParseStatements(Source.StripFences(patch));
            if (ex.Count == 0)
            {
                List<string> lines = new List<string>();
                foreach (ParsedStmt s in pa) lines.Add(s.Raw);
                return string.Join("\n", lines.ToArray());
            }
            if (pa.Count == 0) return existing;
            Dictionary<string, string> merged = new Dictionary<string, string>();
            Dictionary<string, Node> asts = new Dictionary<string, Node>();
            List<string> order = new List<string>();
            foreach (ParsedStmt s in ex)
            {
                if (!merged.ContainsKey(s.Id)) order.Add(s.Id);
                merged[s.Id] = s.Raw;
                asts[s.Id] = s.Ast;
            }
            foreach (ParsedStmt s in pa)
            {
                if (s.Ast.K == "Null")
                {
                    merged.Remove(s.Id);
                    asts.Remove(s.Id);
                    order.Remove(s.Id);
                    continue;
                }
                if (!merged.ContainsKey(s.Id)) order.Add(s.Id);
                merged[s.Id] = s.Raw;
                asts[s.Id] = s.Ast;
            }
            if (asts.ContainsKey(rootId))
            {
                HashSet<string> reachable = new HashSet<string>();
                reachable.Add(rootId);
                List<string> queue = new List<string>();
                queue.Add(rootId);
                while (queue.Count > 0)
                {
                    string id = queue[queue.Count - 1];
                    queue.RemoveAt(queue.Count - 1);
                    if (!asts.ContainsKey(id)) continue;
                    HashSet<string> refs = new HashSet<string>();
                    CollectRefs(asts[id], refs);
                    foreach (string r in refs)
                    {
                        if (!reachable.Contains(r) && asts.ContainsKey(r))
                        {
                            reachable.Add(r);
                            queue.Add(r);
                        }
                    }
                }
                foreach (string id in order) if (id.StartsWith("$")) reachable.Add(id);
                for (int i = order.Count - 1; i >= 0; i--)
                {
                    if (!reachable.Contains(order[i]))
                    {
                        merged.Remove(order[i]);
                        order.RemoveAt(i);
                    }
                }
            }
            List<string> outp = new List<string>();
            foreach (string id in order) if (merged.ContainsKey(id)) outp.Add(merged[id]);
            return string.Join("\n", outp.ToArray());
        }
    }
}
