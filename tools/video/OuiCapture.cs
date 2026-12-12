// Demo-only frame grabber for the PowerShell entry's video. Not part of the module.
// It runs on the WPF window's own dispatcher (a DispatcherTimer, ~30 fps), renders the window (and, while it is
// open, the confirm dialog) with RenderTargetBitmap, and writes a PNG only when the picture changed, with a
// wall-clock timestamp per frame (frames.csv: ms,file). The module's behaviour is untouched.
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

public sealed class OuiCapture
{
    private readonly Window _main;
    private readonly Dispatcher _d;
    private readonly string _dir;
    private readonly int _w, _h;
    private readonly Stopwatch _sw = Stopwatch.StartNew();
    private DispatcherTimer _timer;
    private byte[] _last, _spare;
    private int _n;
    private readonly List<string> _index = new List<string>();
    private readonly BlockingCollection<KeyValuePair<string, BitmapSource>> _q = new BlockingCollection<KeyValuePair<string, BitmapSource>>(64);
    private readonly List<Thread> _workers = new List<Thread>();
    private Point? _marker;
    private bool _follow;
    public int Ticks;
    public long MaxTickMs, TotalTickMs, RenderMs, CopyMs;

    public OuiCapture(Window main, string dir, int pixelWidth, int pixelHeight)
    {
        _main = main; _d = main.Dispatcher; _dir = dir; _w = pixelWidth; _h = pixelHeight;
        Directory.CreateDirectory(dir);
        for (int i = 0; i < 2; i++)
        {
            Thread t = new Thread(delegate()
            {
                foreach (KeyValuePair<string, BitmapSource> kv in _q.GetConsumingEnumerable())
                {
                    PngBitmapEncoder enc = new PngBitmapEncoder();
                    enc.Frames.Add(BitmapFrame.Create(kv.Value));
                    using (FileStream fs = File.Create(kv.Key)) enc.Save(fs);
                }
            });
            t.IsBackground = true; t.Start(); _workers.Add(t);
        }
    }

    // Make the main window's client area exactly clientW x clientH DIPs.
    private FrameworkElement Client { get { return (FrameworkElement)_main.Content; } }

    public void SizeClient(double clientW, double clientH)
    {
        _d.Invoke(new Action(delegate
        {
            _main.SizeToContent = SizeToContent.Manual;
            _main.Width = clientW + 40; _main.Height = clientH + 80;
            for (int i = 0; i < 4; i++)
            {
                _main.UpdateLayout();
                _main.Width -= Client.ActualWidth - clientW; _main.Height -= Client.ActualHeight - clientH;
            }
            _main.UpdateLayout();
        }));
    }

    public void Start()
    {
        _d.Invoke(new Action(delegate
        {
            _timer = new DispatcherTimer(DispatcherPriority.Render, _d);
            _timer.Interval = TimeSpan.FromMilliseconds(5);
            _timer.Tick += delegate { Tick(); };
            _timer.Start();
        }));
    }

    public long ElapsedMs { get { return _sw.ElapsedMilliseconds; } }

    private static Window FindDialog(Window main)
    {
        foreach (PresentationSource s in PresentationSource.CurrentSources)
        {
            Window w = s.RootVisual as Window;
            if (w != null && !ReferenceEquals(w, main) && w.IsVisible) return w;
        }
        return null;
    }

