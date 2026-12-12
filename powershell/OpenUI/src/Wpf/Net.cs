// Transports for the window host: a streaming OpenAI-compatible chat client (HttpClient on a
// background thread, SSE through SseParser), a replay client for recorded streams, the
// conversation state (first prompt, then edit-mode patches merged by Merge) and the offline
// sample picker. All events are raised on the dispatcher thread.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading;
using System.Windows.Threading;
using OpenUI.Core;
using OpenUI.Net;

namespace OpenUI.Wpf
{
    public sealed class LlmOptions
    {
        public string BaseUrl = "https://api.openai.com/v1";
        public string Model = "";
        /// <summary>Kept in memory only; sent as the Authorization header and never logged.</summary>
        public string ApiKey = "";
        public double Temperature = -1;
        public int MaxTokens = 0;
        /// <summary>Extra fields merged into the request body last (provider options such as chat_template_kwargs).</summary>
        public OMap ExtraBody;
    }

    /// <summary>Common shape of the two sources of model text.</summary>
    public interface IGenerationSource
    {
        event Action<string> Delta;
        event Action Done;
        event Action<string> Failed;
        void Cancel();
        bool Active { get; }
    }

    public sealed class LlmClient : IGenerationSource
    {
        public event Action<string> Delta;
        public event Action Done;
        public event Action<string> Failed;
        private readonly Dispatcher _ui;
        private int _session;
        private HttpClient _http;
        private volatile bool _active;
        private System.Diagnostics.Stopwatch _clock;
        private readonly object _recLock = new object();
        private readonly List<ReplayChunk> _recording = new List<ReplayChunk>();

        /// <summary>When true every delta is kept in the recording ({t: ms since the request, text}).</summary>
        public bool Record;

        public LlmClient(Dispatcher ui) { _ui = ui; }
        public bool Active { get { return _active; } }

        /// <summary>The recorded deltas of the last request (replayable with ReplayClient).</summary>
        public List<ReplayChunk> Recording()
        {
            lock (_recLock) return new List<ReplayChunk>(_recording);
        }

        /// <summary>Write the recording as [{"t": ms, "text": "..."}] (UTF-8, no BOM, LF).</summary>
        public void SaveRecording(string path)
        {
            List<object> l = new List<object>();
            foreach (ReplayChunk c in Recording()) l.Add(new OMap().Put("t", c.T).Put("text", c.Text));
            File.WriteAllText(path, Json.Stringify(l), new UTF8Encoding(false));
        }

        private void Note(string text)
        {
            if (!Record) return;
            ReplayChunk c = new ReplayChunk();
            c.T = _clock == null ? 0 : (double)_clock.ElapsedMilliseconds;
            c.Text = text;
            lock (_recLock) _recording.Add(c);
        }

        public static string BuildBody(LlmOptions o, List<object> messages)
        {
            OMap b = new OMap();
            b.Set("model", o.Model);
            b.Set("messages", messages);
            b.Set("stream", true);
            if (o.Temperature >= 0) b.Set("temperature", o.Temperature);
            if (o.MaxTokens > 0) b.Set("max_tokens", (double)o.MaxTokens);
            if (o.ExtraBody != null) foreach (KeyValuePair<string, object> kv in o.ExtraBody) b.Set(kv.Key, kv.Value);
            return Json.Stringify(b);
        }

        public static string ChatUrl(string baseUrl) { return baseUrl.TrimEnd('/') + "/chat/completions"; }

        public void Start(LlmOptions o, List<object> messages)
        {
            Cancel();
            int session = Interlocked.Increment(ref _session);
            Uri uri;
            if (!Uri.TryCreate(ChatUrl(o.BaseUrl), UriKind.Absolute, out uri) || (uri.Scheme != "https" && uri.Scheme != "http"))
            {
                Post(session, delegate { Fire(Failed, "Invalid base URL: " + o.BaseUrl); });
                return;
            }
            string body = BuildBody(o, messages);
            string key = o.ApiKey;
            lock (_recLock) _recording.Clear();
            _clock = System.Diagnostics.Stopwatch.StartNew();
            _active = true;
            Thread t = new Thread(delegate() { Run(session, uri, key, body); });
            t.IsBackground = true;
            t.Name = "OpenUI LLM stream";
            t.Start();
        }

