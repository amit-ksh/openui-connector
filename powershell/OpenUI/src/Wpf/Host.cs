// Window host. One dedicated STA thread owns the WPF Dispatcher (the PowerShell console
// thread may be MTA, and must stay free). SurfaceController is the UI-thread-only glue:
// Runtime + WpfReconciler + conversation + transports. OpenUIWindow wraps it in a window
// with a prompt bar and Source / Diagnostics tabs, and exposes a thread-safe handle.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using OpenUI.Core;
using OpenUI.Net;

namespace OpenUI.Wpf
{
    public static class WpfHost
    {
        private static Thread _thread;
        private static Dispatcher _dispatcher;
        private static readonly object Gate = new object();
        public static readonly List<string> UnhandledErrors = new List<string>();

        public static Dispatcher Dispatcher { get { Ensure(); return _dispatcher; } }

        public static void Ensure()
        {
            lock (Gate)
            {
                if (_dispatcher != null) return;
                ManualResetEvent ready = new ManualResetEvent(false);
                _thread = new Thread(delegate()
                {
                    Dispatcher d = Dispatcher.CurrentDispatcher;
                    d.UnhandledException += delegate(object s, DispatcherUnhandledExceptionEventArgs e)
                    {
                        lock (UnhandledErrors) UnhandledErrors.Add(e.Exception.Message);
                        e.Handled = true;
                    };
                    _dispatcher = d;
                    ready.Set();
                    Dispatcher.Run();
                });
                _thread.SetApartmentState(ApartmentState.STA);
                _thread.IsBackground = true;
                _thread.Name = "OpenUI WPF";
                _thread.Start();
                ready.WaitOne();
            }
        }

        public static T Invoke<T>(Func<T> f)
        {
            Dispatcher d = Dispatcher;
            if (d.CheckAccess()) return f();
            return (T)d.Invoke(f);
        }

        public static void Invoke(Action a)
        {
            Dispatcher d = Dispatcher;
            if (d.CheckAccess()) a(); else d.Invoke(a);
        }

        /// <summary>Process pending dispatcher work of the calling thread (like DoEvents).</summary>
        public static void DoEvents(Dispatcher d)
        {
            DispatcherFrame frame = new DispatcherFrame();
            d.BeginInvoke(DispatcherPriority.Background, new Action(delegate { frame.Continue = false; }));
            Dispatcher.PushFrame(frame);
        }

        /// <summary>Pump the calling thread's dispatcher until done() or the timeout. Returns done().</summary>
        public static bool PumpUntil(Dispatcher d, Func<bool> done, int timeoutMs)
        {
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (!done())
            {
                if (sw.ElapsedMilliseconds > timeoutMs) return false;
                DoEvents(d);
                Thread.Sleep(5);
            }
            return true;
        }
    }

    public sealed class SurfaceOptions
    {
        public Library Lib;
        public string Title = "OpenUI";
        public string ThemeName = "Light";
        public ToolBroker Broker;
        public LlmOptions Llm;
        public bool Offline;
        public string SamplesDir = "";
        public string Source = "";
        public string StreamPath = "";
        public string Prompt = "";
        public double ReplaySpeed = 1.0;
        /// <summary>Context from ConvertTo-OpenUI ({name, columns, rows...}) and its JSON.</summary>
        public OMap Context;
        public string ContextJson = "";
        public bool Offscreen;
        public bool FollowUps = true;
        /// <summary>When set, each finished live generation writes its stream here (replayable).</summary>
        public string RecordPath = "";
    }

    /// <summary>UI-thread glue between the runtime, the reconciler, the conversation and the transports.</summary>
    public sealed class SurfaceController
    {
        public readonly Runtime Rt;
        public readonly WpfReconciler Rec;
        public readonly Conversation Conv;
        public readonly SurfaceOptions Options;
        public readonly List<OMap> HostEvents = new List<OMap>();
        public string Source = "";
        public string Status = "Ready";
        public bool Busy { get; private set; }
        public event Action Changed;
        public event Action<OMap> HostEventRaised;
        public readonly Panel Host;
        private readonly Dispatcher _ui;
        private readonly DispatcherTimer _tick;
        private LlmClient _llm;
        public LlmClient Llm { get { return _llm; } }
        private ReplayClient _replay;
        private IGenerationSource _active;
        private readonly StringBuilder _output = new StringBuilder();
        private bool _started;

