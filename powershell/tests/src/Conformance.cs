// Official OpenUI 1.0 fixture runners (Level 1 program cases, Level 2 interaction cases).
// Mirrors godot/tests/conformance_runner.gd and interaction_runner.gd, which follow
// spec-fixtures/1.0/README.md and the reference runners. Output goes to a line list so
// PowerShell can print it.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using OpenUI.Core;

namespace OpenUI.Tests
{
    public sealed class Conformance
    {
        private readonly Library _lib;
        private readonly string _dir;
        private readonly List<string> _out;

        public Conformance(string fixturesDir, List<string> output)
        {
            _dir = fixturesDir;
            _out = output;
            _lib = Library.LoadFile(Path.Combine(fixturesDir, "library.json"));
            _lib.Functions["Upper"] = Upper;
        }

        public static object Upper(OMap a)
        {
            return Ecma.ToJsStringOrEmpty(a.Get("text")).ToUpperInvariant();
        }

        public Library Lib { get { return _lib; } }

        public static List<string> Dirs(string path)
        {
            List<string> o = new List<string>();
            foreach (string d in Directory.GetDirectories(path)) o.Add(Path.GetFileName(d));
            o.Sort(string.CompareOrdinal);
            return o;
        }

        private string Read(string id, string file)
        {
            string p = Path.Combine(Path.Combine(_dir, id), file);
            return File.Exists(p) ? File.ReadAllText(p, Encoding.UTF8) : null;
        }

        /// <summary>Runs every program case; returns {passed, total}.</summary>
        public int[] RunAll(string only, bool verbose)
        {
            int passed = 0, total = 0;
            foreach (string area in Dirs(_dir))
            {
                foreach (string name in Dirs(Path.Combine(_dir, area)))
                {
                    string id = area + "/" + name;
                    if (only != null && only != "" && id.IndexOf(only, StringComparison.Ordinal) < 0) continue;
                    List<string> diffs = RunCase(id);
                    total++;
                    if (diffs.Count == 0)
                    {
                        passed++;
                        if (verbose) _out.Add("PASS " + id);
                    }
                    else
                    {
                        _out.Add("FAIL " + id);
                        foreach (string d in diffs) _out.Add("    " + d);
                    }
                }
            }
            return new int[] { passed, total };
        }

        private List<string> RunCase(string id)
        {
            string validation = Read(id, "validation.json");
            if (validation != null) return RunValidation(validation);
            OMap expected = (OMap)Json.Parse(Read(id, "expected.json"));
            Parser parser = new Parser(_lib);
            string chunksText = Read(id, "chunks.json");
            if (chunksText != null)
            {
                List<object> chunks = (List<object>)Json.Parse(chunksText);
                Parser.Stream st = parser.NewStream();
                for (int ci = 0; ci < chunks.Count; ci++) st.Push((string)chunks[ci], ci == chunks.Count - 1);
                List<string> o = new List<string>();
                foreach (string d in Check(id, expected, st.Result(true), null)) o.Add("streamed " + d);
                StringBuilder sb = new StringBuilder();
                foreach (object c in chunks) sb.Append((string)c);
                foreach (string d in Check(id, expected, parser.Parse(sb.ToString()), null)) o.Add("batch " + d);
                return o;
            }
            string input = Read(id, "input.oui");
            string patch = Read(id, "patch.oui");
            if (patch == null) return Check(id, expected, parser.Parse(input), null);
            string merged = Merge.Apply(input, patch);
            List<object> statements = new List<object>();
            Regex re = new Regex(@"^(\$?[A-Za-z0-9_]+)\s*=(?!=)");
            foreach (string line in merged.Split('\n'))
            {
                Match m = re.Match(line);
                if (m.Success) statements.Add(m.Groups[1].Value);
            }
            return Check(id, expected, parser.Parse(merged), statements);
        }

        private List<string> RunValidation(string text)
        {
            OMap data = (OMap)Json.Parse(text);
            List<string> o = new List<string>();
            List<object> cases = (List<object>)data.Get("cases");
            for (int i = 0; i < cases.Count; i++)
            {
                OMap c = (OMap)cases[i];
                string err = Rules.Validate(c.Get("value"), Rules.ParseStructured(c.Get("rules")));
                if ((err == "") != (bool)c.Get("valid"))
                    o.Add("case " + i + " " + Json.Stringify(c.Get("rules")) + " " + Json.Stringify(c.Get("value")) + ": got " + err);
            }
            return o;
        }

        // ---- canonical result -------------------------------------------------------------