        public void Cancel()
        {
            Interlocked.Increment(ref _session);
            _active = false;
            HttpClient h = _http;
            if (h != null) { try { h.CancelPendingRequests(); h.Dispose(); } catch (Exception) { } }
        }

        private void Post(int session, Action a)
        {
            _ui.BeginInvoke(DispatcherPriority.Normal, new Action(delegate { if (session == _session) a(); }));
        }

        private static void Fire(Action<string> h, string s) { if (h != null) h(s); }

        private void Run(int session, Uri uri, string key, string body)
        {
            try
            {
                HttpClient http = new HttpClient();
                http.Timeout = Timeout.InfiniteTimeSpan;
                _http = http;
                HttpRequestMessage req = new HttpRequestMessage(HttpMethod.Post, uri);
                req.Content = new StringContent(body, new UTF8Encoding(false), "application/json");
                req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
                req.Headers.UserAgent.ParseAdd("openui-powershell");
                if (!string.IsNullOrEmpty(key)) req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
                HttpResponseMessage resp = http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead).Result;
                if (!resp.IsSuccessStatusCode)
                {
                    string err = "";
                    try { err = resp.Content.ReadAsStringAsync().Result; } catch (Exception) { }
                    if (err.Length > 300) err = err.Substring(0, 300);
                    string msg = "HTTP " + (int)resp.StatusCode + " " + resp.ReasonPhrase + (err == "" ? "" : ": " + err);
                    if (!string.IsNullOrEmpty(key)) msg = msg.Replace(key, "***");
                    Post(session, delegate { _active = false; Fire(Failed, msg); });
                    return;
                }
                Stream stream = resp.Content.ReadAsStreamAsync().Result;
                SseParser parser = new SseParser();
                byte[] buf = new byte[4096];
                StringBuilder raw = new StringBuilder();
                bool anyEvent = false, finished = false;
                string error = null;
                while (!finished)
                {
                    int n = stream.Read(buf, 0, buf.Length);
                    if (n <= 0) break;
                    if (raw.Length < 1000000) raw.Append(Encoding.UTF8.GetString(buf, 0, n));
                    List<string> events = parser.Feed(buf, 0, n);
                    StringBuilder text = new StringBuilder();
                    foreach (string ev in events)
                    {
                        anyEvent = true;
                        SseEvent se = SseParser.ParseEvent(ev);
                        if (se.Error != "") { error = se.Error; finished = true; break; }
                        if (se.Done) { finished = true; break; }
                        text.Append(se.Text);
                    }
                    if (text.Length > 0) { string t = text.ToString(); Note(t); Post(session, delegate { Fire(Delta, t); }); }
                }
                if (!finished)
                {
                    StringBuilder text = new StringBuilder();
                    foreach (string ev in parser.Finish())
                    {
                        anyEvent = true;
                        SseEvent se = SseParser.ParseEvent(ev);
                        if (se.Error != "") { error = se.Error; break; }
                        text.Append(se.Text);
                    }
                    if (!anyEvent && error == null)
                    {
                        // A plain JSON reply (no event stream).
                        SseEvent se = SseParser.ParseEvent(raw.ToString());
                        if (se.Error != "") error = se.Error; else text.Append(se.Text);
                    }
                    if (text.Length > 0) { string t = text.ToString(); Note(t); Post(session, delegate { Fire(Delta, t); }); }
                }
                if (error != null)
                {
                    string e = !string.IsNullOrEmpty(key) ? error.Replace(key, "***") : error;
                    Post(session, delegate { _active = false; Fire(Failed, e); });
                }
                else Post(session, delegate { _active = false; if (Done != null) Done(); });
            }
            catch (Exception ex)
            {
                Exception inner = ex;
                while (inner.InnerException != null) inner = inner.InnerException;
                string msg = inner.Message;
                if (!string.IsNullOrEmpty(key)) msg = msg.Replace(key, "***");
                Post(session, delegate { _active = false; Fire(Failed, "Request failed: " + msg); });
            }
        }
    }

    public sealed class ReplayChunk
    {
        public double T;
        public string Text = "";
    }

    /// <summary>Plays [{"t":ms,"text":...}] with a DispatcherTimer.</summary>
    public sealed class ReplayClient : IGenerationSource
    {
        public event Action<string> Delta;
        public event Action Done;
        public event Action<string> Failed;
        private readonly Dispatcher _ui;
        private DispatcherTimer _timer;
        private List<ReplayChunk> _chunks = new List<ReplayChunk>();
        private int _next;
        private System.Diagnostics.Stopwatch _sw;
        public double Speed = 1.0;
        public bool Active { get { return _timer != null; } }

        public ReplayClient(Dispatcher ui) { _ui = ui; }

        public static List<ReplayChunk> Load(string path)
        {
            List<object> arr = Json.Parse(File.ReadAllText(path, Encoding.UTF8)) as List<object>;
            if (arr == null) throw new InvalidDataException("Replay file is not a JSON array: " + path);
            List<ReplayChunk> l = new List<ReplayChunk>();
            foreach (object o in arr)
            {
                OMap m = o as OMap;
                if (m == null) continue;
                ReplayChunk c = new ReplayChunk();
                c.T = m.Get("t") is double ? (double)m.Get("t") : 0;
                c.Text = m.Get("text") as string ?? "";
                l.Add(c);
            }
            return l;
        }

        public void Start(List<ReplayChunk> chunks)
        {
            Cancel();
            _chunks = chunks;
            _next = 0;
            _sw = System.Diagnostics.Stopwatch.StartNew();
            _timer = new DispatcherTimer(DispatcherPriority.Normal, _ui);
            _timer.Interval = TimeSpan.FromMilliseconds(15);
            _timer.Tick += OnTick;
            _timer.Start();
        }

        public void Start(string path)
        {
            List<ReplayChunk> c;
            try { c = Load(path); }
            catch (Exception ex) { if (Failed != null) Failed("Cannot read the recorded stream: " + ex.Message); return; }
            Start(c);
        }

        private void OnTick(object sender, EventArgs e)
        {
            double now = _sw.Elapsed.TotalMilliseconds * Math.Max(Speed, 0.01);
            StringBuilder sb = new StringBuilder();
            while (_next < _chunks.Count && _chunks[_next].T <= now) sb.Append(_chunks[_next++].Text);
            if (sb.Length > 0 && Delta != null) Delta(sb.ToString());
            if (_next >= _chunks.Count)
            {
                Stop();
                if (Done != null) Done();
            }
        }

        private void Stop()
        {
            if (_timer != null) { _timer.Stop(); _timer.Tick -= OnTick; _timer = null; }
        }

        public void Cancel() { Stop(); }

        /// <summary>Everything at once (tests and -Offline without animation).</summary>
        public static string Join(List<ReplayChunk> chunks)
        {
            StringBuilder sb = new StringBuilder();
            foreach (ReplayChunk c in chunks) sb.Append(c.Text);
            return sb.ToString();
        }
    }

    /// <summary>Chat state: stored turns, the current program, edit-mode merging (like the Godot dock).</summary>
    public sealed class Conversation
    {
        public readonly Library Lib;
        public List<object> ToolSpecs = new List<object>();
        public List<string> ExtraRules = new List<string>();
        public readonly List<object> Turns = new List<object>();
        public string Source = "";
        private string _base = "", _userStored = "";
        private bool _edit;

        public Conversation(Library lib) { Lib = lib; }

        public bool HasProgram { get { return Source != ""; } }
        public bool IsEdit { get { return _edit; } }

        public string SystemPrompt(bool edit)
        {
            OMap o = new OMap();
            o.Set("tools", ToolSpecs);
            o.Set("editMode", edit);
            List<object> rules = new List<object>();
            foreach (string r in ExtraRules) rules.Add(r);
            if (ToolSpecs.Count > 0) foreach (string r in PromptBuilder.ToolUseRules) rules.Add(r);
            o.Set("additionalRules", rules);
            return PromptBuilder.GenerateFor(Lib, o);
        }

        /// <summary>Start a generation for a stored user turn; returns the messages array.</summary>
        public List<object> Begin(string storedUserTurn)
        {
            _edit = HasProgram;
            _base = Source;
            _userStored = storedUserTurn;
            List<object> turns = new List<object>(Turns);
            turns.Add(new OMap().Put("role", "user").Put("content", storedUserTurn));
            return Messages.Build(SystemPrompt(_edit), turns);
        }

        /// <summary>The program for the output so far. While streaming in edit mode only complete lines are merged.</summary>
        public string ProgramFor(string output, bool complete)
        {
            if (!_edit) return output;
            if (!complete)
            {
                int cut = output.LastIndexOf('\n');
                output = cut < 0 ? "" : output.Substring(0, cut + 1);
            }
            return Merge.Apply(_base, output);
        }

        public string Finish(string output)
        {
            Source = ProgramFor(output, true);
            Turns.Add(new OMap().Put("role", "user").Put("content", _userStored));
            Turns.Add(new OMap().Put("role", "assistant").Put("content", Messages.WrapStored(Source)));
            return Source;
        }

        public void Reset() { Turns.Clear(); Source = ""; }
    }

    public static class OfflineSamples
    {
        /// <summary>Sample name that fits a prompt, or "" (same keyword rules as the Godot dock plus process words).</summary>
        public static string Pick(string prompt, string currentSource)
        {
            string p = (prompt ?? "").ToLowerInvariant();
            if (currentSource != null && currentSource.IndexOf("apply_row", StringComparison.Ordinal) >= 0 && (p.Contains("reset") || p.Contains("undo")))
                return "node_tuning_reset";
            string[][] rules = new string[][]
            {
                new string[] { "process_dashboard", "process", "cpu", "memory", "service", "task manager", "stop " },
                new string[] { "shop", "shop", "store", "buy", "armour", "inventory" },
                new string[] { "dashboard", "dashboard", "metric", "chart", "stats", "revenue" },
                new string[] { "node_tuning", "node", "select", "tune", "tuning", "character", "slider", "property", "panel" },
                new string[] { "showcase", "showcase", "component", "everything", "form", "demo" },
            };
            foreach (string[] rule in rules)
                for (int i = 1; i < rule.Length; i++)
                    if (p.Contains(rule[i])) return rule[0];
            return "";
        }

        /// <summary>Path of samples/NAME.stream.json, or NAME.oui, or null.</summary>
        public static string Find(string dir, string name, out bool isStream)
        {
            isStream = false;
            if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(name)) return null;
            string s = Path.Combine(dir, name + ".stream.json");
            if (File.Exists(s)) { isStream = true; return s; }
            string o = Path.Combine(dir, name + ".oui");
            return File.Exists(o) ? o : null;
        }
    }

    /// <summary>Offline pipeline dashboard: a deterministic program built from a ConvertTo-OpenUI context.</summary>
    public static class AutoDashboard
    {
        private static string Q(object v) { return Json.Stringify(v == null ? "" : Ecma.ToJsString(v)); }

        public static string Build(OMap ctx, string title)
        {
            string name = ctx.Get("name") as string ?? "items";
            List<object> columns = ctx.Get("columns") as List<object> ?? new List<object>();
            List<object> rows = ctx.Get("rows") as List<object> ?? new List<object>();
            double count = ctx.Get("count") is double ? (double)ctx.Get("count") : rows.Count;
            List<string> cols = new List<string>();
            foreach (object c in columns) cols.Add(Convert.ToString(c));
            if (cols.Count > 8) cols.RemoveRange(8, cols.Count - 8);

            Dictionary<string, bool> numeric = new Dictionary<string, bool>();
            foreach (string c in cols)
            {
                bool all = rows.Count > 0;
                foreach (object r in rows) { OMap rm = r as OMap; if (rm == null || !(rm.Get(c) is double)) { all = false; break; } }
                numeric[c] = all;
            }
            string labelCol = null, numCol = null;
            foreach (string c in cols) if (!numeric[c] && labelCol == null) labelCol = c;
            foreach (string c in cols) if (numeric[c] && numCol == null && !c.ToLowerInvariant().EndsWith("id")) numCol = c;

            StringBuilder sb = new StringBuilder();
            List<string> parts = new List<string>();
            parts.Add("head");
            sb.Append("head = Stack([TextContent(" + Q(title ?? ("Pipeline: " + name)) + ", \"large-heavy\"), TagBlock([" + Q(Ecma.NumberToString(count) + " objects") + "], \"sm\")], \"row\", \"m\", \"center\")\n");
            List<string> kpis = new List<string>();
            kpis.Add("Metric(\"Objects\", " + Q(Ecma.NumberToString(count)) + ")");
            if (numCol != null)
            {
                double sum = 0, max = double.MinValue; string maxLabel = "";
                foreach (object r in rows)
                {
                    OMap rm = (OMap)r; double v = (double)rm.Get(numCol); sum += v;
                    if (v > max) { max = v; maxLabel = labelCol == null ? "" : Ecma.ToJsString(rm.Get(labelCol)); }
                }
                kpis.Add("Metric(" + Q("Total " + numCol) + ", " + Q(Ecma.NumberToString(Math.Round(sum, 2))) + ")");
                kpis.Add("Metric(" + Q("Highest " + numCol) + ", " + Q(Ecma.NumberToString(Math.Round(max, 2))) + ", " + Q(maxLabel) + ")");
            }
            sb.Append("kpis = Stack([" + string.Join(", ", kpis.ToArray()) + "], \"row\", \"l\")\n");
            parts.Add("kpis");
            if (labelCol != null && numCol != null)
            {
                List<object> labels = new List<object>(), vals = new List<object>();
                for (int i = 0; i < rows.Count && i < 15; i++)
                {
                    OMap rm = (OMap)rows[i];
                    labels.Add(Ecma.ToJsString(rm.Get(labelCol))); vals.Add(rm.Get(numCol));
                }
                sb.Append("chart = Card([CardHeader(" + Q(numCol + " by " + labelCol) + ", \"First " + labels.Count + " rows\"), BarChart(" + Json.Stringify(labels) + ", [Series(" + Q(numCol) + ", " + Json.Stringify(vals) + ")])])\n");
                parts.Add("chart");
            }
            List<string> colDefs = new List<string>();
            foreach (string c in cols)
            {
                List<object> data = new List<object>();
                foreach (object r in rows) { OMap rm = (OMap)r; data.Add(rm.Get(c) == null ? "" : rm.Get(c)); }
                colDefs.Add("Col(" + Q(c) + ", " + Json.Stringify(data) + (numeric[c] ? ", \"number\"" : "") + ")");
            }
            sb.Append("tbl = Card([Table([" + string.Join(", ", colDefs.ToArray()) + "])])\n");
            parts.Add("tbl");
            return "root = Stack([" + string.Join(", ", parts.ToArray()) + "])\n" + sb.ToString().TrimEnd('\n');
        }
    }
}