        public SurfaceController(SurfaceOptions o, Panel host, Theme theme)
        {
            Options = o;
            Host = host;
            _ui = host.Dispatcher;
            Rt = new Runtime(o.Lib);
            Rec = new WpfReconciler(theme);
            Conv = new Conversation(o.Lib);
            if (o.Broker != null)
            {
                o.Broker.Ui = _ui;
                Rt.Tools = o.Broker.Build();
                Conv.ToolSpecs = o.Broker.Specs();
            }
            Conv.ExtraRules.Add("The UI is a native Windows (WPF) window opened from PowerShell. Use the data and tools you are given; never invent tool names. Image src must be an absolute local file path (URLs are not loaded). Prefer Metric, Table and charts for data and Forms bound to $variables for input.");
            Rt.HostEvent += OnHostEvent;
            Rt.TreeChanged += delegate { RaiseChanged(); };
            Rec.Reconciled += delegate { RaiseChanged(); };
            Rec.Bind(Rt, host);
            _tick = new DispatcherTimer(DispatcherPriority.Background, _ui);
            _tick.Interval = TimeSpan.FromMilliseconds(100);
            _tick.Tick += delegate { Rt.Tick(0.1); };
            _tick.Start();
            _llm = new LlmClient(_ui);
            _llm.Record = true;  // deltas are small; the window can save them any time
            _replay = new ReplayClient(_ui);
            _replay.Speed = o.ReplaySpeed;
        }

        private void RaiseChanged() { Action h = Changed; if (h != null) h(); }

        private void SetStatus(string s) { Status = s; RaiseChanged(); }

        public void Dispose()
        {
            _tick.Stop();
            Stop();
            Rec.Unbind();
            Rt.Dispose();
        }

        /// <summary>Run what the options ask for: a static source, a recorded stream or a prompt.</summary>
        public void Start()
        {
            if (_started) return;
            _started = true;
            if (Options.Source != "") ShowSource(Options.Source);
            else if (Options.StreamPath != "") PlayStream(Options.StreamPath, Options.Prompt != "" ? Options.Prompt : "(recorded stream)");
            else if (Options.Prompt != "") Send(Options.Prompt);
            else if (Options.Context != null && Options.Offline) ShowSource(AutoDashboard.Build(Options.Context, null));
        }

        /// <summary>Show a complete program (no streaming).</summary>
        public void ShowSource(string text)
        {
            Stop();
            Source = text;
            Rt.SetSource(text, false);
            Conv.Source = text;
            SetStatus("Shown " + text.Split('\n').Length + " lines");
        }

        public void PlayStream(string path, string promptText)
        {
            BeginRun(promptText);
            _active = _replay;
            WireActive();
            SetStatus("Replaying " + Path.GetFileName(path));
            _replay.Start(path);
        }

        public void Send(string prompt)
        {
            prompt = (prompt ?? "").Trim();
            if (prompt == "") return;
            string user = prompt;
            if (Options.ContextJson != "" && !Conv.HasProgram)
                user += "\n\nData from the PowerShell pipeline (JSON). Show this real data; do not invent rows:\n" + Options.ContextJson;
            SendStored(user, prompt);
        }

        private void SendStored(string stored, string display)
        {
            bool online = !Options.Offline && Options.Llm != null && Options.Llm.Model != "";
            if (!online)
            {
                OfflineSend(display);
                return;
            }
            List<object> messages = BeginRun(stored);
            _active = _llm;
            WireActive();
            SetStatus("Generating...");
            _llm.Start(Options.Llm, messages);
        }

