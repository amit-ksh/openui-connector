// A compiled OpenUI LibrarySpec (prompt.md 2): positional params per component, call
// registry (built-ins + library functions + actions), the root component name and
// bindable ($binding<T>) props.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    public sealed class Library
    {
        private static readonly Regex BindingRe = new Regex(@"([A-Za-z0-9_]+)\??: \$binding<");

        public OMap Spec = new OMap();
        public string RootName = "";
        /// <summary>component name -> positional params, in library order.</summary>
        public readonly Dictionary<string, List<ParamDef>> Components = new Dictionary<string, List<ParamDef>>();
        public readonly List<string> ComponentNames = new List<string>();
        /// <summary>call name -> definition (built-ins, library functions, actions).</summary>
        public Dictionary<string, CallDef> CallDefs = new Dictionary<string, CallDef>();
        /// <summary>component name -> props whose signature prints $binding&lt;...&gt;.</summary>
        public readonly Dictionary<string, HashSet<string>> Bindable = new Dictionary<string, HashSet<string>>();
        /// <summary>custom action name -> param names (positional order).</summary>
        public readonly Dictionary<string, List<string>> ActionParams = new Dictionary<string, List<string>>();
        /// <summary>custom function name -> implementation supplied by the host.</summary>
        public readonly Dictionary<string, Func<OMap, object>> Functions = new Dictionary<string, Func<OMap, object>>();

        public static Library FromJson(string text)
        {
            OMap data = Json.Parse(text) as OMap;
            if (data == null) throw new ArgumentException("OpenUI: library JSON is not an object");
            return FromSpec(data);
        }

        public static Library LoadFile(string path)
        {
            return FromJson(File.ReadAllText(path, Encoding.UTF8));
        }

        public static Library FromSpec(OMap spec)
        {
            Library lib = new Library();
            lib.Spec = spec;
            object root = spec.Get("root");
            lib.RootName = root == null ? "" : root.ToString();
            OMap schema = spec.Get("schema") as OMap ?? new OMap();
            lib.Compile(schema);
            OMap comps = spec.Get("components") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in comps)
            {
                OMap c = kv.Value as OMap;
                string sig = c != null && c.Get("signature") != null ? c.Get("signature").ToString() : "";
                HashSet<string> names = new HashSet<string>();
                foreach (Match m in BindingRe.Matches(sig)) names.Add(m.Groups[1].Value);
                lib.Bindable[kv.Key] = names;
            }
            return lib;
        }

        public bool HasComponent(string name) { return Components.ContainsKey(name); }

        public bool IsBindable(string component, string prop)
        {
            HashSet<string> s;
            return Bindable.TryGetValue(component, out s) && s.Contains(prop);
        }

        private static OMap AsMap(object o) { return o as OMap ?? new OMap(); }

        private void Compile(OMap schema)
        {
            HashSet<string> compNames = new HashSet<string>();
            bool hasProps = schema.Has("properties");
            if (hasProps)
            {
                OMap props = schema.Get("properties") as OMap;
                if (props != null) foreach (string k in props.Keys()) compNames.Add(k);
            }
            OMap defs = AsMap(schema.Get("$defs"));
            OMap actions = AsMap(schema.Get("actions"));
            HashSet<string> actionNames = new HashSet<string>(Builtins.ActionDefNames);
            foreach (string n in actions.Keys()) actionNames.Add(n);
            // Data $defs (action shapes, named prop types) are inlined; component refs stay.
            Dictionary<string, object> dataDefs = new Dictionary<string, object>();
            foreach (KeyValuePair<string, object> kv in defs)
            {
                if (kv.Key.StartsWith("__schema")) continue;
                bool isData = hasProps ? !compNames.Contains(kv.Key) : actionNames.Contains(kv.Key);
                if (isData) dataDefs["#/$defs/" + kv.Key] = kv.Value;
            }
            foreach (KeyValuePair<string, object> kv in defs)
            {
                if (hasProps) { if (!compNames.Contains(kv.Key)) continue; }
                else if (dataDefs.ContainsKey("#/$defs/" + kv.Key)) continue;
                if (!Components.ContainsKey(kv.Key)) ComponentNames.Add(kv.Key);
                Components[kv.Key] = CompileParams(AsMap(kv.Value), dataDefs);
            }
            CallDefs = Builtins.BuiltinCallDefs();
            OMap fns = AsMap(schema.Get("functions"));
            foreach (KeyValuePair<string, object> kv in fns)
            {
                OMap f = AsMap(kv.Value);
                CallDef d = new CallDef();
                d.Kind = "function"; d.Params = CompileParams(AsMap(f.Get("params")), dataDefs);
                d.Schema = f;
                CallDefs[kv.Key] = d;
            }
            foreach (KeyValuePair<string, object> kv in actions)
            {
                OMap a = AsMap(kv.Value);
                CallDef d = new CallDef();
                d.Kind = "action"; d.Params = CompileParams(AsMap(a.Get("params")), dataDefs);
                d.Schema = a;
                CallDefs[kv.Key] = d;
                ActionParams[kv.Key] = AsMap(AsMap(a.Get("params")).Get("properties")).Keys();
            }
        }

        private static List<ParamDef> CompileParams(OMap def, Dictionary<string, object> dataDefs)
        {
            OMap props = AsMap(def.Get("properties"));
            List<object> required = def.Get("required") as List<object> ?? new List<object>();
            List<ParamDef> o = new List<ParamDef>();
            foreach (KeyValuePair<string, object> kv in props)
            {
                object schema = dataDefs.Count > 0 ? InlineRefs(kv.Value, dataDefs, new HashSet<string>()) : kv.Value;
                ParamDef p = new ParamDef();
                p.Name = kv.Key;
                p.Required = Ast.ContainsString(required, kv.Key);
                p.Schema = schema;
                OMap sm = schema as OMap;
                if (sm != null && sm.Has("default")) { p.HasDefault = true; p.Default = sm.Get("default"); }
                o.Add(p);
            }
            return o;
        }

        private static object InlineRefs(object node, Dictionary<string, object> dataDefs, HashSet<string> inlining)
        {
            List<object> list = node as List<object>;
            if (list != null)
            {
                List<object> arr = new List<object>();
                foreach (object item in list) arr.Add(InlineRefs(item, dataDefs, inlining));
                return arr;
            }
            OMap d = node as OMap;
            if (d == null) return node;
            string rf = d.Get("$ref") as string;
            if (rf != null)
            {
                if (!dataDefs.ContainsKey(rf) || inlining.Contains(rf)) return node;
                HashSet<string> next = new HashSet<string>(inlining);
                next.Add(rf);
                object body = InlineRefs(dataDefs[rf], dataDefs, next);
                OMap bm = body as OMap;
                OMap merged = bm != null ? bm.Clone() : new OMap();
                foreach (KeyValuePair<string, object> kv in d)
                    if (kv.Key != "$ref") merged.Set(kv.Key, kv.Value);
                return merged;
            }
            OMap copy = new OMap();
            foreach (KeyValuePair<string, object> kv in d) copy.Set(kv.Key, InlineRefs(kv.Value, dataDefs, inlining));
            return copy;
        }
    }
}