        public OMap EvaluateResult(ParseResult result)
        {
            Store store = new Store();
            store.Initialize(result.StateDeclarations, null);
            EvalCtx ctx = new EvalCtx();
            ctx.Lib = _lib;
            ctx.GetState = delegate(string name) { return store.GetValue(name); };
            ctx.ResolveRefFn = delegate(string name)
            {
                foreach (QueryStatement q in result.QueryStatements)
                    if (q.StatementId == name)
                        return q.DefaultsAST != null ? Evaluator.Evaluate(q.DefaultsAST, ctx, false) : null;
                foreach (MutationStatement m in result.MutationStatements)
                    if (m.StatementId == name)
                        return new OMap().Put("status", "idle").Put("data", null).Put("error", null);
                return null;
            };
            OMap schema = _lib.Spec.Get("schema") as OMap ?? new OMap();
            OMap fdefs = schema.Get("functions") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in fdefs)
            {
                OMap fd = (OMap)kv.Value;
                LibFunction lf = new LibFunction();
                lf.Params = fd.Get("params") as OMap ?? new OMap();
                lf.HasReturns = fd.Has("returns");
                lf.Returns = fd.Get("returns");
                Func<OMap, object> impl;
                _lib.Functions.TryGetValue(kv.Key, out impl);
                lf.Fn = impl;
                ctx.Functions[kv.Key] = lf;
            }
            ctx.Actions = schema.Get("actions") as OMap ?? new OMap();
            List<OMap> runtimeErrors = new List<OMap>();
            OMap tree = null;
            if (result.Root != null) tree = Evaluator.EvaluateElement(result.Root, ctx, runtimeErrors);
            else if (result.RootExpression != null)
            {
                object v = Evaluator.Evaluate(result.RootExpression, ctx, true);
                if (Ast.IsElement(v)) tree = Evaluator.EvaluateElement((OMap)v, ctx, runtimeErrors);
                else
                    runtimeErrors.Add(new OMap().Put("source", "runtime").Put("code", "no-root").Put("statementId", "root")
                        .Put("message", "root does not evaluate to a component"));
            }
            List<OMap> errorObjects = new List<OMap>();
            foreach (OMap e in result.Meta.Errors)
            {
                OMap o = e.Clone();
                o.Set("source", "parser");
                if ("".Equals(o.Get("path")) || !o.Has("path")) o.Remove("path");
                errorObjects.Add(o);
            }
            errorObjects.AddRange(runtimeErrors);
            List<object> errors = new List<object>();
            List<object> eo = new List<object>();
            foreach (OMap e in errorObjects)
            {
                errors.Add(new OMap().Put("code", e.Get("code")).Put("statementId", e.Get("statementId")));
                eo.Add(e);
            }
            OMap r = new OMap();
            r.Set("tree", tree);
            r.Set("root", Summarize(tree, ctx));
            r.Set("errors", errors);
            r.Set("errorObjects", eo);
            r.Set("unresolved", ToObjList(result.Meta.Unresolved));
            r.Set("orphans", ToObjList(result.Meta.Orphaned));
            r.Set("incomplete", result.Meta.Incomplete);
            r.Set("state", result.StateDeclarations);
            return r;
        }

        private static List<object> ToObjList(List<string> l)
        {
            List<object> o = new List<object>();
            foreach (string s in l) o.Add(s);
            return o;
        }

        private object Summarize(object v, EvalCtx ctx)
        {
            List<object> list = v as List<object>;
            if (list != null)
            {
                List<object> o = new List<object>();
                foreach (object x in list) o.Add(Summarize(x, ctx));
                return o;
            }
            OMap m = v as OMap;
            if (m == null) return v;
            if ("element".Equals(m.Get("type")))
            {
                OMap props = new OMap();
                foreach (KeyValuePair<string, object> kv in (OMap)m.Get("props"))
                {
                    object s = Summarize(kv.Value, ctx);
                    if (s != null) props.Set(kv.Key, s);
                }
                return new OMap().Put("type", m.Get("typeName")).Put("props", props);
            }
            List<object> steps = m.Get("steps") as List<object>;
            if (steps != null)
            {
                List<object> acts = new List<object>();
                foreach (object s in steps) acts.Add(SummarizeAction((OMap)s, ctx));
                return new OMap().Put("actions", acts);
            }
            if (Ast.IsReactiveAssign(m)) return new OMap().Put("$binding", m.Get("target"));
            OMap res = new OMap();
            foreach (KeyValuePair<string, object> kv in m) res.Set(kv.Key, Summarize(kv.Value, ctx));
            return res;
        }

        private static List<object> L(params object[] items) { return new List<object>(items); }