        private void OfflineSend(string prompt)
        {
            if (Options.Context != null && !Conv.HasProgram)
            {
                ShowSource(AutoDashboard.Build(Options.Context, null));
                SetStatus("Offline: built a dashboard from the piped objects");
                return;
            }
            string name = OfflineSamples.Pick(prompt, Source);
            bool isStream;
            string path = OfflineSamples.Find(Options.SamplesDir, name == "" ? "showcase" : name, out isStream);
            if (path == null) { SetStatus("Offline: no sample found for that prompt"); return; }
            if (isStream) PlayStream(path, prompt);
            else ShowSource(File.ReadAllText(path, Encoding.UTF8));
            if (name == "") SetStatus("Offline: no sample matches; showing showcase");
        }

        private List<object> BeginRun(string stored)
        {
            Stop();
            List<object> messages = Conv.Begin(stored);
            _output.Length = 0;
            Busy = true;
            _fresh = true;
            return messages;
        }

        private bool _fresh;
        private IGenerationSource _wired;

        private void WireActive()
        {
            if (_wired == _active) return;
            if (_wired != null) { _wired.Delta -= OnDelta; _wired.Done -= OnDone; _wired.Failed -= OnFailed; }
            _wired = _active;
            _wired.Delta += OnDelta; _wired.Done += OnDone; _wired.Failed += OnFailed;
        }

        private void OnDelta(string text)
        {
            if (_fresh)
            {
                _fresh = false;
                if (!Conv.IsEdit) Rt.SetSource("", true);
            }
            _output.Append(text);
            Source = Conv.ProgramFor(_output.ToString(), false);
            if (Conv.IsEdit) Rt.SetSource(Source, true);
            else Rt.PushChunk(text, false);
            RaiseChanged();
        }

        private void OnDone()
        {
            string full = _output.ToString();
            if (_fresh && !Conv.IsEdit) Rt.SetSource("", true);
            _fresh = false;
            if (_active == _llm && Options.RecordPath != "")
            {
                try { _llm.SaveRecording(Options.RecordPath); }
                catch (Exception ex) { SetStatus("Could not save the recording: " + ex.Message); }
            }
            Source = Conv.Finish(full);
            if (Conv.IsEdit) Rt.SetSource(Source, false);
            else Rt.PushChunk("", true);
            Busy = false;
            SetStatus("Done");
        }

        private void OnFailed(string msg)
        {
            Busy = false;
            if (!_fresh) Rt.PushChunk("", true);
            SetStatus("Failed: " + msg);
        }

        public void Stop()
        {
            if (_llm != null && _llm.Active) _llm.Cancel();
            if (_replay != null && _replay.Active) _replay.Cancel();
            if (Busy)
            {
                Busy = false;
                if (!_fresh) { Rt.PushChunk("", true); SetStatus("Stopped"); }
                else SetStatus("Stopped");
            }
        }

        private void OnHostEvent(OMap e)
        {
            HostEvents.Add(e);
            Action<OMap> h = HostEventRaised;
            if (h != null) h(e);
            string type = e.Get("type") as string;
            string msg = e.Get("humanFriendlyMessage") as string ?? "";
            if (type == "continue_conversation" && Options.FollowUps && !Busy)
            {
                OMap prms = e.Get("params") as OMap;
                object ctx = prms == null ? null : prms.Get("context");
                string stored = Messages.WrapUserAction(msg, e.Get("formState") as OMap, ctx);
                bool online = !Options.Offline && Options.Llm != null && Options.Llm.Model != "";
                if (online) SendStored(stored, msg);
                else SetStatus("Event: " + msg + " (offline: no model to answer)");
            }
            else SetStatus("Event: " + type + (msg == "" ? "" : " - " + msg));
        }

        /// <summary>Runtime and component errors plus faults, one per line.</summary>
        public List<string> DiagnosticLines()
        {
            List<string> l = new List<string>();
            foreach (OMap e in Rt.GetErrors(Rec.LastErrors))
            {
                l.Add("[" + (e.Get("source") ?? "?") + "] " + (e.Get("statementId") == null ? "" : e.Get("statementId") + ": ") + (e.Get("message") ?? e.Get("code") ?? ""));
            }
            foreach (string f in Rec.Ctx.Faults) l.Add("[render] " + f);
            return l;
        }
    }

