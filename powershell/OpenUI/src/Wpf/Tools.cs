// Tool registry for Query/Mutation calls made by generated programs.
//
// The model never supplies code. A tool is a name the host registered together with a
// PowerShell script block (or a native delegate). The runtime calls the broker on the UI
// thread; the broker answers with a Pending that is settled later, on the UI thread:
//   - Worker mode (default): the script text runs in a private runspace on a worker thread.
//   - Caller mode (Show-OpenUI -Wait): calls are queued and the caller's own runspace runs
//     the registered script block (closures and session state intact), then Completes them.
// Mutating tools first ask the user through a confirmation dialog that names the exact
// tool and arguments. Results are converted to plain data (OMap/List/string/double/bool).
using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    public sealed class ToolDef
    {
        public string Name = "";
        public string Description = "";
        public OMap InputSchema;
        public OMap OutputSchema;
        public bool Mutation;
        /// <summary>The registered script block (opaque here; the caller's runspace invokes it).</summary>
        public object Script;
        /// <summary>Script block text for the worker runspace.</summary>
        public string ScriptText = "";
        /// <summary>Native implementation (tests, built-ins). Wins over the script.</summary>
        public Func<OMap, object> Native;
    }

    public sealed class ToolCall
    {
        public ToolDef Def;
        public OMap Args;
        internal Pending Pending;
        internal ToolBroker Broker;

        /// <summary>The arguments as a PowerShell hashtable.</summary>
        public Hashtable ArgsTable { get { return (Hashtable)PsConvert.ToPs(Args); } }

        public void Complete(object psResult) { Broker.Settle(Pending, PsConvert.ToData(psResult, 6, 2000), null); }
        public void Fail(string message) { Broker.Settle(Pending, null, message); }
    }

    public sealed class ToolLogEntry
    {
        public string Name;
        public string ArgsJson;
        public bool Mutation;
        public string Outcome;   // ok, denied, error
    }

    public sealed class ToolBroker
    {
        public readonly Dictionary<string, ToolDef> Defs = new Dictionary<string, ToolDef>();
        public Dispatcher Ui;
        public Window Owner;
        /// <summary>Theme of the host window; the confirm dialog uses it (light when null).</summary>
        public Theme Theme;
        /// <summary>true: calls are queued for the caller's runspace (TryTake/Complete).</summary>
        public bool CallerMode;
        /// <summary>Tests: decides a mutation confirmation without a dialog.</summary>
        public Func<ToolDef, OMap, bool> ConfirmHook;
        /// <summary>"Ask" (dialog, default), or "Allow" / "Deny" for automation and tests. Chosen by the host script, never by the model.</summary>
        public string ConfirmPolicy = "Ask";
        public int TimeoutMs = 30000;
        public readonly List<ToolLogEntry> Log = new List<ToolLogEntry>();
        private readonly BlockingCollection<ToolCall> _queue = new BlockingCollection<ToolCall>();
        private WorkerRunspace _worker;

        public void Add(ToolDef d) { lock (Defs) Defs[d.Name] = d; }

        /// <summary>The Runtime.Tools map.</summary>
        public Dictionary<string, Func<OMap, object>> Build()
        {
            Dictionary<string, Func<OMap, object>> map = new Dictionary<string, Func<OMap, object>>();
            lock (Defs)
            {
                foreach (KeyValuePair<string, ToolDef> kv in Defs)
                {
                    ToolDef d = kv.Value;
                    map[kv.Key] = delegate(OMap args) { return Invoke(d, args); };
                }
            }
            return map;
        }

        /// <summary>Tool descriptions for the prompt builder (tools option).</summary>
        public List<object> Specs()
        {
            List<object> l = new List<object>();
            lock (Defs)
            {
                foreach (ToolDef d in Defs.Values)
                {
                    OMap s = new OMap();
                    s.Set("name", d.Name);
                    string desc = d.Description;
                    if (d.Mutation) desc += (desc == "" ? "" : " ") + "(Changes state: call it with Mutation(), never Query().)";
                    s.Set("description", desc);
                    s.Set("inputSchema", d.InputSchema ?? new OMap().Put("type", "object").Put("properties", new OMap()));
                    if (d.OutputSchema != null) s.Set("outputSchema", d.OutputSchema);
                    l.Add(s);
                }
            }
            return l;
        }

        private void Record(ToolDef d, OMap args, string outcome)
        {
            lock (Log)
            {
                ToolLogEntry e = new ToolLogEntry();
                e.Name = d.Name; e.ArgsJson = Json.Stringify(args); e.Mutation = d.Mutation; e.Outcome = outcome;
                Log.Add(e);
            }
        }

        private object Invoke(ToolDef d, OMap args)
        {
            Pending p = new Pending();
            OMap a = args ?? new OMap();
            if (d.Mutation)
            {
                bool? auto = null;
                if (ConfirmHook != null) auto = ConfirmHook(d, a);
                else if (ConfirmPolicy == "Allow") auto = true;
                else if (ConfirmPolicy == "Deny") auto = false;
                if (auto.HasValue)
                {
                    if (!auto.Value) { Record(d, a, "denied"); p.Reject("Denied: you did not allow " + d.Name + "."); return p; }
                    Execute(d, a, p);
                    return p;
                }
                Ui.BeginInvoke(DispatcherPriority.Background, new Action(delegate
                {
                    if (!ConfirmDialog.Ask(Owner, d, a, Theme)) { Record(d, a, "denied"); p.Reject("Denied: you did not allow " + d.Name + "."); }
                    else Execute(d, a, p);
                }));
                return p;
            }
            Execute(d, a, p);
            return p;
        }

        private void Execute(ToolDef d, OMap args, Pending p)
        {
            Record(d, args, "ok");
            if (d.Native != null)
            {
                object r;
                try { r = d.Native(args); } catch (Exception ex) { r = new ToolError(ex.Message); }
                Pending np = r as Pending;
                if (np == null) { p.Resolve(r); return; }
                if (np.Done) p.Resolve(np.Value);
                else np.Settled += delegate { p.Resolve(np.Value); };
                return;
            }
            if (CallerMode)
            {
                ToolCall c = new ToolCall();
                c.Def = d; c.Args = args; c.Pending = p; c.Broker = this;
                _queue.Add(c);
                return;
            }
            if (_worker == null) _worker = new WorkerRunspace();
            Dispatcher ui = Ui;
            int timeout = TimeoutMs;
            _worker.Enqueue(delegate
            {
                object result = null; string error = null;
                try { result = _worker.Run(d.ScriptText, args, timeout); }
                catch (Exception ex) { error = ex.Message; }
                Settle(p, result, error);
            });
        }

        /// <summary>Resolve a Pending on the UI thread (callable from any thread).</summary>
        internal void Settle(Pending p, object value, string error)
        {
            Action a = delegate { if (error != null) p.Reject(error); else p.Resolve(value); };
            if (Ui == null || Ui.CheckAccess()) a(); else Ui.BeginInvoke(DispatcherPriority.Normal, a);
        }

        /// <summary>Caller mode: wait up to timeoutMs for the next queued call (null on timeout).</summary>
        public ToolCall TryTake(int timeoutMs)
        {
            ToolCall c;
            return _queue.TryTake(out c, timeoutMs) ? c : null;
        }

        public void Shutdown()
        {
            if (_worker != null) _worker.Dispose();
            _worker = null;
        }
    }

    /// <summary>One private runspace on one worker thread; runs script text with a hashtable argument.</summary>
    public sealed class WorkerRunspace : IDisposable
    {
        private readonly BlockingCollection<Action> _jobs = new BlockingCollection<Action>();
        private readonly Thread _thread;
        private Runspace _rs;
        private volatile bool _disposed;

        public WorkerRunspace()
        {
            _thread = new Thread(Loop);
            _thread.IsBackground = true;
            _thread.Name = "OpenUI tool worker";
            _thread.Start();
        }

        public void Enqueue(Action job) { if (!_disposed) _jobs.Add(job); }

        private void Loop()
        {
            foreach (Action job in _jobs.GetConsumingEnumerable())
            {
                try { job(); } catch (Exception) { }
            }
        }

        public object Run(string scriptText, OMap args, int timeoutMs)
        {
            if (_rs == null)
            {
                _rs = RunspaceFactory.CreateRunspace(InitialSessionState.CreateDefault());
                _rs.Open();
            }
            using (PowerShell ps = PowerShell.Create())
            {
                ps.Runspace = _rs;
                ps.AddScript("param($t, $a) $sb = [scriptblock]::Create($t); & $sb $a");
                ps.AddArgument(scriptText);
                ps.AddArgument(PsConvert.ToPs(args));
                IAsyncResult ar = ps.BeginInvoke();
                if (!ar.AsyncWaitHandle.WaitOne(timeoutMs))
                {
                    ps.Stop();
                    throw new TimeoutException("The tool did not finish within " + (timeoutMs / 1000) + " seconds.");
                }
                PSDataCollection<PSObject> output = ps.EndInvoke(ar);
                if (ps.HadErrors && output.Count == 0 && ps.Streams.Error.Count > 0)
                    throw new InvalidOperationException(ps.Streams.Error[0].ToString());
                if (output.Count == 0) return null;
                if (output.Count == 1) return PsConvert.ToData(output[0], 6, 2000);
                List<object> l = new List<object>();
                foreach (PSObject o in output) l.Add(PsConvert.ToData(o, 6, 2000));
                return l;
            }
        }

        public void Dispose()
        {
            _disposed = true;
            _jobs.CompleteAdding();
            try { if (_rs != null) _rs.Dispose(); } catch (Exception) { }
        }
    }

    /// <summary>The "this tool changes things" dialog. Names the exact tool and arguments.</summary>
    public static class ConfirmDialog
    {
        public static string Describe(ToolDef d, OMap args)
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("Tool: ").Append(d.Name).Append('\n');
            if (d.Description != "") sb.Append(d.Description).Append('\n');
            sb.Append("\nArguments:\n");
            if (args == null || args.Count == 0) sb.Append("  (none)\n");
            else foreach (KeyValuePair<string, object> kv in args) sb.Append("  ").Append(kv.Key).Append(" = ").Append(Json.Stringify(kv.Value)).Append('\n');
            return sb.ToString();
        }

        public static bool Ask(Window owner, ToolDef d, OMap args) { return Ask(owner, d, args, null); }

        public static bool Ask(Window owner, ToolDef d, OMap args, Theme theme)
        {
            Window w = Build(owner, d, args, theme);
            w.ShowDialog();
            return w.Tag is bool && (bool)w.Tag;
        }

        /// <summary>Builds the themed dialog without showing it (Tag becomes true when "Run it" is pressed).</summary>
        public static Window Build(Window owner, ToolDef d, OMap args, Theme theme)
        {
            if (theme == null) theme = Theme.Light();
            Window w = new Window();
            w.Title = "Allow this action?";
            w.SizeToContent = SizeToContent.WidthAndHeight;
            w.MinWidth = 420; w.MaxWidth = 560;
            w.ResizeMode = ResizeMode.NoResize;
            w.ShowInTaskbar = false;
            w.Topmost = true;
            w.Background = theme.Window;
            System.Windows.Documents.TextElement.SetForeground(w, theme.Text);
            if (owner != null && owner.IsVisible) { w.Owner = owner; w.WindowStartupLocation = WindowStartupLocation.CenterOwner; }
            else w.WindowStartupLocation = WindowStartupLocation.CenterScreen;
            StackPanel sp = new StackPanel();
            sp.MaxWidth = 520;
            TextBlock head = theme.Label("The generated interface wants to run a tool that changes things. Allow it?", 16, true, theme.Text);
            head.FontFamily = theme.FontDisplay; head.Margin = new Thickness(0, 0, 0, 16);
            TextBlock body = theme.Label(Describe(d, args).TrimEnd(), 13, false, theme.Text);
            body.FontFamily = theme.FontMono;
            Border box = new Border();
            box.Background = theme.Sunk; box.BorderBrush = theme.Line; box.BorderThickness = new Thickness(1);
            box.CornerRadius = new CornerRadius(theme.ButtonRadius); box.Padding = new Thickness(16, 12, 16, 12);
            box.Child = body;
            StackPanel row = new StackPanel();
            row.Orientation = Orientation.Horizontal; row.HorizontalAlignment = HorizontalAlignment.Right; row.Margin = new Thickness(0, 24, 0, 0);
            Button no = new Button(); no.Content = "Cancel"; no.IsCancel = true; no.IsDefault = true; theme.StyleButton(no, "secondary", false); no.Margin = new Thickness(0, 0, 8, 0);
            Button yes = new Button(); yes.Content = "Run it"; theme.StyleButton(yes, "primary", false);
            no.Margin = new Thickness(0, 0, 12, 0);
            w.Tag = false;
            yes.Click += delegate { w.Tag = true; w.Close(); };
            no.Click += delegate { w.Close(); };
            row.Children.Add(no); row.Children.Add(yes);
            sp.Children.Add(head); sp.Children.Add(box); sp.Children.Add(row);
            Border pad = new Border(); pad.Padding = new Thickness(24); pad.Child = sp;
            w.Content = pad;
            w.Loaded += delegate { no.Focus(); };
            return w;
        }
    }

    /// <summary>PowerShell objects to plain data and back.</summary>
    public static class PsConvert
    {
        public static bool IsScalar(object v)
        {
            if (v == null) return true;
            if (v is PSObject) v = ((PSObject)v).BaseObject;
            return v is string || v is char || v is bool || v is DateTime || v is DateTimeOffset || v is TimeSpan || v is Guid || v is Uri
                || v is Enum || v is Version || IsNumber(v);
        }

        private static bool IsNumber(object v)
        {
            return v is byte || v is sbyte || v is short || v is ushort || v is int || v is uint || v is long || v is ulong
                || v is float || v is double || v is decimal;
        }

        /// <summary>A value as OpenUI data: null, bool, double, string, List, OMap. Depth and size are capped.</summary>
        public static object ToData(object v, int depth, int maxItems)
        {
            PSObject pso = v as PSObject;
            if (pso != null)
            {
                object bo = pso.BaseObject;
                if (bo is PSCustomObject)
                {
                    OMap m = new OMap();
                    foreach (PSPropertyInfo pi in pso.Properties)
                    {
                        if (!(pi is PSNoteProperty) && !(pi is PSProperty)) continue;
                        object pv;
                        try { pv = pi.Value; } catch (Exception) { continue; }
                        m.Set(pi.Name, depth <= 0 ? Scalar(pv) : ToData(pv, depth - 1, maxItems));
                    }
                    return m;
                }
                v = bo;
            }
            if (v == null) return null;
            if (v is bool) return v;
            if (v is string) return v;
            if (v is char) return v.ToString();
            if (IsNumber(v)) return Convert.ToDouble(v, System.Globalization.CultureInfo.InvariantCulture);
            if (v is DateTime) return ((DateTime)v).ToString("yyyy-MM-dd HH:mm:ss", System.Globalization.CultureInfo.InvariantCulture);
            if (v is DateTimeOffset) return ((DateTimeOffset)v).ToString("yyyy-MM-dd HH:mm:ss zzz", System.Globalization.CultureInfo.InvariantCulture);
            if (v is TimeSpan || v is Guid || v is Uri || v is Enum || v is Version) return v.ToString();
            if (v is byte[]) return "<" + ((byte[])v).Length + " bytes>";
            if (v is OMap || v is Pending) return v;
            IDictionary dict = v as IDictionary;
            if (dict != null)
            {
                OMap m = new OMap();
                foreach (DictionaryEntry de in dict)
                    m.Set(Convert.ToString(de.Key), depth <= 0 ? Scalar(de.Value) : ToData(de.Value, depth - 1, maxItems));
                return m;
            }
            IEnumerable en = v as IEnumerable;
            if (en != null)
            {
                List<object> l = new List<object>();
                foreach (object o in en)
                {
                    if (l.Count >= maxItems) break;
                    l.Add(depth <= 0 ? Scalar(o) : ToData(o, depth - 1, maxItems));
                }
                return l;
            }
            if (depth <= 0) return Scalar(v);
            OMap res = new OMap();
            foreach (KeyValuePair<string, object> kv in ReadProps(v, 40, false))
                res.Set(kv.Key, ToData(kv.Value, depth - 1, maxItems));
            return res;
        }

        private static object Scalar(object v)
        {
            if (v is PSObject) v = ((PSObject)v).BaseObject;
            if (v == null) return null;
            if (IsScalar(v)) return ToData(v, 0, 0);
            return v.ToString();
        }

        /// <summary>Public readable instance properties (failures skipped). scalarsOnly keeps simple types.</summary>
        private static List<KeyValuePair<string, object>> ReadProps(object o, int max, bool scalarsOnly)
        {
            List<KeyValuePair<string, object>> l = new List<KeyValuePair<string, object>>();
            PSObject pso = o as PSObject ?? PSObject.AsPSObject(o);
            if (pso != null)
            {
                foreach (PSPropertyInfo pi in pso.Properties)
                {
                    object pv;
                    try { pv = pi.Value; } catch (Exception) { continue; }
                    if (scalarsOnly && !IsScalar(pv)) continue;
                    l.Add(new KeyValuePair<string, object>(pi.Name, pv));
                    if (l.Count >= max) break;
                }
                return l;
            }
            object b = o;
            foreach (PropertyInfo pi in b.GetType().GetProperties(BindingFlags.Public | BindingFlags.Instance))
            {
                if (pi.GetIndexParameters().Length > 0 || !pi.CanRead) continue;
                object pv;
                try { pv = pi.GetValue(b, null); } catch (Exception) { continue; }
                if (scalarsOnly && !IsScalar(pv)) continue;
                l.Add(new KeyValuePair<string, object>(pi.Name, pv));
                if (l.Count >= max) break;
            }
            return l;
        }

        /// <summary>Plain data to values a PowerShell script expects: Hashtable, object[], int/double, string.</summary>
        public static object ToPs(object v)
        {
            OMap m = v as OMap;
            if (m != null)
            {
                Hashtable h = new Hashtable(StringComparer.OrdinalIgnoreCase);
                foreach (KeyValuePair<string, object> kv in m) h[kv.Key] = ToPs(kv.Value);
                return h;
            }
            List<object> l = v as List<object>;
            if (l != null)
            {
                object[] a = new object[l.Count];
                for (int i = 0; i < a.Length; i++) a[i] = ToPs(l[i]);
                return a;
            }
            if (v is double)
            {
                double d = (double)v;
                if (d == Math.Floor(d) && Math.Abs(d) < 2147483647.0) return (int)d;
            }
            return v;
        }

        /// <summary>
        /// Pipeline objects to a compact table context: {name, count, shown, truncated, columns, rows}.
        /// props null: the first scalar properties (12). Otherwise the named ones (wildcards allowed).
        /// Rows are dropped from the end until the JSON fits maxChars.
        /// </summary>
        public static OMap Table(IList items, string[] props, string name, int maxItems, int maxChars)
        {
            List<string> columns = new List<string>();
            List<OMap> rows = new List<OMap>();
            int total = items.Count;
            foreach (object item in items)
            {
                if (rows.Count >= maxItems) break;
                OMap row = new OMap();
                PSObject pso = item as PSObject;
                object b = pso != null ? pso.BaseObject : item;
                if (IsScalar(b) && !(b is PSCustomObject))
                {
                    row.Set("value", Scalar(b));
                }
                else
                {
                    List<KeyValuePair<string, object>> all;
                    IDictionary dict = b as IDictionary;
                    if (dict != null)
                    {
                        all = new List<KeyValuePair<string, object>>();
                        foreach (DictionaryEntry de in dict) all.Add(new KeyValuePair<string, object>(Convert.ToString(de.Key), de.Value));
                    }
                    else all = ReadProps(item, props == null ? 400 : 4000, false);
                    List<WildcardPattern> pats = new List<WildcardPattern>();
                    if (props != null) foreach (string p in props) pats.Add(new WildcardPattern(p, WildcardOptions.IgnoreCase));
                    int scalarCount = 0;
                    if (props != null)
                    {
                        // keep the order the caller asked for
                        foreach (string p in props)
                        {
                            WildcardPattern wp = new WildcardPattern(p, WildcardOptions.IgnoreCase);
                            foreach (KeyValuePair<string, object> kv in all)
                                if (wp.IsMatch(kv.Key) && !row.Has(kv.Key)) row.Set(kv.Key, Scalar(kv.Value));
                        }
                    }
                    else
                    {
                        foreach (KeyValuePair<string, object> kv in all)
                        {
                            if (!IsScalar(kv.Value)) continue;
                            row.Set(kv.Key, Scalar(kv.Value));
                            if (++scalarCount >= 12) break;
                        }
                    }
                }
                foreach (string k in row.Keys()) if (!columns.Contains(k)) columns.Add(k);
                rows.Add(row);
            }
            OMap ctx = null;
            while (true)
            {
                List<object> colList = new List<object>();
                foreach (string c in columns) colList.Add(c);
                List<object> rowList = new List<object>();
                foreach (OMap r in rows) rowList.Add(r);
                ctx = new OMap();
                ctx.Set("name", name);
                ctx.Set("count", (double)total);
                ctx.Set("shown", (double)rows.Count);
                ctx.Set("truncated", rows.Count < total);
                ctx.Set("columns", colList);
                ctx.Set("rows", rowList);
                if (rows.Count <= 1 || Json.Stringify(ctx).Length <= maxChars) break;
                rows.RemoveRange(rows.Count * 3 / 4, rows.Count - rows.Count * 3 / 4);
            }
            return ctx;
        }
    }
}
