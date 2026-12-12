// Level 2 runner: the interactions.json part of the official fixtures. Mirrors
// godot/tests/interaction_runner.gd and react-lang's conformance.interactions test:
// headless fake renderers for Form, Input and Button register handlers by statement id;
// the steps replay against a Runtime.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using OpenUI.Core;

namespace OpenUI.Tests
{
    public sealed class Interactions
    {
        private readonly Library _lib;
        private readonly string _dir;
        private readonly List<string> _out;

        private readonly Dictionary<string, Action> _clicks = new Dictionary<string, Action>();
        private readonly Dictionary<string, Action<string>> _inputs = new Dictionary<string, Action<string>>();
        private List<object> _events = new List<object>();
        private List<object> _toolCalls = new List<object>();

        public Interactions(string fixturesDir, List<string> output)
        {
            _dir = fixturesDir;
            _out = output;
            _lib = Library.LoadFile(Path.Combine(fixturesDir, "library.json"));
            _lib.Functions["Upper"] = Conformance.Upper;
        }

        public int[] RunAll(string only, bool verbose)
        {
            int passed = 0, total = 0;
            foreach (string area in Conformance.Dirs(_dir))
            {
                foreach (string name in Conformance.Dirs(Path.Combine(_dir, area)))
                {
                    string id = area + "/" + name;
                    if (only != null && only != "" && id.IndexOf(only, StringComparison.Ordinal) < 0) continue;
                    string p = Path.Combine(Path.Combine(Path.Combine(_dir, area), name), "interactions.json");
                    if (!File.Exists(p)) continue;
                    List<string> diffs = RunCase(id, p);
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

        // ---- fake renderers -------------------------------------------------------------

        private void Render(Runtime rt)
        {
            _clicks.Clear();
            _inputs.Clear();
            OMap tree = rt.EvaluateTree().Tree;
            if (tree != null) RenderValue(rt, tree, "");
        }

        private void RenderValue(Runtime rt, object v, string form)
        {
            List<object> list = v as List<object>;
            if (list != null)
            {
                foreach (object x in list) RenderValue(rt, x, form);
                return;
            }
            if (!Ast.IsElement(v)) return;
            OMap el = (OMap)v;
            OMap props = (OMap)el.Get("props");
            string sid = el.Get("statementId") as string ?? "";
            string childForm = form;
            string typeName = (string)el.Get("typeName");
            if (typeName == "Form") childForm = Str(props.Get("name"));
            else if (typeName == "Input")
            {
                string name = Str(props.Get("name"));
                _inputs[sid] = delegate(string text)
                {
                    object bound = props.Get("value");
                    if (Ast.IsReactiveAssign(bound)) rt.SetBinding((OMap)bound, text);
                    else rt.SetFieldValue(form, "input", name, text); // a bound $variable takes the plain value
                };
            }
            else if (typeName == "Button")
            {
                _clicks[sid] = delegate { rt.TriggerAction(Str(props.Get("label")), form, props.Get("action"), null); };
            }
            foreach (KeyValuePair<string, object> kv in props) RenderValue(rt, kv.Value, childForm);
        }

        private static string Str(object v) { return v == null ? "" : Ecma.ToJsString(v); }

        private static object Copy(object v) { return Json.Parse(Json.Stringify(v)); }

        private void SetTool(Dictionary<string, Func<OMap, object>> tools, string name, object result)
        {
            tools[name] = delegate(OMap args)
            {
                _toolCalls.Add(new OMap().Put("tool", name).Put("args", Copy(args)));
                return result;
            };
        }

        private List<string> RunCase(string id, string path)
        {
            OMap data = (OMap)Json.Parse(File.ReadAllText(path, Encoding.UTF8));
            List<object> steps = (List<object>)data.Get("interactions");
            OMap expected = (OMap)data.Get("expected");
            string program = File.ReadAllText(Path.Combine(Path.Combine(_dir, id), "input.oui"), Encoding.UTF8);
            _events = new List<object>();
            _toolCalls = new List<object>();
            Dictionary<string, Func<OMap, object>> tools = new Dictionary<string, Func<OMap, object>>();
            int i = 0;
            // Tool steps before the first user step apply before the program mounts.
            while (i < steps.Count && ((OMap)steps[i]).Has("tool"))
            {
                OMap s0 = (OMap)steps[i];
                SetTool(tools, (string)s0.Get("tool"), s0.Get("result"));
                i++;
            }
            Runtime rt = new Runtime(_lib);
            rt.Tools = tools;
            rt.HostEvent += delegate(OMap e) { _events.Add(Copy(e)); };
            rt.TreeChanged += delegate { Render(rt); };
            rt.SetSource(program, false);
            Render(rt);
            List<string> diffs = new List<string>();
            while (i < steps.Count)
            {
                OMap s = (OMap)steps[i];
                if (s.Has("tool"))
                {
                    SetTool(tools, (string)s.Get("tool"), s.Get("result"));
                    i++;
                    continue;
                }
                string sid;
                Action<string> typer = null;
                Action clicker = null;
                if (s.Has("type"))
                {
                    sid = (string)((List<object>)s.Get("type"))[0];
                    _inputs.TryGetValue(sid, out typer);
                }
                else
                {
                    sid = (string)s.Get("click");
                    _clicks.TryGetValue(sid, out clicker);
                }
                if (typer == null && clicker == null)
                {
                    diffs.Add("step " + i + ": nothing rendered for " + sid);
                    break;
                }
                if (typer != null) typer((string)((List<object>)s.Get("type"))[1]);
                else clicker();
                Render(rt);
                i++;
            }

            // Each expected event is compared on the keys it lists; null means absent or null.
            List<object> want = expected.Get("events") as List<object> ?? new List<object>();
            bool eventsOk = want.Count == _events.Count;
            if (eventsOk)
            {
                for (int k = 0; k < want.Count; k++)
                    foreach (KeyValuePair<string, object> kv in (OMap)want[k])
                        if (!Conformance.DeepEqual(kv.Value, ((OMap)_events[k]).Get(kv.Key))) eventsOk = false;
            }
            if (!eventsOk)
                diffs.Add("events: expected " + Json.Stringify(want) + ", got " + Json.Stringify(_events));
            OMap st = expected.Get("state") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in st)
            {
                object got = rt.Store.GetValue(kv.Key);
                if (!Conformance.DeepEqual(kv.Value, got))
                    diffs.Add("state " + kv.Key + ": expected " + Json.Stringify(kv.Value) + ", got " + Json.Stringify(got));
            }
            // Consecutive identical calls count once.
            List<object> calls = new List<object>();
            for (int k = 0; k < _toolCalls.Count; k++)
                if (k == 0 || !Conformance.DeepEqual(_toolCalls[k], _toolCalls[k - 1])) calls.Add(_toolCalls[k]);
            if (expected.Has("toolCalls") && !Conformance.DeepEqual(expected.Get("toolCalls"), calls))
                diffs.Add("toolCalls: expected " + Json.Stringify(expected.Get("toolCalls")) + ", got " + Json.Stringify(calls));
            rt.Dispose();
            return diffs;
        }
    }
}