    /// <summary>The window. Create it on the WPF thread through Open (thread-safe handle).</summary>
    public sealed class OpenUIWindow
    {
        public readonly SurfaceController Controller;
        public readonly Window Win;
        private readonly TextBox _prompt, _sourceBox, _diagBox;
        private readonly TabItem _diagTab;
        private readonly TextBlock _status;
        private readonly System.Windows.Shapes.Ellipse _dot;
        private readonly Theme _theme;
        private readonly Button _send, _stop;
        private readonly ManualResetEvent _closed = new ManualResetEvent(false);
        private bool _open = true;
        private string _finalSource = "", _finalState = "{}", _finalEvents = "[]";
        private string[] _finalDiag = new string[0];

        public static OpenUIWindow Open(SurfaceOptions o)
        {
            return WpfHost.Invoke<OpenUIWindow>(delegate { return new OpenUIWindow(o); });
        }

        private OpenUIWindow(SurfaceOptions o)
        {
            Theme theme = Theme.Create(o.ThemeName);
            Win = new Window();
            Win.Title = o.Title;
            Win.Width = 980; Win.Height = 720;
            Win.Background = theme.Window; Win.FontFamily = theme.FontText; Win.FontSize = 14;
            Win.Resources.MergedDictionaries.Add(theme.ChromeResources);
            System.Windows.Documents.TextElement.SetForeground(Win, theme.Text);
            if (o.Offscreen) { Win.WindowStartupLocation = WindowStartupLocation.Manual; Win.Left = -20000; Win.Top = -20000; Win.ShowActivated = false; Win.ShowInTaskbar = false; }
            else Win.WindowStartupLocation = WindowStartupLocation.CenterScreen;

            DockPanel root = new DockPanel();
            Grid bar = new Grid();
            bar.Margin = new Thickness(24, 16, 24, 12);
            bar.ColumnDefinitions.Add(new ColumnDefinition());
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            HintTextBox pt = new HintTextBox();
            theme.StyleInput(pt, true);
            pt.Placeholder = o.Offline ? "Offline: describe what you want (picks a recorded sample)" : "Describe the UI you want, or ask for a change";
            pt.HintBrush = theme.TextTertiary; pt.FontSize = 14; pt.Padding = new Thickness(16, 8, 16, 8);
            _prompt = pt;
            if (o.Prompt != "") pt.Text = o.Prompt;   // show the prompt that was given
            _send = new Button(); _send.Content = "Send"; theme.StyleButton(_send, "primary", false, true); _send.Margin = new Thickness(8, 0, 0, 0);
            _stop = new Button(); _stop.Content = "Stop"; theme.StyleButton(_stop, "secondary", false, true); _stop.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(_send, 1); Grid.SetColumn(_stop, 2);
            bar.Children.Add(pt); bar.Children.Add(_send); bar.Children.Add(_stop);
            DockPanel.SetDock(bar, Dock.Top);
            root.Children.Add(bar);

            _status = theme.Label("Ready", 12, false, theme.TextTertiary);
            _status.VerticalAlignment = VerticalAlignment.Center;
            _dot = new System.Windows.Shapes.Ellipse(); _dot.Width = 8; _dot.Height = 8; _dot.Margin = new Thickness(0, 0, 8, 0); _dot.Fill = theme.TextTertiary;
            _theme = theme;
            StackPanel statusRow = new StackPanel(); statusRow.Orientation = Orientation.Horizontal;
            statusRow.Children.Add(_dot); statusRow.Children.Add(_status);
            Border statusBar = new Border(); statusBar.Child = statusRow; statusBar.Padding = new Thickness(24, 8, 24, 8);
            statusBar.Background = theme.Surface; statusBar.BorderBrush = theme.Line; statusBar.BorderThickness = new Thickness(0, 1, 0, 0);
            DockPanel.SetDock(statusBar, Dock.Bottom);
            root.Children.Add(statusBar);

            TabControl tabs = new TabControl();
            tabs.Margin = new Thickness(24, 0, 24, 0);
            tabs.Background = theme.Window; tabs.BorderBrush = theme.Line; tabs.Foreground = theme.Text;
            tabs.Style = (Style)theme.ChromeResources["OuiTabControl"];
            tabs.ItemContainerStyle = (Style)theme.ChromeResources["OuiTabItem"];
            StackPanel surface = new StackPanel();
            surface.Margin = new Thickness(0, 0, 8, 24);
            ScrollViewer sv = new ScrollViewer();
            sv.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            sv.Content = surface;
            TabItem uiTab = new TabItem(); uiTab.Header = "UI"; uiTab.Content = sv;
            _sourceBox = MakeReadOnly(theme);
            TabItem srcTab = new TabItem(); srcTab.Header = "Source"; srcTab.Content = _sourceBox;
            _diagBox = MakeReadOnly(theme);
            _diagTab = new TabItem(); _diagTab.Header = "Diagnostics"; _diagTab.Content = _diagBox;
            tabs.Items.Add(uiTab); tabs.Items.Add(srcTab); tabs.Items.Add(_diagTab);
            root.Children.Add(tabs);
            Win.Content = root;

            Controller = new SurfaceController(o, surface, theme);
            Controller.Rec.Ctx.Owner = Win;
            Controller.Rec.Ctx.Offscreen = o.Offscreen;
            if (o.Broker != null) { o.Broker.Owner = Win; o.Broker.Theme = theme; }
            Controller.Changed += Refresh;
            _send.Click += delegate { SendPrompt(); };
            _stop.Click += delegate { Controller.Stop(); };
            pt.KeyDown += delegate(object s, System.Windows.Input.KeyEventArgs e)
            {
                if (e.Key == System.Windows.Input.Key.Enter) { SendPrompt(); e.Handled = true; }
            };
            Win.Closing += delegate { CaptureFinal(); };
            Win.Closed += delegate
            {
                _open = false;
                try { Controller.Dispose(); } catch (Exception) { }
                _closed.Set();
            };
            Win.Show();
            Refresh();
            Controller.Start();
        }

