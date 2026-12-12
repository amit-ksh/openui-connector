// Reactive Query / Mutation manager (language.md 6.1, 6.2). Host-agnostic.
//
// Tools are delegates Func<OMap, object> held in Tools (name -> delegate). A tool may
// return a plain value, a ToolError, or a Pending that the host settles later (async).
// Tools == null means "no provider": nothing is fetched. A tool that throws becomes a
// ToolError. Everything runs on the caller's thread; Pending.Resolve must be called on
// the thread that owns the runtime (the UI thread for a WPF host).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace OpenUI.Core
{
    /// <summary>A failed tool call.</summary>
    public sealed class ToolError
    {
        public string Message;
        /// <summary>"tool-error" or "mcp-error"</summary>
        public string Code;
        public ToolError(string message) : this(message, "tool-error") { }
        public ToolError(string message, string code) { Message = message; Code = code; }
    }

    /// <summary>A tool result the host settles later: Resolve(value) or Reject(message).</summary>
    public sealed class Pending
    {
        public bool Done;
        public object Value;
        public event Action Settled;

        public void Resolve(object v) { Settle(v); }
        public void Resolve() { Settle(null); }
        public void Reject(string message) { Settle(new ToolError(message)); }

        private void Settle(object v)
        {
            if (Done) return;
            Done = true;
            Value = v;
            Action h = Settled;
            if (h != null) h();
        }
    }

    public sealed class QueryEntry
    {
        public string ToolName;
        public object Args;
        public object Defaults;
        public string CacheKey = "";
        public string PrevCacheKey = "";
        public bool Loading;
        public bool EverFetched;
        public double RefreshInterval;
        public double Elapsed;
        public bool NeedsRefetch;
        public bool Waiting;
        public List<string> WaitFor = new List<string>();
        public OMap Error;
    }

    public sealed class CacheEntry
    {
        public object Data = Ast.Undefined;
        public bool InFlight;
        public bool Failed;
    }

    public sealed class MutationEntry
    {
        public string ToolName;
        public OMap Result;
        public OMap Error;
    }

    public sealed class QueryManager
    {
        private sealed class QNode
        {
            public string StatementId, ToolName;
            public object Args, Defaults;
            public double RefreshInterval;
            public OMap Deps;
            public bool Complete;
            public List<string> WaitFor;
        }

        private sealed class ToolOut
        {
            public bool Ok;
            public object Data;
            public string Code, Message;
            public List<string> Available = new List<string>();
        }

        /// <summary>Emitted whenever a query result, loading flag, mutation result or error changes.</summary>
        public event Action Changed;

        /// <summary>name -> tool delegate, or null for no provider.</summary>
        public Dictionary<string, Func<OMap, object>> Tools;

        private readonly OrderedMap<QueryEntry> _queries = new OrderedMap<QueryEntry>();
        private readonly OrderedMap<MutationEntry> _mutations = new OrderedMap<MutationEntry>();
        private readonly Dictionary<string, CacheEntry> _cache = new Dictionary<string, CacheEntry>();
        private bool _disposed;
        private int _generation;
        private List<QueryStatement> _statements = new List<QueryStatement>();
        private EvalCtx _ctx;
        private Func<string, OMap> _extraDeps;
        private readonly Dictionary<string, QNode> _nodes = new Dictionary<string, QNode>();
        private readonly Dictionary<string, Dictionary<string, object>> _seen = new Dictionary<string, Dictionary<string, object>>();

        private void EmitChanged() { Action h = Changed; if (h != null) h(); }

        // ---- cache key ---------------------------------------------------------------

        private static string Stable(object v)
        {
            if (Ast.IsUndefined(v)) return "\"__undefined__\"";
            if (v == null) return "null";
            if (v is bool) return (bool)v ? "true" : "false";
            if (v is double) return Ecma.NumberToString((double)v);
            if (v is string) return Json.Quote((string)v);
            List<object> list = v as List<object>;
            if (list != null)
            {
                List<string> parts = new List<string>();
                foreach (object x in list) parts.Add(Stable(x));
                return "[" + string.Join(",", parts.ToArray()) + "]";
            }
            OMap m = v as OMap;
            if (m != null)
            {
                List<string> keys = m.Keys();
                keys.Sort(string.CompareOrdinal);
                List<string> parts = new List<string>();
                foreach (string k in keys) parts.Add(Json.Quote(k) + ":" + Stable(m.Get(k)));
                return "{" + string.Join(",", parts.ToArray()) + "}";
            }
            return "null";
        }

        public static string BuildCacheKey(string toolName, object args, object deps)
        {
            string depsKey = deps != null ? "::" + Stable(deps) : "";
            return toolName + "::" + Stable(args) + depsKey;
        }

        // ---- query nodes -------------------------------------------------------------

        private QNode ToNode(QueryStatement st)
        {
            string toolName = "";
            if (st.ToolAST != null)
            {
                object t = Evaluator.Evaluate(st.ToolAST, _ctx, false);
                toolName = t == null ? "" : Ecma.ToJsString(t);
            }
            OMap deps = new OMap();
            foreach (string r in st.Deps) deps.Set(r, _ctx.State(r));
            if (_extraDeps != null)
            {
                OMap extra = _extraDeps(toolName);
                if (extra != null) foreach (KeyValuePair<string, object> kv in extra) deps.Set(kv.Key, kv.Value);
            }
            object refresh = st.RefreshAST != null ? Evaluator.Evaluate(st.RefreshAST, _ctx, false) : null;
            QNode n = new QNode();
            n.StatementId = st.StatementId;
            n.ToolName = toolName;
            n.Args = st.ArgsAST != null ? Evaluator.Evaluate(st.ArgsAST, _ctx, false) : null;
            n.Defaults = st.DefaultsAST != null ? Evaluator.Evaluate(st.DefaultsAST, _ctx, false) : null;
            n.RefreshInterval = refresh is double ? (double)refresh : 0.0;
            n.Deps = deps.Count > 0 ? deps : null;
            n.Complete = st.Complete;
            n.WaitFor = st.WaitFor;
            return n;
        }

        private QNode BuildNode(QueryStatement st)
        {
            Dictionary<string, object> reads = new Dictionary<string, object>();
            foreach (string id in st.WaitFor) reads[id] = GetData(id);
            QNode node = ToNode(st);
            _seen[st.StatementId] = reads;
            _nodes[st.StatementId] = node;
            return node;
        }

        /// <summary>Run the program's query statements. The context is read live on each evaluation.</summary>
        public void EvaluateStatements(List<QueryStatement> statements, EvalCtx context)
        {
            EvaluateStatements(statements, context, null);
        }

        public void EvaluateStatements(List<QueryStatement> statements, EvalCtx context, Func<string, OMap> extraDeps)
        {
            if (_disposed) return;
            _statements = statements;
            _ctx = context;
            _extraDeps = extraDeps;
            _nodes.Clear();
            _seen.Clear();
            List<QNode> nodes = new List<QNode>();
            foreach (QueryStatement st in statements) nodes.Add(BuildNode(st));
            ApplyNodes(nodes);
            ReevaluateReaders();
        }

        /// <summary>Re-evaluate readers whose waited-on result changed. Bounded so cycles end.</summary>
        private void ReevaluateReaders()
        {
            for (int round = 0; round < _statements.Count + 1; round++)
            {
                if (_disposed || _ctx == null) return;
                HashSet<string> stale = new HashSet<string>();
                foreach (QueryStatement st in _statements)
                {
                    foreach (string id in st.WaitFor)
                    {
                        Dictionary<string, object> seen;
                        object prev = null;
                        bool has = _seen.TryGetValue(st.StatementId, out seen) && seen.TryGetValue(id, out prev);
                        if (!has || !Ast.Same(GetData(id), prev))
                        {
                            stale.Add(st.StatementId);
                            break;
                        }
                    }
                }
                if (stale.Count == 0) return;
                List<QNode> nodes = new List<QNode>();
                foreach (QueryStatement st in _statements)
                    nodes.Add(stale.Contains(st.StatementId) ? BuildNode(st) : _nodes[st.StatementId]);
                ApplyNodes(nodes);
            }
        }

        private void ApplyNodes(List<QNode> nodes)
        {
            if (_disposed) return;
            HashSet<string> active = new HashSet<string>();
            foreach (QNode n in nodes) active.Add(n.StatementId);
            foreach (string sid in _queries.Keys())
            {
                if (!active.Contains(sid))
                {
                    QueryEntry q = _queries.Get(sid);
                    _queries.Remove(sid);
                    CleanupCache(q.CacheKey);
                    if (q.PrevCacheKey != "") CleanupCache(q.PrevCacheKey);
                }
            }
            foreach (QNode node in nodes)
            {
                if (!node.Complete) continue;
                string cacheKey = BuildCacheKey(node.ToolName, node.Args, node.Deps);
                string sid = node.StatementId;
                QueryEntry ex;
                if (_queries.TryGet(sid, out ex))
                {
                    if (ex.CacheKey != cacheKey) ex.PrevCacheKey = ex.CacheKey;
                    ex.ToolName = node.ToolName;
                    ex.Args = node.Args;
                    ex.Defaults = node.Defaults;
                    ex.CacheKey = cacheKey;
                }
                else
                {
                    QueryEntry ne = new QueryEntry();
                    ne.ToolName = node.ToolName; ne.Args = node.Args; ne.Defaults = node.Defaults; ne.CacheKey = cacheKey;
                    _queries.Set(sid, ne);
                }
                QueryEntry q = _queries.Get(sid);
                q.WaitFor = node.WaitFor;
                q.Waiting = false;
                foreach (string dep in node.WaitFor)
                {
                    if (Ast.IsUndefined(GetData(dep))) { q.Waiting = true; break; }
                }
                if (q.Waiting) continue;
                CacheEntry entry;
                bool has = _cache.TryGetValue(cacheKey, out entry);
                bool settled = has && (!Ast.IsUndefined(entry.Data) || entry.Failed);
                if (Tools != null && !settled && !(has && entry.InFlight)) ExecuteFetch(cacheKey, sid);
                q.RefreshInterval = node.RefreshInterval;
            }
            EmitChanged();
        }

        // ---- fetching ----------------------------------------------------------------

        private void CallTool(string toolName, OMap args, Action<ToolOut> cont)
        {
            Func<OMap, object> fn = null;
            if (Tools == null || !Tools.TryGetValue(toolName, out fn) || fn == null)
            {
                ToolOut nf = new ToolOut();
                nf.Ok = false; nf.Code = "tool-not-found"; nf.Message = "";
                if (Tools != null) nf.Available = new List<string>(Tools.Keys);
                cont(nf);
                return;
            }
            object r;
            try { r = fn(args); }
            catch (Exception ex) { r = new ToolError(ex.Message); }
            Pending p = r as Pending;
            if (p != null)
            {
                if (!p.Done)
                {
                    Action h = null;
                    h = delegate { p.Settled -= h; Finish(p.Value, cont); };
                    p.Settled += h;
                    return;
                }
                r = p.Value;
            }
            Finish(r, cont);
        }

        private static void Finish(object r, Action<ToolOut> cont)
        {
            ToolOut o = new ToolOut();
            ToolError te = r as ToolError;
            if (te != null) { o.Ok = false; o.Code = te.Code; o.Message = te.Message; }
            else { o.Ok = true; o.Data = r; }
            cont(o);
        }

        private void ExecuteFetch(string cacheKey, string sid)
        {
            if (Tools == null) return;
            QueryEntry q = _queries.Get(sid);
            if (q == null) return;
            string toolName = q.ToolName;
            object args = q.Args;
            CacheEntry entry;
            if (_cache.TryGetValue(cacheKey, out entry)) entry.InFlight = true;
            else
            {
                entry = new CacheEntry();
                entry.InFlight = true;
                _cache[cacheKey] = entry;
            }
            q.Loading = true;
            EmitChanged();
            CacheEntry fetchEntry = entry;
            CallTool(toolName, args as OMap ?? new OMap(), delegate(ToolOut outv)
            {
                if (!_disposed)
                {
                    QueryEntry current = _queries.Get(sid);
                    if (current == null || current.CacheKey != cacheKey)
                    {
                        // stale: the query was removed or its key changed; drop the result
                    }
                    else if (outv.Ok)
                    {
                        fetchEntry.Data = outv.Data;
                        fetchEntry.Failed = false;
                        current.EverFetched = true;
                        foreach (QueryEntry other in _queries.Values())
                            if (other.CacheKey == cacheKey) other.Error = null;
                        if (current.PrevCacheKey != "" && current.PrevCacheKey != cacheKey)
                        {
                            string prev = current.PrevCacheKey;
                            current.PrevCacheKey = "";
                            CleanupCache(prev);
                        }
                    }
                    else
                    {
                        OMap failure = Failure("Query", toolName, outv);
                        foreach (KeyValuePair<string, QueryEntry> kv in _queries)
                        {
                            if (kv.Value.CacheKey != cacheKey) continue;
                            OMap err = failure.Clone();
                            err.Set("source", "query");
                            err.Set("statementId", kv.Key);
                            kv.Value.Error = err;
                            fetchEntry.Failed = true;
                        }
                    }
                }
                fetchEntry.InFlight = false;
                QueryEntry cur = _queries.Get(sid);
                if (cur != null && cur.CacheKey == cacheKey)
                {
                    cur.Loading = false;
                    EmitChanged();
                    if (cur.NeedsRefetch)
                    {
                        cur.NeedsRefetch = false;
                        ExecuteFetch(cur.CacheKey, sid);
                    }
                }
                else EmitChanged();
                ReevaluateReaders();
            });
        }

        private static OMap Failure(string kind, string toolName, ToolOut o)
        {
            OMap e = new OMap();
            e.Set("component", kind);
            e.Set("toolName", toolName);
            e.Set("code", o.Code);
            switch (o.Code)
            {
                case "tool-not-found":
                    e.Set("message", kind + " tool \"" + toolName + "\" not found");
                    if (o.Available.Count > 0) e.Set("hint", "Available tools: " + string.Join(", ", o.Available.ToArray()));
                    break;
                case "mcp-error":
                    e.Set("message", kind + " \"" + toolName + "\" returned an error: " + o.Message);
                    break;
                default:
                    e.Set("message", kind + " \"" + toolName + "\" failed: " + o.Message);
                    break;
            }
            return e;
        }

        private void CleanupCache(string cacheKey)
        {
            foreach (QueryEntry q in _queries.Values())
                if (q.CacheKey == cacheKey || q.PrevCacheKey == cacheKey) return;
            _cache.Remove(cacheKey);
        }

        // ---- accessors ---------------------------------------------------------------

        /// <summary>Fetched result, or the previous one while refetching; Undefined before the first.</summary>
        private object GetData(string sid)
        {
            QueryEntry q = _queries.Get(sid);
            if (q == null) return Ast.Undefined;
            CacheEntry e;
            object data = _cache.TryGetValue(q.CacheKey, out e) ? e.Data : Ast.Undefined;
            if (!Ast.IsUndefined(data) || q.PrevCacheKey == "") return data;
            CacheEntry pe;
            return _cache.TryGetValue(q.PrevCacheKey, out pe) ? pe.Data : Ast.Undefined;
        }

        public bool HasQuery(string sid) { return _queries.Has(sid); }

        /// <summary>The query result, or its defaults before the first fetch; null for unknown ids.</summary>
        public object GetResult(string sid)
        {
            QueryEntry q = _queries.Get(sid);
            if (q == null) return null;
            object data = GetData(sid);
            return Ast.IsUndefined(data) ? q.Defaults : data;
        }

        /// <summary>{toolName, args} the query was last evaluated with, or null.</summary>
        public OMap GetCall(string sid)
        {
            QueryEntry q = _queries.Get(sid);
            return q == null ? null : new OMap().Put("toolName", q.ToolName).Put("args", q.Args);
        }

        public bool IsLoading(string sid) { return IsPending(sid, new HashSet<string>()); }

        public bool IsAnyLoading()
        {
            foreach (QueryEntry q in _queries.Values()) if (q.Loading) return true;
            return false;
        }

        private bool IsPending(string sid, HashSet<string> seen)
        {
            QueryEntry q = _queries.Get(sid);
            if (q == null || seen.Contains(sid)) return false;
            seen.Add(sid);
            if (q.Loading) return true;
            if (q.Waiting)
                foreach (string dep in q.WaitFor)
                    if (IsPending(dep, seen)) return true;
            return false;
        }

        /// <summary>Errors of every failed query and mutation, in OpenUIError shape.</summary>
        public List<OMap> GetErrors()
        {
            List<OMap> o = new List<OMap>();
            foreach (QueryEntry q in _queries.Values()) if (q.Error != null) o.Add(q.Error);
            foreach (MutationEntry m in _mutations.Values()) if (m.Error != null) o.Add(m.Error);
            return o;
        }

        /// <summary>Refetch the given queries (all when empty). A query in flight refetches after it lands.</summary>
        public void Invalidate(List<string> ids)
        {
            if (_disposed || Tools == null) return;
            List<string> targets = new List<string>();
            if (ids == null || ids.Count == 0) targets = _queries.Keys();
            else foreach (string id in ids) if (_queries.Has(id)) targets.Add(id);
            foreach (string sid in targets)
            {
                QueryEntry q = _queries.Get(sid);
                if (q == null || q.Waiting) continue;
                CacheEntry entry;
                if (_cache.TryGetValue(q.CacheKey, out entry) && entry.InFlight) q.NeedsRefetch = true;
                else ExecuteFetch(q.CacheKey, sid);
            }
        }

        /// <summary>Advance auto-refresh timers (RefreshInterval seconds). The host calls this periodically.</summary>
        public void Tick(double delta)
        {
            if (_disposed || Tools == null) return;
            foreach (string sid in _queries.Keys())
            {
                QueryEntry q = _queries.Get(sid);
                if (q == null || q.RefreshInterval <= 0.0 || q.Waiting) continue;
                q.Elapsed += delta;
                if (q.Elapsed >= q.RefreshInterval)
                {
                    q.Elapsed = 0.0;
                    CacheEntry entry;
                    if (!_cache.TryGetValue(q.CacheKey, out entry) || !entry.InFlight) ExecuteFetch(q.CacheKey, sid);
                }
            }
        }

        // ---- mutations ---------------------------------------------------------------

        private static OMap MakeResult(string status, object data, object error)
        {
            return new OMap().Put("status", status).Put("data", data).Put("error", error);
        }

        /// <summary>Register the program's mutations: statement id and the tool name each calls.</summary>
        public void RegisterMutations(List<KeyValuePair<string, string>> nodes)
        {
            HashSet<string> active = new HashSet<string>();
            foreach (KeyValuePair<string, string> n in nodes) active.Add(n.Key);
            foreach (string sid in _mutations.Keys()) if (!active.Contains(sid)) _mutations.Remove(sid);
            foreach (KeyValuePair<string, string> n in nodes)
            {
                MutationEntry m;
                if (_mutations.TryGet(n.Key, out m))
                {
                    if (m.ToolName != n.Value)
                    {
                        m.ToolName = n.Value;
                        m.Result = MakeResult("idle", null, null);
                        m.Error = null;
                    }
                }
                else
                {
                    m = new MutationEntry();
                    m.ToolName = n.Value;
                    m.Result = MakeResult("idle", null, null);
                    _mutations.Set(n.Key, m);
                }
            }
            EmitChanged();
        }

        /// <summary>Fire a mutation; done(success) runs when it has settled (synchronously for sync tools).</summary>
        public void FireMutation(string sid, OMap args, List<string> refreshIds, Action<bool> done)
        {
            if (_disposed || Tools == null) { done(false); return; }
            MutationEntry m = _mutations.Get(sid);
            if (m == null) { done(false); return; }
            if ("loading".Equals(m.Result.Get("status"))) { done(false); return; } // no double submit
            int gen = _generation;
            m.Result = MakeResult("loading", null, null);
            EmitChanged();
            CallTool(m.ToolName, args, delegate(ToolOut outv)
            {
                if (_disposed || gen != _generation) { done(false); return; }
                bool success = outv.Ok;
                if (success)
                {
                    m.Result = MakeResult("success", outv.Data, null);
                    m.Error = null;
                }
                else
                {
                    string text = outv.Code != "tool-not-found" ? outv.Message : "[openui] No handler for tool \"" + m.ToolName + "\"";
                    m.Result = MakeResult("error", null, text);
                    OMap err = Failure("Mutation", m.ToolName, outv);
                    err.Set("source", "mutation");
                    err.Set("statementId", sid);
                    m.Error = err;
                }
                EmitChanged();
                if (success && refreshIds != null && refreshIds.Count > 0) Invalidate(refreshIds);
                done(success);
            });
        }

        public OMap GetMutationResult(string sid)
        {
            MutationEntry m = _mutations.Get(sid);
            return m == null ? null : m.Result;
        }

        // ---- lifecycle ---------------------------------------------------------------

        public void Activate() { _disposed = false; }

        public void Dispose()
        {
            _disposed = true;
            _generation++;
            foreach (QueryEntry q in _queries.Values())
            {
                q.RefreshInterval = 0.0;
                q.Loading = false;
                q.NeedsRefetch = false;
            }
            _mutations.Clear();
            _ctx = null;
            _extraDeps = null;
        }
    }
}