    private void Tick()
    {
        long t0 = _sw.ElapsedMilliseconds;
        try
        {
            if (_follow) ScrollMain(double.MaxValue);
            double sw = _w / Client.ActualWidth;
            Window dlg = FindDialog(_main);
            Visual toRender;
            double dpi = 96.0 * sw;
            if (dlg == null && !_marker.HasValue) toRender = _main;   // fast path: the window itself
            else
            {
                DrawingVisual dv = new DrawingVisual();
                using (DrawingContext dc = dv.RenderOpen())
                {
                    dc.DrawRectangle(new VisualBrush(_main), null, new Rect(0, 0, _w, _h));
                    if (dlg != null)
                    {
                        // the dialog is its own window: render it separately and place it centered over the main window
                        FrameworkElement dcl = (FrameworkElement)dlg.Content;
                        int dw = (int)Math.Ceiling(dcl.ActualWidth * sw), dh = (int)Math.Ceiling(dcl.ActualHeight * sw);
                        if (dw > 0 && dh > 0)
                        {
                            DrawingVisual dd = new DrawingVisual();
                            using (DrawingContext ddc = dd.RenderOpen())
                            {
                                ddc.DrawRectangle(dlg.Background, null, new Rect(0, 0, dcl.ActualWidth, dcl.ActualHeight));
                                VisualBrush vb = new VisualBrush(dcl); vb.ViewboxUnits = BrushMappingMode.Absolute; vb.Viewbox = new Rect(0, 0, dcl.ActualWidth, dcl.ActualHeight); vb.Stretch = Stretch.Fill;
                                ddc.DrawRectangle(vb, null, new Rect(0, 0, dcl.ActualWidth, dcl.ActualHeight));
                            }
                            RenderTargetBitmap drt = new RenderTargetBitmap(dw, dh, 96.0 * sw, 96.0 * sw, PixelFormats.Pbgra32);
                            drt.Render(dd);
                            Rect r = new Rect((_w - dw) / 2.0, (_h - dh) / 2.0, dw, dh);
                            dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(110, 0, 0, 0)), null, new Rect(0, 0, _w, _h));
                            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(47, 210, 155)), null, new Rect(r.X - 2, r.Y - 2, r.Width + 4, r.Height + 4));
                            dc.DrawImage(drt, r);
                        }
                    }
                    if (_marker.HasValue)
                    {
                        Point p = new Point(_marker.Value.X * sw, _marker.Value.Y * sw);
                        dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(70, 47, 210, 155)), new Pen(new SolidColorBrush(Color.FromRgb(47, 210, 155)), 4), p, 26, 26);
                    }
                }
                toRender = dv; dpi = 96.0;
            }
            RenderTargetBitmap rtb = new RenderTargetBitmap(_w, _h, dpi, dpi, PixelFormats.Pbgra32);
            long r0 = _sw.ElapsedMilliseconds;
            rtb.Render(toRender);
            long r1 = _sw.ElapsedMilliseconds; RenderMs += r1 - r0;
            int stride = _w * 4;
            byte[] buf = _spare != null ? _spare : new byte[stride * _h];
            _spare = null;
            rtb.CopyPixels(buf, stride, 0);
            CopyMs += _sw.ElapsedMilliseconds - r1;
            Ticks++;
            if (_last == null || Differs(buf, _last))
            {
                _spare = _last;
                _last = buf;
                string name = (++_n).ToString("00000") + ".png";
                rtb.Freeze();
                _index.Add(t0 + "," + name);
                _q.Add(new KeyValuePair<string, BitmapSource>(Path.Combine(_dir, name), rtb));
            }
            else _spare = buf;
        }
        catch (Exception e) { _index.Add("# error " + e.Message.Replace('\n', ' ')); }
        long dt = _sw.ElapsedMilliseconds - t0;
        if (dt > MaxTickMs) MaxTickMs = dt;
        TotalTickMs += dt;
    }

    private static bool Differs(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return true;
        for (int i = 0; i + 8 <= a.Length; i += 8)
            if (BitConverter.ToUInt64(a, i) != BitConverter.ToUInt64(b, i)) return true;
        return false;
    }

    // Stop and flush; frames.csv has "ms,file" rows plus a final "end,ms" row.
    public int Stop()
    {
        long end = _sw.ElapsedMilliseconds;
        _d.Invoke(new Action(delegate { if (_timer != null) _timer.Stop(); }));
        _q.CompleteAdding();
        foreach (Thread t in _workers) t.Join();
        StringBuilder sb = new StringBuilder();
        foreach (string l in _index) sb.Append(l).Append('\n');
        sb.Append("end,").Append(end).Append('\n');
        File.WriteAllText(Path.Combine(_dir, "frames.csv"), sb.ToString());
        return _n;
    }

    // ---- automation helpers (all run on the window's dispatcher) -------------------------

    public void SetFollow(bool on) { _follow = on; }
    public void ClearMarker() { _d.Invoke(new Action(delegate { _marker = null; })); }

    private ScrollViewer MainScroller()
    {
        // the generated UI's scroller is the largest one in the window
        List<ScrollViewer> all = new List<ScrollViewer>();
        FindVisual<ScrollViewer>(_main, delegate(ScrollViewer x) { all.Add(x); return false; });
        ScrollViewer best = null;
        foreach (ScrollViewer x in all) if (best == null || x.ViewportHeight > best.ViewportHeight) best = x;
        return best;
    }

    public string DescribeScrollers()
    {
        return (string)_d.Invoke(new Func<string>(delegate
        {
            StringBuilder sb = new StringBuilder();
            FindVisual<ScrollViewer>(_main, delegate(ScrollViewer x) { sb.Append("vh=" + x.ViewportHeight + " sh=" + x.ScrollableHeight + " eh=" + x.ExtentHeight + "; "); return false; });
            return sb.ToString();
        }));
    }

    public void ScrollMain(double offset)
    {
        ScrollViewer sv = MainScroller();
        if (sv != null) sv.ScrollToVerticalOffset(offset);
    }

    public double ScrollMax() { return (double)_d.Invoke(new Func<double>(delegate { ScrollViewer sv = MainScroller(); return sv == null ? 0 : sv.ScrollableHeight; })); }
    public double ScrollPos() { return (double)_d.Invoke(new Func<double>(delegate { ScrollViewer sv = MainScroller(); return sv == null ? 0 : sv.VerticalOffset; })); }
    public void ScrollTo(double offset) { _d.Invoke(new Action(delegate { ScrollMain(offset); })); }

    private static T FindVisual<T>(DependencyObject root, Func<T, bool> pred) where T : DependencyObject
    {
        int n = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < n; i++)
        {
            DependencyObject c = VisualTreeHelper.GetChild(root, i);
            T t = c as T;
            if (t != null && pred(t)) return t;
            T r = FindVisual<T>(c, pred);
            if (r != null) return r;
        }
        return null;
    }

    // Center of the enabled button with this label, in main-window DIPs (null if absent).
    public Point? ButtonCenter(string label)
    {
        return (Point?)_d.Invoke(new Func<Point?>(delegate
        {
            ButtonBase b = FindVisual<ButtonBase>(_main, delegate(ButtonBase x) { return (x.Content as string) == label && x.IsVisible; });
            if (b == null) return null;
            b.BringIntoView();
            _main.UpdateLayout();
            return b.TranslatePoint(new Point(b.ActualWidth / 2, b.ActualHeight / 2), _main.Content as UIElement);
        }));
    }

    // Show the click marker on a button of the main window (an annotation drawn on the captured frame).
    public bool MarkButton(string label)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            ButtonBase b = FindVisual<ButtonBase>(_main, delegate(ButtonBase x) { return (x.Content as string) == label && x.IsVisible; });
            if (b == null) return false;
            b.BringIntoView();
            _main.UpdateLayout();
            _marker = b.TranslatePoint(new Point(b.ActualWidth / 2, b.ActualHeight / 2), (UIElement)VisualTreeHelper.GetChild(_main, 0));
            return true;
        }));
    }

    public bool MarkDialogButton(string label)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            Window dlg = FindDialog(_main);
            if (dlg == null) return false;
            ButtonBase b = FindVisual<ButtonBase>(dlg, delegate(ButtonBase x) { return (x.Content as string) == label; });
            if (b == null) return false;
            FrameworkElement dcl = (FrameworkElement)dlg.Content;
            Point inDlg = b.TranslatePoint(new Point(b.ActualWidth / 2, b.ActualHeight / 2), dcl);
            _marker = new Point((Client.ActualWidth - dcl.ActualWidth) / 2 + inDlg.X, (Client.ActualHeight - dcl.ActualHeight) / 2 + inDlg.Y);
            return true;
        }));
    }

    public bool DialogOpen() { return (bool)_d.Invoke(new Func<bool>(delegate { return FindDialog(_main) != null; })); }

    public string DialogText()
    {
        return (string)_d.Invoke(new Func<string>(delegate
        {
            Window dlg = FindDialog(_main);
            if (dlg == null) return "";
            StringBuilder sb = new StringBuilder();
            CollectText(dlg, sb);
            return sb.ToString();
        }));
    }

    private static void CollectText(DependencyObject d, StringBuilder sb)
    {
        TextBlock tb = d as TextBlock;
        if (tb != null) sb.AppendLine(tb.Text);
        int n = VisualTreeHelper.GetChildrenCount(d);
        for (int i = 0; i < n; i++) CollectText(VisualTreeHelper.GetChild(d, i), sb);
    }

    public bool ClickDialog(string label)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            Window dlg = FindDialog(_main);
            if (dlg == null) return false;
            ButtonBase b = FindVisual<ButtonBase>(dlg, delegate(ButtonBase x) { return (x.Content as string) == label; });
            if (b == null) return false;
            b.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
            return true;
        }));
    }

    // Click a main-window button by label (same route as the module's own Press).
    public bool Click(string label)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            ButtonBase b = FindVisual<ButtonBase>(_main, delegate(ButtonBase x) { return (x.Content as string) == label && x.IsVisible; });
            if (b == null || !b.IsEnabled) return false;
            b.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
            return true;
        }));
    }

    // Labels of the visible, enabled buttons in the generated UI (not the window's Send/Stop bar).
    public string[] ButtonLabels()
    {
        return (string[])_d.Invoke(new Func<string[]>(delegate
        {
            List<string> l = new List<string>();
            CollectButtons(_main, l);
            return l.ToArray();
        }));
    }

    private static void CollectButtons(DependencyObject d, List<string> l)
    {
        ButtonBase b = d as ButtonBase;
        if (b != null && b.IsVisible && b.IsEnabled && b.Content is string) l.Add((string)b.Content);
        int n = VisualTreeHelper.GetChildrenCount(d);
        for (int i = 0; i < n; i++) CollectButtons(VisualTreeHelper.GetChild(d, i), l);
    }

    // Type into the first editable TextBox of the generated UI (under `host`), one character at a time via the caller.
    public bool SetInputText(Panel host, string text)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            TextBox tb = FindVisual<TextBox>(host, delegate(TextBox x) { return !x.IsReadOnly && x.IsVisible; });
            if (tb == null) return false;
            tb.BringIntoView();
            tb.Text = text;
            return true;
        }));
    }

    public bool MarkInput(Panel host)
    {
        return (bool)_d.Invoke(new Func<bool>(delegate
        {
            TextBox tb = FindVisual<TextBox>(host, delegate(TextBox x) { return !x.IsReadOnly && x.IsVisible; });
            if (tb == null) return false;
            tb.BringIntoView();
            _main.UpdateLayout();
            _marker = tb.TranslatePoint(new Point(40, tb.ActualHeight / 2), (UIElement)VisualTreeHelper.GetChild(_main, 0));
            return true;
        }));
    }
}