        private string LiveStateJson() { return Json.Stringify(Controller.Rt.Store.Snapshot()); }

        private string LiveEventsJson()
        {
            List<object> l = new List<object>();
            foreach (OMap e in Controller.HostEvents) l.Add(e);
            return Json.Stringify(l);
        }

        private void CaptureFinal()
        {
            try
            {
                _finalSource = Controller.Source;
                _finalState = LiveStateJson();
                _finalEvents = LiveEventsJson();
                _finalDiag = Controller.DiagnosticLines().ToArray();
            }
            catch (Exception) { }
        }

        private static TextBox MakeReadOnly(Theme theme)
        {
            TextBox tb = new TextBox();
            tb.IsReadOnly = true; tb.AcceptsReturn = true;
            tb.FontFamily = theme.FontMono; tb.FontSize = 13;
            tb.Background = theme.Surface; tb.Foreground = theme.Text; tb.BorderThickness = new Thickness(0);
            tb.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            tb.HorizontalScrollBarVisibility = ScrollBarVisibility.Auto;
            tb.Padding = new Thickness(10);
            return tb;
        }

        private void SendPrompt()
        {
            string t = _prompt.Text;
            if (t.Trim() == "") return;
            Controller.Send(t);
            _prompt.Clear();
        }

        private void Refresh()
        {
            if (!_open) return;
            if (_sourceBox.Text != Controller.Source) _sourceBox.Text = Controller.Source;
            List<string> lines = Controller.DiagnosticLines();
            StringBuilder sb = new StringBuilder();
            foreach (string l in lines) sb.AppendLine(l);
            if (Controller.HostEvents.Count > 0)
            {
                sb.AppendLine("-- host events --");
                foreach (OMap e in Controller.HostEvents) sb.AppendLine(Json.Stringify(e));
            }
            if (sb.ToString() != _diagBox.Text) _diagBox.Text = sb.ToString();
            _diagTab.Header = lines.Count == 0 ? "Diagnostics" : "Diagnostics (" + lines.Count + ")";
            _status.Text = Controller.Status;
            string st = Controller.Status;
            _dot.Fill = st.StartsWith("Failed") ? _theme.Danger : st == "Done" ? _theme.Success : (st.StartsWith("Generating") || st.StartsWith("Replaying") || st.StartsWith("Offline")) ? _theme.Accent : _theme.TextTertiary;
            _stop.IsEnabled = Controller.Busy;
        }