        private OMap SummarizeAction(OMap s, EvalCtx ctx)
        {
            string type = s.Get("type") as string;
            switch (type)
            {
                case "continue_conversation":
                    return new OMap().Put("action", "ToAssistant").Put("args",
                        s.Get("context") == null ? L(s.Get("message")) : L(s.Get("message"), s.Get("context")));
                case "open_url":
                    return new OMap().Put("action", "OpenUrl").Put("args", L(s.Get("url")));
                case "set":
                    return new OMap().Put("action", "Set").Put("args",
                        L(s.Get("target"), Evaluator.Evaluate((Node)s.Get("valueAST"), ctx, false)));
                case "reset":
                    return new OMap().Put("action", "Reset").Put("args", s.Get("targets"));
                case "run":
                    return new OMap().Put("action", "Run").Put("args", L(s.Get("statementId")));
            }
            OMap prms = s.Get("params") as OMap ?? new OMap();
            string name = s.Get("name") as string;
            List<string> keys;
            if (name == null || !_lib.ActionParams.TryGetValue(name, out keys)) keys = prms.Keys();
            List<object> args = new List<object>();
            foreach (string k in keys) args.Add(Summarize(prms.Get(k), ctx));
            return new OMap().Put("action", name).Put("args", args);
        }

        // ---- comparison -------------------------------------------------------------------

        public static bool DeepEqual(object a, object b)
        {
            if (a == null || b == null) return a == null && b == null;
            if (a is double && b is double) return (double)a == (double)b;
            if (a is string && b is string) return (string)a == (string)b;
            if (a is bool && b is bool) return (bool)a == (bool)b;
            List<object> la = a as List<object>, lb = b as List<object>;
            if (la != null && lb != null)
            {
                if (la.Count != lb.Count) return false;
                for (int i = 0; i < la.Count; i++) if (!DeepEqual(la[i], lb[i])) return false;
                return true;
            }
            OMap ma = a as OMap, mb = b as OMap;
            if (ma != null && mb != null)
            {
                if (ma.Count != mb.Count) return false;
                foreach (KeyValuePair<string, object> kv in ma)
                    if (!mb.Has(kv.Key) || !DeepEqual(kv.Value, mb.Get(kv.Key))) return false;
                return true;
            }
            return false;
        }

        private static bool Claims(List<object> expected, List<object> actual)
        {
            List<object> pool = new List<object>(actual);
            List<object> exp = new List<object>(expected);
            Ecma.StableSort(exp, delegate(object x, object y) { return ((OMap)y).Count.CompareTo(((OMap)x).Count); });
            foreach (object eo in exp)
            {
                OMap e = (OMap)eo;
                int found = -1;
                for (int i = 0; i < pool.Count; i++)
                {
                    OMap p = (OMap)pool[i];
                    bool ok = true;
                    foreach (KeyValuePair<string, object> kv in e)
                        if (!DeepEqual(kv.Value, p.Get(kv.Key))) { ok = false; break; }
                    if (ok) { found = i; break; }
                }
                if (found == -1) return false;
                pool.RemoveAt(found);
            }
            return true;
        }

        private static object AsSet(object xs)
        {
            List<object> l = xs as List<object>;
            if (l == null) return xs;
            List<string> keys = new List<string>();
            foreach (object x in l) if (!keys.Contains((string)x)) keys.Add((string)x);
            keys.Sort(string.CompareOrdinal);
            List<object> o = new List<object>();
            foreach (string k in keys) o.Add(k);
            return o;
        }

        private List<string> Check(string id, OMap expected, ParseResult result, List<object> statements)
        {
            OMap actual = EvaluateResult(result);
            actual.Set("statements", statements);
            List<string> diffs = new List<string>();
            string[] keys = new string[] { "root", "errors", "unresolved", "orphans", "incomplete", "state", "statements", "errorObjects" };
            foreach (string k in keys)
            {
                bool optional = k == "state" || k == "statements" || k == "errorObjects";
                if (!expected.Has(k) && optional) continue;
                object want = expected.Get(k);
                object got = actual.Get(k);
                bool ok;
                switch (k)
                {
                    case "errors":
                        ok = got is List<object> && want is List<object> && ((List<object>)want).Count == ((List<object>)got).Count
                            && Claims((List<object>)want, (List<object>)got);
                        break;
                    case "errorObjects":
                        ok = Claims((List<object>)want, (List<object>)got);
                        break;
                    case "unresolved":
                    case "orphans":
                        ok = DeepEqual(AsSet(want), AsSet(got));
                        break;
                    default:
                        ok = DeepEqual(want, got);
                        break;
                }
                if (!ok) diffs.Add(k + ": expected " + Json.Stringify(want) + ", got " + Json.Stringify(got));
            }
            if (id.IndexOf("-roundtrip-", StringComparison.Ordinal) >= 0 && actual.Get("tree") != null)
            {
                string text = Serialize.TreeToSource((OMap)actual.Get("tree"), _lib);
                object again = EvaluateResult(new Parser(_lib).Parse(text)).Get("root");
                if (!DeepEqual(again, expected.Get("root")))
                    diffs.Add("roundtrip: " + Json.Quote(text) + " parses to " + Json.Stringify(again));
            }
            return diffs;
        }
    }
}
