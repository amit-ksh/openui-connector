// Host-agnostic OpenUI runtime: one per message/surface. No UI classes, so a WPF
// renderer and headless tests drive it the same way.
//
// Owns the parse result, the reactive store, form state, the query manager and action
// dispatch. Port of lang-core runtime/renderer/{runtime,actions,state}.ts.
//
//   Runtime rt = new Runtime(lib);
//   rt.Tools = new Dictionary&lt;string, Func&lt;OMap, object&gt;&gt;();   // or null for no tools
//   rt.HostEvent += delegate(OMap e) { ... };
//   rt.SetSource(text, false);                              // or PushChunk() while streaming
//   EvalTreeResult r = rt.EvaluateTree();                   // r.Tree, r.Errors
//   rt.TriggerAction("Save", "form", buttonProps.Get("action"), null);
//
// All members must be called from one thread (the UI thread for a WPF host).
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public sealed class EvalTreeResult
    {
        public OMap Tree;
        public List<OMap> Errors = new List<OMap>();
    }

    public sealed class Runtime
    {
        /// <summary>The evaluated tree may have changed (source, store, query or mutation change).</summary>
        public event Action TreeChanged;
        /// <summary>A host event {type, humanFriendlyMessage, params, formName?, formState} was produced.</summary>
        public event Action<OMap> HostEvent;
        /// <summary>The store changed through user input or an action (not through declared defaults).</summary>
        public event Action<OMap> StateChanged;

        public readonly Library Lib;
        public readonly Store Store = new Store();
        public readonly QueryManager Queries = new QueryManager();
        /// <summary>Last parse result, or null before any source.</summary>
        public ParseResult Result;
        /// <summary>True while the source is still streaming; queries and mutations wait for the end.</summary>
        public bool Streaming;
        /// <summary>Saved state to restore on mount: {"$name": value, "formName": {...}}.</summary>
        public OMap InitialState = new OMap();

        private Parser.Stream _stream;
        private readonly EvalCtx _ctx = new EvalCtx();
        private OMap _extraScope = new OMap();
        private bool _initializing;
        private string _initKey = "";
        private bool _disposed;

        public Runtime(Library library)
        {
            Lib = library;
            _ctx.Lib = library;
            _ctx.GetState = GetStateInternal;
            _ctx.ResolveRefFn = ResolveRefInternal;
            Store.Changed += OnStoreChanged;
            Queries.Changed += OnQueriesChanged;
        }

        /// <summary>Tools: name -> delegate(args) returning value | ToolError | Pending. Null = no provider.</summary>
        public Dictionary<string, Func<OMap, object>> Tools
        {
            get { return Queries.Tools; }
            set { Queries.Tools = value; }
        }

        private void EmitTreeChanged() { Action h = TreeChanged; if (h != null) h(); }

        // ---- source ------------------------------------------------------------------

        /// <summary>Replace the whole program text. isStreaming true keeps queries idle.</summary>
        public void SetSource(string text, bool isStreaming)
        {
            if (_stream == null) _stream = new Parser(Lib).NewStream();
            Streaming = isStreaming;
            Result = _stream.SetText(text, !isStreaming);
            Commit();
        }

        /// <summary>Append a chunk. Pass complete on the last one to run queries.</summary>
        public void PushChunk(string chunk, bool complete)
        {
            if (_stream == null) _stream = new Parser(Lib).NewStream();
            Streaming = !complete;
            Result = _stream.Push(chunk, complete);
            Commit();
        }

        /// <summary>Declared state defaults, restored state, then queries and mutations (after stream end).</summary>
        private void Commit()
        {
            if (_disposed) return;
            OMap decls = Result.StateDeclarations;
            string key = Json.Stringify(new List<object> { decls, InitialState });
            if (key != _initKey)
            {
                _initKey = key;
                _initializing = true;
                OMap bindings = new OMap();
                foreach (KeyValuePair<string, object> kv in InitialState)
                {
                    if (kv.Key.StartsWith("$")) bindings.Set(kv.Key, kv.Value);
                    else Store.SetValue(kv.Key, kv.Value); // form state, kept as {value, componentType}
                }
                Store.Initialize(decls, bindings);
                _initializing = false;
            }
            if (!Streaming)
            {
                SyncQueries();
                SyncMutations();
            }
            EmitTreeChanged();
        }

        private void SyncQueries()
        {
            RefreshCtx();
            Queries.EvaluateStatements(Result.QueryStatements, _ctx);
        }

        private void SyncMutations()
        {
            RefreshCtx();
            List<KeyValuePair<string, string>> nodes = new List<KeyValuePair<string, string>>();
            foreach (MutationStatement mn in Result.MutationStatements)
            {
                object t = mn.ToolAST != null ? Evaluator.Evaluate(mn.ToolAST, _ctx, false) : null;
                nodes.Add(new KeyValuePair<string, string>(mn.StatementId, t == null ? "" : Ecma.ToJsString(t)));
            }
            Queries.RegisterMutations(nodes);
        }

        private void OnStoreChanged()
        {
            if (_initializing || _disposed) return;
            if (!Streaming && Result != null) SyncQueries();
            EmitTreeChanged();
        }

        private void OnQueriesChanged()
        {
            if (!_disposed) EmitTreeChanged();
        }

        /// <summary>Advance query auto-refresh timers. The host calls this periodically (optional).</summary>
        public void Tick(double delta) { Queries.Tick(delta); }

        /// <summary>Stop everything and break reference cycles. Call when the surface goes away.</summary>
        public void Dispose()
        {
            _disposed = true;
            Queries.Dispose();
            _ctx.GetState = null;
            _ctx.ResolveRefFn = null;
            _ctx.Functions = new Dictionary<string, LibFunction>();
        }

        // ---- evaluation --------------------------------------------------------------

        private void RefreshCtx()
        {
            OMap schema = Lib.Spec.Get("schema") as OMap ?? new OMap();
            Dictionary<string, LibFunction> fns = new Dictionary<string, LibFunction>();
            OMap fdefs = schema.Get("functions") as OMap ?? new OMap();
            foreach (KeyValuePair<string, object> kv in fdefs)
            {
                OMap fd = kv.Value as OMap ?? new OMap();
                LibFunction lf = new LibFunction();
                lf.Params = fd.Get("params") as OMap ?? new OMap();
                lf.HasReturns = fd.Has("returns");
                lf.Returns = fd.Get("returns");
                Func<OMap, object> impl;
                Lib.Functions.TryGetValue(kv.Key, out impl);
                lf.Fn = impl;
                fns[kv.Key] = lf;
            }
            _ctx.Functions = fns;
            _ctx.Actions = schema.Get("actions") as OMap ?? new OMap();
        }

        public static object UnwrapFieldValue(object v)
        {
            OMap m = v as OMap;
            return m != null && m.Has("value") ? m.Get("value") : v;
        }

        private object GetStateInternal(string name)
        {
            if (_extraScope.Has(name)) return _extraScope.Get(name);
            return UnwrapFieldValue(Store.GetValue(name));
        }

        private object ResolveRefInternal(string name)
        {
            object m = Queries.GetMutationResult(name);
            if (m != null) return m;
            return Queries.GetResult(name);
        }

        /// <summary>The evaluation context (state, query results, library functions). Read-only for hosts.</summary>
        public EvalCtx Context()
        {
            RefreshCtx();
            return _ctx;
        }

        /// <summary>Evaluate the tree against the current store and query results.</summary>
        public EvalTreeResult EvaluateTree()
        {
            EvalTreeResult r = new EvalTreeResult();
            if (Result == null) return r;
            RefreshCtx();
            if (Result.Root != null)
                r.Tree = Evaluator.EvaluateElement(Result.Root, _ctx, r.Errors);
            else if (Result.RootExpression != null)
            {
                object v = Evaluator.Evaluate(Result.RootExpression, _ctx, true);
                if (Ast.IsElement(v)) r.Tree = Evaluator.EvaluateElement((OMap)v, _ctx, r.Errors);
                else
                {
                    OMap e = new OMap();
                    e.Set("source", "runtime");
                    e.Set("code", "no-root");
                    e.Set("statementId", "root");
                    e.Set("message", "root does not evaluate to a component");
                    r.Errors.Add(e);
                }
            }
            return r;
        }

        /// <summary>Every error: parser, runtime (from EvaluateTree) and failed queries/mutations.</summary>
        public List<OMap> GetErrors(List<OMap> runtimeErrors)
        {
            List<OMap> o = new List<OMap>();
            if (Result != null)
            {
                foreach (OMap e in Result.Meta.Errors)
                {
                    OMap c = e.Clone();
                    c.Set("source", "parser");
                    o.Add(c);
                }
            }
            if (runtimeErrors != null) o.AddRange(runtimeErrors);
            o.AddRange(Queries.GetErrors());
            return o;
        }

        /// <summary>Retry failed queries.</summary>
        public void Retry()
        {
            List<string> ids = new List<string>();
            foreach (OMap e in Queries.GetErrors())
                if ("query".Equals(e.Get("source"))) ids.Add((string)e.Get("statementId"));
            Queries.Invalidate(ids);
        }

        // ---- fields and bindings -----------------------------------------------------

        public object GetFieldValue(string formName, string name)
        {
            if (formName == "") return UnwrapFieldValue(Store.GetValue(name));
            OMap data = Store.GetValue(formName) as OMap;
            if (data == null) return null;
            return UnwrapFieldValue(data.Get(name));
        }

        public void SetFieldValue(string formName, string componentType, string name, object value)
        {
            SetFieldValue(formName, componentType, name, value, true);
        }

        /// <summary>Write a form field as {value, componentType}; page-level when formName is empty.</summary>
        public void SetFieldValue(string formName, string componentType, string name, object value, bool notifySave)
        {
            OMap wrapped = new OMap().Put("value", value).Put("componentType", componentType);
            if (formName == "") Store.SetValue(name, wrapped);
            else
            {
                OMap raw = Store.GetValue(formName) as OMap;
                OMap data = raw != null ? raw.Clone() : new OMap();
                data.Set(name, wrapped);
                Store.SetValue(formName, data);
            }
            if (notifySave) EmitStateChanged();
        }

        private void EmitStateChanged()
        {
            Action<OMap> h = StateChanged;
            if (h != null) h(Store.Snapshot());
        }

        /// <summary>
        /// Write a bindable prop: binding is the {__reactive: "assign", target, expr} an evaluated
        /// element carries; $value in expr is the new value.
        /// </summary>
        public void SetBinding(OMap binding, object value)
        {
            _extraScope = new OMap().Put("$value", value);
            object next = Evaluator.Evaluate((Node)binding.Get("expr"), _ctx, false);
            _extraScope = new OMap();
            Store.SetValue((string)binding.Get("target"), next);
            EmitStateChanged();
        }

        /// <summary>Current value for a bound prop (the store value of its target).</summary>
        public object GetBindingValue(OMap binding) { return GetStateInternal((string)binding.Get("target")); }

        /// <summary>What an action event carries: the named form, or the whole store.</summary>
        public OMap GetFormPayload(string formName)
        {
            if (formName != "")
            {
                OMap raw = Store.GetValue(formName) as OMap;
                if (raw != null) return new OMap().Put(formName, raw);
            }
            return Store.Snapshot();
        }

        /// <summary>A component's default value is stored once streaming ends, unless the user set one.</summary>
        public void ApplyDefault(string formName, string componentType, string name, object existing, object defaultValue)
        {
            if (!Streaming && existing == null && defaultValue != null)
                SetFieldValue(formName, componentType, name, defaultValue, false);
        }

        // ---- actions -----------------------------------------------------------------

        private void EmitEvent(string type, string message, OMap prms, string formName)
        {
            OMap e = new OMap();
            e.Set("type", type);
            e.Set("params", prms);
            e.Set("humanFriendlyMessage", message);
            e.Set("formState", GetFormPayload(formName));
            if (formName != "") e.Set("formName", formName);
            Action<OMap> h = HostEvent;
            if (h != null) h(e);
        }

        /// <summary>
        /// Run a Button's action. action is an action plan {steps}, a legacy {type, params} map,
        /// or null (sends label as continue_conversation). Plans run in order; a failed @Run of a
        /// mutation stops the rest. done (optional) runs when the plan has finished or halted,
        /// possibly later when a tool is asynchronous (Pending). Form state is read per step, so
        /// an earlier @Set is visible to a later event.
        /// </summary>
        public void TriggerAction(string label, string formName, object action, Action done)
        {
            if (formName == null) formName = "";
            OMap am = action as OMap;
            if (am != null && !am.Has("steps"))
            {
                object tv = am.Get("type");
                string type = tv == null ? "continue_conversation" : Ecma.ToJsString(tv);
                if (_ctx.Actions.Has(type)) { Complete(done); return; } // a legacy object cannot pose as a custom action
                OMap src = am.Get("params") as OMap;
                OMap prms = src != null ? src.Clone() : new OMap();
                foreach (string k in new string[] { "url", "context" })
                {
                    object v = am.Get(k);
                    if (v != null && !"".Equals(v)) prms.Set(k, v);
                }
                EmitEvent(type, label, prms, formName);
                Complete(done);
                return;
            }
            if (Ast.IsActionPlan(action))
            {
                List<object> steps = (List<object>)am.Get("steps");
                RunSteps(steps, 0, formName, done);
                return;
            }
            EmitEvent("continue_conversation", label, new OMap(), formName);
            Complete(done);
        }

        private static void Complete(Action done) { if (done != null) done(); }

        private void RunSteps(List<object> steps, int index, string formName, Action done)
        {
            if (index >= steps.Count) { Complete(done); return; }
            OMap step = steps[index] as OMap;
            if (step == null) { RunSteps(steps, index + 1, formName, done); return; }
            RunStep(step, formName, delegate(bool go)
            {
                if (!go) { Complete(done); return; }
                RunSteps(steps, index + 1, formName, done);
            });
        }

        /// <summary>cont(false) halts the plan.</summary>
        private void RunStep(OMap step, string formName, Action<bool> cont)
        {
            string type = step.Get("type") as string;
            switch (type)
            {
                case "run":
                    if ("mutation".Equals(step.Get("refType")))
                    {
                        OMap args = new OMap();
                        string sid = (string)step.Get("statementId");
                        foreach (MutationStatement mn in Result.MutationStatements)
                        {
                            if (mn.StatementId == sid)
                            {
                                if (mn.ArgsAST != null)
                                {
                                    OMap a = Evaluator.Evaluate(mn.ArgsAST, _ctx, false) as OMap;
                                    if (a != null) args = a;
                                }
                                break;
                            }
                        }
                        Queries.FireMutation(sid, args, null, cont);
                        return;
                    }
                    Queries.Invalidate(new List<string> { (string)step.Get("statementId") });
                    break;
                case "continue_conversation":
                    {
                        OMap prms = new OMap();
                        if (step.Has("context")) prms.Set("context", step.Get("context"));
                        object msg = step.Get("message");
                        EmitEvent("continue_conversation", msg == null ? "" : Ecma.ToJsString(msg), prms, formName);
                        break;
                    }
                case "open_url":
                    EmitEvent("open_url", "", new OMap().Put("url", step.Get("url")), formName);
                    break;
                case "custom_action":
                    EmitEvent((string)step.Get("name"), "", step.Get("params") as OMap ?? new OMap(), formName);
                    break;
                case "set":
                    if (step.Get("valueAST") != null)
                    {
                        Store.SetValue((string)step.Get("target"), Evaluator.Evaluate((Node)step.Get("valueAST"), _ctx, false));
                        EmitStateChanged();
                    }
                    break;
                case "reset":
                    {
                        OMap decls = Result != null ? Result.StateDeclarations : new OMap();
                        foreach (object target in (List<object>)step.Get("targets"))
                            Store.SetValue((string)target, decls.Get((string)target), true);
                        EmitStateChanged();
                        break;
                    }
            }
            cont(true);
        }
    }
}