        // ---- thread-safe handle API ---------------------------------------------------

        public bool IsOpen { get { return _open; } }
        public string Title { get { return WpfHost.Invoke<string>(delegate { return Win.Title; }); } }
        public string Source { get { return _open ? WpfHost.Invoke<string>(delegate { return Controller.Source; }) : _finalSource; } }
        public string PromptText { get { return WpfHost.Invoke<string>(delegate { return _prompt.Text; }); } }
        public string Status { get { return WpfHost.Invoke<string>(delegate { return Controller.Status; }); } }
        public bool IsBusy { get { return _open && WpfHost.Invoke<bool>(delegate { return Controller.Busy; }); } }

        /// <summary>The text of every TextBlock and button in the UI tab, one per line (tests and screen-reader-like checks).</summary>
        public string TextDump()
        {
            return WpfHost.Invoke<string>(delegate
            {
                StringBuilder sb = new StringBuilder();
                Dump(Controller.Host, sb);
                return sb.ToString();
            });
        }

        private static void Dump(DependencyObject d, StringBuilder sb)
        {
            TextBlock tb = d as TextBlock;
            if (tb != null && tb.Text != "") sb.AppendLine(tb.Text);
            ContentControl cc = d as ContentControl;
            if (cc != null && cc.Content is string) sb.AppendLine((string)cc.Content);
            foreach (object c in LogicalTreeHelper.GetChildren(d))
            {
                DependencyObject cd = c as DependencyObject;
                if (cd != null) Dump(cd, sb);
            }
        }

        /// <summary>Click the first enabled button with this label, as the user would. False when there is none.</summary>
        public bool Press(string label)
        {
            return WpfHost.Invoke<bool>(delegate
            {
                System.Windows.Controls.Primitives.ButtonBase b = FindButton(Controller.Host, label);
                if (b == null || !b.IsEnabled) return false;
                b.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
                return true;
            });
        }

        private static System.Windows.Controls.Primitives.ButtonBase FindButton(DependencyObject d, string label)
        {
            System.Windows.Controls.Primitives.ButtonBase bb = d as System.Windows.Controls.Primitives.ButtonBase;
            if (bb != null && (bb.Content as string) == label) return bb;
            foreach (object c in LogicalTreeHelper.GetChildren(d))
            {
                DependencyObject cd = c as DependencyObject;
                if (cd == null) continue;
                System.Windows.Controls.Primitives.ButtonBase r = FindButton(cd, label);
                if (r != null) return r;
            }
            return null;
        }

        public void SetSource(string text) { WpfHost.Invoke(delegate { Controller.ShowSource(text); }); }
        public void Send(string prompt) { WpfHost.Invoke(delegate { Controller.Send(prompt); }); }
        public void Stop() { WpfHost.Invoke(delegate { Controller.Stop(); }); }
        public void Close() { if (_open) WpfHost.Invoke(delegate { Win.Close(); }); }
        public bool WaitForClose(int timeoutMs) { return _closed.WaitOne(timeoutMs); }

        /// <summary>Wait until the current generation (if any) has finished and the UI has reconciled.</summary>
        public bool WaitIdle(int timeoutMs)
        {
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (sw.ElapsedMilliseconds < timeoutMs)
            {
                if (!_open) return true;
                if (!IsBusy)
                {
                    WpfHost.Invoke(delegate { Controller.Rec.Flush(); });
                    return true;
                }
                Thread.Sleep(20);
            }
            return false;
        }

