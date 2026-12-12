// Containers with content slots and the remaining display components: Table/Col, Tabs,
// Accordion, Steps, Modal, Carousel, ImageGallery, CodeBlock and MarkDownRenderer.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    public static partial class StdComponents
    {
        private static FlowStack ContentStack()
        {
            FlowStack s = new FlowStack();
            s.Gap = 8;
            return s;
        }

        private static Border Padded(FlowStack s)
        {
            Border b = new Border();
            b.Padding = new Thickness(12);
            b.Child = s;
            return b;
        }

        private static void RegisterExtras(RenderCtx ctx)
        {
            // Table(columns): a Grid with a header row, one row per data item and thin row lines.
            Reg(ctx, "Table",
                delegate(RenderCtx c, OMap n) { return new Grid(); },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Grid g = (Grid)el;
                    List<OMap> cols = new List<OMap>();
                    foreach (object col in RenderCtx.List(Props(n).Get("columns"))) if (Ast.IsElement(col)) cols.Add(Props((OMap)col));
                    int rows = 0;
                    foreach (OMap col in cols) rows = Math.Max(rows, RenderCtx.List(col.Get("data")).Count);
                    rows = Math.Min(rows, 500);
                    while (g.ColumnDefinitions.Count > cols.Count) g.ColumnDefinitions.RemoveAt(g.ColumnDefinitions.Count - 1);
                    while (g.ColumnDefinitions.Count < cols.Count) g.ColumnDefinitions.Add(new ColumnDefinition());
                    for (int i = 0; i < cols.Count; i++)
                    {
                        bool num = RenderCtx.Is(cols[i].Get("type"), "number");
                        g.ColumnDefinitions[i].Width = num ? GridLength.Auto : new GridLength(1, GridUnitType.Star);
                        g.ColumnDefinitions[i].MinWidth = num ? 0 : 60;
                    }
                    while (g.RowDefinitions.Count > rows + 1) g.RowDefinitions.RemoveAt(g.RowDefinitions.Count - 1);
                    while (g.RowDefinitions.Count < rows + 1) g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

                    List<Spec> specs = new List<Spec>();
                    Dictionary<string, int[]> pos = new Dictionary<string, int[]>();
                    for (int ci = 0; ci < cols.Count; ci++)
                    {
                        Spec h = c.TextSpec("h" + ci, RenderCtx.Text(cols[ci].Get("label")), "header");
                        h.Node.Set("align", RenderCtx.Is(cols[ci].Get("type"), "number") ? "right" : "left");
                        specs.Add(h); pos["cells|" + h.Key] = new int[] { 0, ci, 1 };
                    }
                    Spec hl = LineSpec("hline");
                    specs.Add(hl); pos["cells|" + hl.Key] = new int[] { 0, 0, Math.Max(cols.Count, 1) };
                    for (int r = 0; r < rows; r++)
                    {
                        for (int ci = 0; ci < cols.Count; ci++)
                        {
                            List<object> data = RenderCtx.List(cols[ci].Get("data"));
                            object cell = r < data.Count ? data[r] : null;
                            Spec s;
                            WpfComponent cc;
                            if (Ast.IsElement(cell) && c.Components.TryGetValue((string)((OMap)cell).Get("typeName"), out cc))
                            {
                                s = new Spec();
                                s.Key = "e:r" + r + "_c" + ci; s.Comp = cc; s.Node = (OMap)cell;
                            }
                            else
                            {
                                s = c.TextSpec("r" + r + "_c" + ci, RenderCtx.Text(cell), "");
                                s.Node.Set("align", RenderCtx.Is(cols[ci].Get("type"), "number") ? "right" : "left");
                            }
                            specs.Add(s); pos["cells|" + s.Key] = new int[] { r + 1, ci, 1 };
                        }
                        Spec ln = LineSpec("l" + r);
                        specs.Add(ln); pos["cells|" + ln.Key] = new int[] { r + 1, 0, Math.Max(cols.Count, 1) };
                    }
                    c.SyncSpecs(g, specs, "cells", RenderCtx.FormOf(g));
                    foreach (UIElement u in g.Children)
                    {
                        FrameworkElement fe = u as FrameworkElement;
                        Meta m = fe == null ? null : fe.Tag as Meta;
                        int[] rc;
                        if (m != null && pos.TryGetValue(m.Key, out rc))
                        {
                            Grid.SetRow(fe, rc[0]); Grid.SetColumn(fe, rc[1]); Grid.SetColumnSpan(fe, rc[2]);
                            if (m.Key.IndexOf("|line:", StringComparison.Ordinal) < 0) fe.Margin = c.Theme.Airy ? new Thickness(10, 9, 10, 9) : new Thickness(8, 6, 8, 6);
                        }
                    }
                });

            // Tabs(items): TabControl, selected tab survives updates.
            Reg(ctx, "Tabs",
                delegate(RenderCtx c, OMap n)
                {
                    TabControl tc = new TabControl();
                    tc.Background = Brushes.Transparent; tc.BorderBrush = c.Theme.Line; tc.Foreground = c.Theme.Text;
                    tc.Style = (Style)c.Theme.ChromeResources["OuiTabControl"]; tc.ItemContainerStyle = (Style)c.Theme.ChromeResources["OuiTabItem"];
                    tc.SelectionChanged += delegate(object sender, SelectionChangedEventArgs e)
                    {
                        if (c.Updating > 0 || !ReferenceEquals(e.OriginalSource, tc)) return;
                        TabItem ti = tc.SelectedItem as TabItem;
                        RenderCtx.MetaOf(tc).Data["sel"] = ti == null ? null : ti.Tag;
                    };
                    return tc;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    TabControl tc = (TabControl)el;
                    Meta m = RenderCtx.MetaOf(tc);
                    Dictionary<string, TabItem> pool;
                    if (m.Data.ContainsKey("pool")) pool = (Dictionary<string, TabItem>)m.Data["pool"];
                    else { pool = new Dictionary<string, TabItem>(); m.Data["pool"] = pool; }
                    List<TabItem> desired = new List<TabItem>();
                    HashSet<string> seen = new HashSet<string>();
                    int idx = 0;
                    foreach (object it in RenderCtx.List(Props(n).Get("items")))
                    {
                        if (!Ast.IsElement(it)) continue;
                        OMap ip = Props((OMap)it);
                        string value = RenderCtx.Text(ip.Get("value"));
                        if (value == "") value = "tab" + idx;
                        while (!seen.Add(value)) value += "'";
                        idx++;
                        TabItem ti;
                        if (!pool.TryGetValue(value, out ti))
                        {
                            ti = new TabItem();
                            ti.Tag = value;
                            ti.Foreground = c.Theme.Text;
                            ti.Content = Padded(ContentStack());
                            pool[value] = ti;
                        }
                        string head = RenderCtx.Text(ip.Get("trigger"));
                        if (!(ti.Header is string) || (string)ti.Header != head) ti.Header = head;
                        c.SyncChildren((FlowStack)((Border)ti.Content).Child, ip.Get("content"), "tc", m.Form);
                        desired.Add(ti);
                    }
                    List<string> gone = new List<string>();
                    foreach (KeyValuePair<string, TabItem> kv in pool) if (!seen.Contains(kv.Key)) gone.Add(kv.Key);
                    foreach (string k in gone) { c.DropTree(pool[k]); pool.Remove(k); }
                    bool same = tc.Items.Count == desired.Count;
                    for (int i = 0; same && i < desired.Count; i++) same = ReferenceEquals(tc.Items[i], desired[i]);
                    if (!same)
                    {
                        tc.Items.Clear();
                        foreach (TabItem t in desired) tc.Items.Add(t);
                    }
                    string sel = m.Data.ContainsKey("sel") ? m.Data["sel"] as string : null;
                    TabItem want = null;
                    if (sel != null) pool.TryGetValue(sel, out want);
                    if (want == null && desired.Count > 0) want = tc.SelectedItem as TabItem ?? desired[0];
                    if (want != null && !ReferenceEquals(tc.SelectedItem, want)) tc.SelectedItem = want;
                });

            // Accordion(items): one Expander per item; the user's expanded state is kept by item value.
            Reg(ctx, "Accordion",
                delegate(RenderCtx c, OMap n) { return new StackPanel(); },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    Meta m = RenderCtx.MetaOf(sp);
                    Dictionary<string, Expander> pool;
                    if (m.Data.ContainsKey("pool")) pool = (Dictionary<string, Expander>)m.Data["pool"];
                    else { pool = new Dictionary<string, Expander>(); m.Data["pool"] = pool; }
                    List<UIElement> desired = new List<UIElement>();
                    HashSet<string> seen = new HashSet<string>();
                    int idx = 0;
                    foreach (object it in RenderCtx.List(Props(n).Get("items")))
                    {
                        if (!Ast.IsElement(it)) continue;
                        OMap ip = Props((OMap)it);
                        string value = RenderCtx.Text(ip.Get("value"));
                        if (value == "") value = "item" + idx;
                        while (!seen.Add(value)) value += "'";
                        Expander ex;
                        if (!pool.TryGetValue(value, out ex))
                        {
                            ex = new Expander();
                            ex.Foreground = c.Theme.Text; ex.Margin = new Thickness(0, 0, 0, 4);
                            ex.Content = Padded(ContentStack());
                            ex.IsExpanded = idx == 0;
                            pool[value] = ex;
                        }
                        idx++;
                        string head = RenderCtx.Text(ip.Get("trigger"));
                        if (!(ex.Header is string) || (string)ex.Header != head) ex.Header = head;
                        c.SyncChildren((FlowStack)((Border)ex.Content).Child, ip.Get("content"), "ac", m.Form);
                        desired.Add(ex);
                    }
                    List<string> gone = new List<string>();
                    foreach (KeyValuePair<string, Expander> kv in pool) if (!seen.Contains(kv.Key)) gone.Add(kv.Key);
                    foreach (string k in gone) { c.DropTree(pool[k]); pool.Remove(k); }
                    SetChildren(sp, desired);
                });

            Reg(ctx, "Steps",
                delegate(RenderCtx c, OMap n) { return new StackPanel(); },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    List<OMap> items = new List<OMap>();
                    foreach (object it in RenderCtx.List(Props(n).Get("items"))) if (Ast.IsElement(it)) items.Add(Props((OMap)it));
                    while (sp.Children.Count > items.Count) sp.Children.RemoveAt(sp.Children.Count - 1);
                    while (sp.Children.Count < items.Count)
                    {
                        Grid g = new Grid();
                        g.Margin = new Thickness(0, 0, 0, 10);
                        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                        g.ColumnDefinitions.Add(new ColumnDefinition());
                        Border dot = new Border();
                        dot.Width = 24; dot.Height = 24; dot.CornerRadius = new CornerRadius(12); dot.Background = c.Theme.Accent;
                        dot.VerticalAlignment = VerticalAlignment.Top; dot.Margin = new Thickness(0, 0, 10, 0);
                        TextBlock num = c.Theme.Label("", 12, true, c.Theme.AccentText);
                        num.HorizontalAlignment = HorizontalAlignment.Center; num.VerticalAlignment = VerticalAlignment.Center;
                        dot.Child = num;
                        StackPanel txt = new StackPanel();
                        txt.Children.Add(c.Theme.Label("", 14, true, null));
                        txt.Children.Add(c.Theme.Label("", 12, false, c.Theme.Muted));
                        Grid.SetColumn(txt, 1);
                        g.Children.Add(dot); g.Children.Add(txt);
                        sp.Children.Add(g);
                    }
                    for (int i = 0; i < items.Count; i++)
                    {
                        Grid g = (Grid)sp.Children[i];
                        SetText((TextBlock)((Border)g.Children[0]).Child, (i + 1).ToString());
                        StackPanel txt = (StackPanel)g.Children[1];
                        SetText((TextBlock)txt.Children[0], RenderCtx.Text(items[i].Get("title")));
                        TextBlock d = (TextBlock)txt.Children[1];
                        SetText(d, RenderCtx.Text(items[i].Get("details")));
                        Visible(d, d.Text != "");
                    }
                });

            // Modal(title, open, children): a small child window, shown while the binding is true.
            RegD(ctx, "Modal", ModalDrop,
                delegate(RenderCtx c, OMap n) { Border b = new Border(); b.Visibility = Visibility.Collapsed; return b; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    OMap p = Props(n);
                    Meta m = RenderCtx.MetaOf(el);
                    object ov = p.Get("open");
                    bool open = Ast.IsReactiveAssign(ov) ? c.Rt.GetBindingValue((OMap)ov) is bool && (bool)c.Rt.GetBindingValue((OMap)ov) : ov is bool && (bool)ov;
                    Window w = m.Data.ContainsKey("win") ? m.Data["win"] as Window : null;
                    if (open && !c.Streaming)
                    {
                        if (w == null)
                        {
                            w = new Window();
                            w.ShowInTaskbar = false;
                            w.Background = c.Theme.Window;
                            w.SizeToContent = SizeToContent.Height;
                            w.MaxHeight = 700;
                            FlowStack body = ContentStack();
                            Border pad = new Border(); pad.Padding = new Thickness(16); pad.Child = body;
                            ScrollViewer sv = new ScrollViewer(); sv.VerticalScrollBarVisibility = ScrollBarVisibility.Auto; sv.Content = pad;
                            System.Windows.Documents.TextElement.SetForeground(sv, c.Theme.Text);
                            w.Content = sv;
                            if (c.Owner != null) w.Owner = c.Owner;
                            if (c.Offscreen) { w.WindowStartupLocation = WindowStartupLocation.Manual; w.Left = -20000; w.Top = -20000; }
                            else w.WindowStartupLocation = c.Owner != null ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen;
                            OMap binding = Ast.IsReactiveAssign(ov) ? (OMap)ov : null;
                            Runtime rt = c.Rt;
                            Meta mm = m;
                            w.Closed += delegate
                            {
                                bool byUs = mm.Data.ContainsKey("closing");
                                mm.Data.Remove("win");
                                if (!byUs && binding != null) rt.SetBinding(binding, false);
                            };
                            m.Data["win"] = w;
                            w.Show();
                        }
                        w.Title = RenderCtx.Text(p.Get("title"));
                        string size = RenderCtx.Str(p.Get("size"), "md");
                        w.Width = size == "sm" ? 380 : size == "lg" ? 760 : 560;
                        FlowStack inner = (FlowStack)((Border)((ScrollViewer)w.Content).Content).Child;
                        c.SyncChildren(inner, p.Get("children"), "m", m.Form);
                    }
                    else if (w != null) CloseModal(m, w);
                });

            Reg(ctx, "Carousel",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    sp.Children.Add(ContentStack());
                    DockPanel nav = new DockPanel();
                    nav.Margin = new Thickness(0, 8, 0, 0);
                    Button prev = new Button(); prev.Content = "<"; c.Theme.StyleButton(prev, "secondary", false);
                    Button next = new Button(); next.Content = ">"; c.Theme.StyleButton(next, "secondary", false);
                    TextBlock pos = c.Theme.Label("", 12, false, c.Theme.Muted);
                    pos.HorizontalAlignment = HorizontalAlignment.Center; pos.VerticalAlignment = VerticalAlignment.Center;
                    DockPanel.SetDock(prev, Dock.Left); DockPanel.SetDock(next, Dock.Right);
                    nav.Children.Add(prev); nav.Children.Add(next); nav.Children.Add(pos);
                    sp.Children.Add(nav);
                    prev.Click += delegate { StepCarousel(c, sp, -1); };
                    next.Click += delegate { StepCarousel(c, sp, 1); };
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    Meta m = RenderCtx.MetaOf(sp);
                    List<object> slides = RenderCtx.List(Props(n).Get("children"));
                    int idx = m.Data.ContainsKey("idx") ? (int)m.Data["idx"] : 0;
                    idx = Math.Max(0, Math.Min(idx, Math.Max(0, slides.Count - 1)));
                    m.Data["idx"] = idx;
                    m.Data["count"] = slides.Count;
                    c.SyncChildren((FlowStack)sp.Children[0], slides.Count > 0 ? slides[idx] : null, "s", m.Form);
                    DockPanel nav = (DockPanel)sp.Children[1];
                    SetText((TextBlock)nav.Children[2], slides.Count == 0 ? "" : (idx + 1) + " / " + slides.Count);
                    Visible(nav, slides.Count > 1);
                });

            Reg(ctx, "ImageGallery",
                delegate(RenderCtx c, OMap n) { FlowStack s = new FlowStack(); s.Vertical = false; s.Wrap = true; s.Align = "start"; return s; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack s = (FlowStack)el;
                    List<object> images = RenderCtx.List(Props(n).Get("images"));
                    while (s.Children.Count > images.Count) s.Children.RemoveAt(s.Children.Count - 1);
                    while (s.Children.Count < images.Count)
                    {
                        StackPanel cell = new StackPanel();
                        Image img = new Image(); img.Width = 160; img.Height = 110; img.Stretch = Stretch.Uniform;
                        cell.Children.Add(img);
                        cell.Children.Add(c.Theme.Label("", 11, false, c.Theme.Muted));
                        s.Children.Add(cell);
                    }
                    for (int i = 0; i < images.Count; i++)
                    {
                        OMap ip = images[i] as OMap ?? new OMap();
                        StackPanel cell = (StackPanel)s.Children[i];
                        Image img = (Image)cell.Children[0];
                        string src = RenderCtx.Text(ip.Get("src"));
                        if (!(img.Tag is string) || (string)img.Tag != src) { img.Tag = src; img.Source = LoadImage(c, src); }
                        TextBlock cap = (TextBlock)cell.Children[1];
                        string alt = RenderCtx.Text(ip.Get("alt"));
                        SetText(cap, img.Source == null && alt == "" ? src : alt);
                        cap.MaxWidth = 160;
                    }
                });

            Reg(ctx, "CodeBlock",
                delegate(RenderCtx c, OMap n)
                {
                    Border b = new Border();
                    b.Background = c.Theme.Sunk; b.CornerRadius = new CornerRadius(6); b.Padding = new Thickness(10);
                    StackPanel sp = new StackPanel();
                    sp.Children.Add(c.Theme.Label("", 11, true, c.Theme.Muted));
                    TextBox tb = new TextBox();
                    tb.IsReadOnly = true; tb.BorderThickness = new Thickness(0); tb.Background = Brushes.Transparent;
                    tb.Foreground = c.Theme.Text; tb.FontFamily = c.Theme.FontMono; tb.FontSize = 13;
                    tb.HorizontalScrollBarVisibility = ScrollBarVisibility.Auto;
                    sp.Children.Add(tb);
                    b.Child = sp;
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)((Border)el).Child;
                    OMap p = Props(n);
                    TextBlock lang = (TextBlock)sp.Children[0];
                    SetText(lang, RenderCtx.Text(p.Get("language")));
                    Visible(lang, lang.Text != "");
                    TextBox tb = (TextBox)sp.Children[1];
                    string code = RenderCtx.Text(p.Get("codeString"));
                    if (tb.Text != code) tb.Text = code;
                });

            Reg(ctx, "MarkDownRenderer",
                delegate(RenderCtx c, OMap n)
                {
                    Border b = new Border();
                    b.Child = c.Theme.Label("", 14, false, null);
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Border b = (Border)el;
                    OMap p = Props(n);
                    Meta m = RenderCtx.MetaOf(b);
                    string variant = RenderCtx.Str(p.Get("variant"), "clear");
                    object pv;
                    if (!m.Data.TryGetValue("variant", out pv) || (string)pv != variant)
                    {
                        m.Data["variant"] = variant;
                        c.Theme.StyleCard(b, variant);
                        if (variant == "clear") b.Padding = new Thickness(0);
                    }
                    string md = RenderCtx.Text(p.Get("textMarkdown"));
                    object old;
                    if (m.Data.TryGetValue("md", out old) && (string)old == md) return;
                    m.Data["md"] = md;
                    Runtime rt = c.Rt;
                    Markdown.Render(md, (TextBlock)b.Child, c.Theme, delegate(string url)
                    {
                        OMap act = new OMap().Put("type", "open_url").Put("url", url);
                        rt.TriggerAction("open_url", "", act, null);
                    });
                });
        }

        private static readonly WpfComponent LineComp = new DelegateComponent(
            delegate(RenderCtx c, OMap n)
            {
                Border b = new Border(); b.Height = 1; b.Background = c.Theme.Line; b.VerticalAlignment = VerticalAlignment.Bottom; return b;
            },
            delegate(FrameworkElement el, OMap n, RenderCtx c) { });

        private static Spec LineSpec(string key)
        {
            Spec s = new Spec();
            s.Key = "line:" + key;
            s.Comp = LineComp;
            s.Node = new OMap().Put("typeName", "_line");
            return s;
        }

        private static void StepCarousel(RenderCtx c, StackPanel sp, int delta)
        {
            Meta m = RenderCtx.MetaOf(sp);
            int count = m.Data.ContainsKey("count") ? (int)m.Data["count"] : 0;
            int idx = m.Data.ContainsKey("idx") ? (int)m.Data["idx"] : 0;
            if (count == 0) return;
            m.Data["idx"] = Math.Max(0, Math.Min(count - 1, idx + delta));
            c.Updating++;
            try { m.Comp.Update(sp, m.Node, c); } finally { c.Updating--; }
        }

        private static void CloseModal(Meta m, Window w)
        {
            m.Data["closing"] = true;
            try { w.Close(); } catch (Exception) { }
            m.Data.Remove("closing");
            m.Data.Remove("win");
        }

        private static void ModalDrop(FrameworkElement el, RenderCtx c)
        {
            Meta m = RenderCtx.MetaOf(el);
            Window w = m != null && m.Data.ContainsKey("win") ? m.Data["win"] as Window : null;
            if (w != null)
            {
                c.DropTree((DependencyObject)w.Content);
                CloseModal(m, w);
            }
        }
    }
}