        /// <summary>Store snapshot as JSON ({"$var": value, "form": {...}}).</summary>
        public string StateJson { get { return _open ? WpfHost.Invoke<string>(delegate { return LiveStateJson(); }) : _finalState; } }
        public string HostEventsJson { get { return _open ? WpfHost.Invoke<string>(delegate { return LiveEventsJson(); }) : _finalEvents; } }
        public string[] Diagnostics { get { return _open ? WpfHost.Invoke<string[]>(delegate { return Controller.DiagnosticLines().ToArray(); }) : _finalDiag; } }
        /// <summary>Reconcile passes so far (the reconciler runs at most once per frame).</summary>
        public int ReconcileCount { get { return WpfHost.Invoke<int>(delegate { return Controller.Rec.ReconcileCount; }); } }
        /// <summary>Deltas of the last live generation: count and the time of the first one (ms after the request).</summary>
        public int RecordedChunks { get { return WpfHost.Invoke<int>(delegate { return Controller.Llm.Recording().Count; }); } }
        public double FirstChunkMs
        {
            get
            {
                List<ReplayChunk> r = WpfHost.Invoke<List<ReplayChunk>>(delegate { return Controller.Llm.Recording(); });
                return r.Count == 0 ? -1 : r[0].T;
            }
        }
        /// <summary>Write the last live generation as a replayable stream file (needs -Record or SurfaceOptions.RecordPath).</summary>
        public void SaveRecording(string path) { WpfHost.Invoke(delegate { Controller.Llm.SaveRecording(path); }); }
        private WeakReference _marked;

        /// <summary>Remember the first rendered component (preferably a Card) to check later that streaming did not replace it.</summary>
        public bool MarkFirstControl()
        {
            return WpfHost.Invoke<bool>(delegate
            {
                FrameworkElement first = FindMeta(Controller.Host, "Card") ?? FindMeta(Controller.Host, null);
                _marked = first == null ? null : new WeakReference(first);
                return first != null;
            });
        }

        /// <summary>True when the control from MarkFirstControl is still part of the UI (node identity across reconciles).</summary>
        public bool FirstControlKept()
        {
            return WpfHost.Invoke<bool>(delegate
            {
                object o = _marked == null ? null : _marked.Target;
                return o != null && Contains(Controller.Host, o);
            });
        }

        private static FrameworkElement FindMeta(DependencyObject d, string typeName)
        {
            foreach (object c in LogicalTreeHelper.GetChildren(d))
            {
                FrameworkElement fe = c as FrameworkElement;
                if (fe != null)
                {
                    Meta m = fe.Tag as Meta;
                    if (m != null && (typeName == null || m.TypeName == typeName)) return fe;
                    FrameworkElement r = FindMeta(fe, typeName);
                    if (r != null) return r;
                }
            }
            return null;
        }

        private static bool Contains(DependencyObject d, object target)
        {
            foreach (object c in LogicalTreeHelper.GetChildren(d))
            {
                if (ReferenceEquals(c, target)) return true;
                DependencyObject cd = c as DependencyObject;
                if (cd != null && Contains(cd, target)) return true;
            }
            return false;
        }

        /// <summary>Tool calls so far, one line each: "name args outcome" (outcome: ok or denied).</summary>
        public string[] ToolLog
        {
            get
            {
                ToolBroker b = Controller.Options.Broker;
                List<string> l = new List<string>();
                if (b == null) return l.ToArray();
                lock (b.Log) foreach (ToolLogEntry e in b.Log) l.Add(e.Name + " " + e.ArgsJson + " " + e.Outcome);
                return l.ToArray();
            }
        }
        public int HostEventCount { get { return _open ? WpfHost.Invoke<int>(delegate { return Controller.HostEvents.Count; }) : 0; } }
    }
}
