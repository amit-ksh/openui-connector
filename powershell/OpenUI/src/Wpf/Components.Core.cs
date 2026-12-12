// Component registry plus layout and display components: Stack, Card, CardHeader,
// TextContent, Label, Callout, Separator, Tag, TagBlock, Image, Metric, ProgressBar, Icon.
// Model text only ever goes into TextBlock.Text / Run.Text (plain text, never XAML).
using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    public static partial class StdComponents
    {
        private static void Reg(RenderCtx ctx, string name, Func<RenderCtx, OMap, FrameworkElement> create, Action<FrameworkElement, OMap, RenderCtx> update)
        {
            ctx.Register(name, new DelegateComponent(create, update));
        }

        private static void RegD(RenderCtx ctx, string name, Action<FrameworkElement, RenderCtx> drop,
            Func<RenderCtx, OMap, FrameworkElement> create, Action<FrameworkElement, OMap, RenderCtx> update)
        {
            ctx.Register(name, new DelegateComponent(create, update, null, drop));
        }

        public static void RegisterAll(RenderCtx ctx)
        {
            RegisterLayout(ctx);
            RegisterForms(ctx);
            RegisterExtras(ctx);
            RegisterCharts(ctx);
        }

        // ---- shared helpers --------------------------------------------------------------

        public static OMap Props(OMap node) { return node.Get("props") as OMap ?? new OMap(); }

        public static void SetText(TextBlock t, string s) { if (t.Text != s) t.Text = s; }

        public static double GapOf(object g) { return GapOf(g, false); }

        /// <summary>Gap in px; the airy theme opens the larger gaps up (12 / 20 / 28 / 36).</summary>
        public static double GapOf(object g, bool airy)
        {
            if (airy)
                switch (g as string)
                {
                    case "none": case "xs": case "s": break;
                    case "l": return 20;
                    case "xl": return 28;
                    case "2xl": return 36;
                    default: return 12;
                }
            switch (g as string)
            {
                case "none": return 0;
                case "xs": return 2;
                case "s": return 4;
                case "l": return 16;
                case "xl": return 24;
                case "2xl": return 32;
                default: return 8;
            }
        }

        public static void ConfigStack(FlowStack s, OMap p, string defaultDirection) { ConfigStack(s, p, defaultDirection, false); }

        public static void ConfigStack(FlowStack s, OMap p, string defaultDirection, bool airy)
        {
            s.Vertical = RenderCtx.Str(p.Get("direction"), defaultDirection) != "row";
            s.Wrap = p.Get("wrap") is bool && (bool)p.Get("wrap");
            s.Gap = GapOf(p.Get("gap"), airy);
            string al = RenderCtx.Str(p.Get("align"), "stretch");
            s.Align = al == "baseline" ? "start" : al;
            s.Justify = RenderCtx.Str(p.Get("justify"), "start");
            // a row of cards / metrics shares the width equally and wraps under 220 px per cell
            s.EqualMin = 0;
            if (airy && !s.Vertical)
            {
                List<object> kids = RenderCtx.List(p.Get("children"));
                bool all = kids.Count >= 2;
                foreach (object k in kids)
                {
                    string tn = Ast.IsElement(k) ? ((OMap)k).Get("typeName") as string : null;
                    if (tn != "Card" && tn != "Metric") { all = false; break; }
                }
                if (all) s.EqualMin = 220;
            }
        }

        public static void Visible(UIElement e, bool visible)
        {
            Visibility v = visible ? Visibility.Visible : Visibility.Collapsed;
            if (e.Visibility != v) e.Visibility = v;
        }

        /// <summary>Make the panel's children exactly this sequence (reuse when it already matches).</summary>
        public static void SetChildren(Panel p, List<UIElement> desired)
        {
            bool same = p.Children.Count == desired.Count;
            for (int i = 0; same && i < desired.Count; i++) same = ReferenceEquals(p.Children[i], desired[i]);
            if (same) return;
            p.Children.Clear();
            foreach (UIElement e in desired) p.Children.Add(e);
        }

        public static WpfComponent TextLeaf()
        {
            return new DelegateComponent(
                delegate(RenderCtx ctx, OMap n) { return ctx.Theme.Label("", 14, false, null); },
                delegate(FrameworkElement c, OMap n, RenderCtx ctx)
                {
                    TextBlock t = (TextBlock)c;
                    SetText(t, RenderCtx.Text(n.Get("text")));
                    string v = RenderCtx.Str(n.Get("variant"), "");
                    t.FontWeight = v == "header" ? FontWeights.SemiBold : FontWeights.Normal;
                    if (ctx.Theme.Airy && v == "header") t.FontSize = 12;
                    t.Foreground = v == "header" ? ctx.Theme.Muted : ctx.Theme.Text;
                    t.TextAlignment = RenderCtx.Is(n.Get("align"), "right") ? TextAlignment.Right : TextAlignment.Left;
                });
        }

        public static WpfComponent Unknown()
        {
            return new DelegateComponent(
                delegate(RenderCtx ctx, OMap n) { return ctx.Theme.Label("", 12, false, ctx.Theme.Muted); },
                delegate(FrameworkElement c, OMap n, RenderCtx ctx)
                {
                    SetText((TextBlock)c, "[" + RenderCtx.Text(n.Get("typeName")) + " is not supported by the WPF renderer]");
                });
        }

        // ---- layout and content ----------------------------------------------------------

        private static void RegisterLayout(RenderCtx ctx)
        {
            Reg(ctx, "Stack",
                delegate(RenderCtx c, OMap n) { return new FlowStack(); },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack s = (FlowStack)el;
                    OMap p = Props(n);
                    ConfigStack(s, p, "column", c.Theme.Airy);
                    c.SyncChildren(s, p.Get("children"), "c", RenderCtx.FormOf(s));
                });

            Reg(ctx, "Card",
                delegate(RenderCtx c, OMap n)
                {
                    Border b = c.Theme.Card("card");
                    b.Child = new FlowStack();
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Border b = (Border)el;
                    OMap p = Props(n);
                    string variant = RenderCtx.Str(p.Get("variant"), "card");
                    Meta m = RenderCtx.MetaOf(b);
                    object prev;
                    if (!m.Data.TryGetValue("variant", out prev) || (string)prev != variant)
                    {
                        m.Data["variant"] = variant;
                        c.Theme.StyleCard(b, variant);
                    }
                    FlowStack s = (FlowStack)b.Child;
                    ConfigStack(s, p, "column", c.Theme.Airy);
                    c.SyncChildren(s, p.Get("children"), "c", m.Form);
                });

            Reg(ctx, "CardHeader",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    TextBlock ct = c.Theme.Label("", 20, true, null); ct.FontFamily = c.Theme.FontDisplay;
                    sp.Children.Add(ct);
                    TextBlock cs = c.Theme.Label("", 12, false, c.Theme.Muted); cs.Margin = new Thickness(0, 2, 0, 0);
                    sp.Children.Add(cs);
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    SetText((TextBlock)sp.Children[0], RenderCtx.Text(p.Get("title")));
                    TextBlock sub = (TextBlock)sp.Children[1];
                    SetText(sub, RenderCtx.Text(p.Get("subtitle")));
                    Visible(sub, sub.Text != "");
                });

            Reg(ctx, "TextContent",
                delegate(RenderCtx c, OMap n) { return c.Theme.Label("", 14, false, null); },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    TextBlock t = (TextBlock)el;
                    OMap p = Props(n);
                    SetText(t, RenderCtx.Text(p.Get("text")));
                    string size = RenderCtx.Str(p.Get("size"), "default");
                    bool big = size.StartsWith("large");
                    t.FontSize = size.StartsWith("small") ? 12 : big ? 20 : 14;
                    t.FontFamily = big ? c.Theme.FontDisplay : c.Theme.FontText;
                    t.FontWeight = size.EndsWith("heavy") ? FontWeights.SemiBold : FontWeights.Normal;
                    t.Foreground = size.StartsWith("small") ? c.Theme.Muted : c.Theme.Text;
                });

            Reg(ctx, "Label",
                delegate(RenderCtx c, OMap n) { TextBlock lb = c.Theme.Label("", 12, false, c.Theme.Text); lb.FontWeight = FontWeights.Medium; return lb; },
                delegate(FrameworkElement el, OMap n, RenderCtx c) { SetText((TextBlock)el, RenderCtx.Text(Props(n).Get("text"))); });

            RegD(ctx, "Callout", CalloutDrop,
                delegate(RenderCtx c, OMap n)
                {
                    Border b = new Border();
                    b.CornerRadius = new CornerRadius(c.Theme.CardRadius); b.Padding = new Thickness(16, 12, 16, 12);
                    Grid g = new Grid();
                    g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    g.ColumnDefinitions.Add(new ColumnDefinition());
                    TextBlock icon = c.Theme.Label("", 16, true, null);
                    icon.FontFamily = new FontFamily("Segoe UI Symbol"); icon.Margin = new Thickness(0, 0, 12, 0); icon.VerticalAlignment = VerticalAlignment.Top;
                    StackPanel sp = new StackPanel();
                    sp.Children.Add(c.Theme.Label("", 14, true, null));
                    TextBlock desc = c.Theme.Label("", 14, false, null); desc.Margin = new Thickness(0, 2, 0, 0);
                    sp.Children.Add(desc);
                    Grid.SetColumn(sp, 1);
                    g.Children.Add(icon); g.Children.Add(sp);
                    b.Child = g;
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Border b = (Border)el;
                    OMap p = Props(n);
                    string v = RenderCtx.Str(p.Get("variant"), "neutral");
                    b.Background = c.Theme.ToneBg(v);
                    Grid g = (Grid)b.Child;
                    TextBlock icon = (TextBlock)g.Children[0];
                    Brush tone = v == "neutral" ? c.Theme.Text : c.Theme.Tone(v);
                    icon.Foreground = tone; icon.Text = v == "success" ? "\u2713" : v == "warning" ? "\u26a0" : (v == "error" || v == "danger") ? "\u2715" : "\u2139";
                    StackPanel sp = (StackPanel)g.Children[1];
                    ((TextBlock)sp.Children[0]).Foreground = tone;
                    ((TextBlock)sp.Children[1]).Foreground = c.Theme.Text;
                    SetText((TextBlock)sp.Children[0], RenderCtx.Text(p.Get("title")));
                    SetText((TextBlock)sp.Children[1], RenderCtx.Text(p.Get("description")));
                    object bound = p.Get("visible");
                    if (Ast.IsReactiveAssign(bound))
                    {
                        bool shown = !(c.Rt.GetBindingValue((OMap)bound) is bool) || (bool)c.Rt.GetBindingValue((OMap)bound);
                        Visible(b, shown);
                        Meta m = RenderCtx.MetaOf(b);
                        if (shown && !c.Streaming && !m.Data.ContainsKey("dismiss"))
                        {
                            // A bound callout dismisses itself after 3 seconds (same as the other hosts).
                            DispatcherTimer t = new DispatcherTimer();
                            t.Interval = TimeSpan.FromSeconds(3);
                            Runtime rt = c.Rt;
                            OMap binding = (OMap)bound;
                            t.Tick += delegate { t.Stop(); rt.SetBinding(binding, false); };
                            t.Start();
                            m.Data["dismiss"] = t;
                        }
                    }
                    else Visible(b, true);
                });

            Reg(ctx, "Separator",
                delegate(RenderCtx c, OMap n) { Border b = new Border(); b.Background = c.Theme.Line; return b; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Border b = (Border)el;
                    bool vertical = RenderCtx.Is(Props(n).Get("orientation"), "vertical");
                    b.Height = vertical ? double.NaN : 1; b.Width = vertical ? 1 : double.NaN;
                    b.VerticalAlignment = vertical ? VerticalAlignment.Stretch : VerticalAlignment.Center;
                    b.HorizontalAlignment = vertical ? HorizontalAlignment.Center : HorizontalAlignment.Stretch;
                    b.Margin = new Thickness(vertical ? 4 : 0, vertical ? 0 : 4, vertical ? 4 : 0, vertical ? 0 : 4);
                });

            Reg(ctx, "Tag",
                delegate(RenderCtx c, OMap n)
                {
                    Border b = new Border();
                    b.CornerRadius = new CornerRadius(c.Theme.Airy ? 12 : 10); b.Padding = c.Theme.Airy ? new Thickness(10, 3, 10, 3) : new Thickness(8, 2, 8, 2);
                    b.HorizontalAlignment = HorizontalAlignment.Left;
                    b.Child = c.Theme.Label("", 12, true, null);
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Border b = (Border)el;
                    OMap p = Props(n);
                    StyleTag(c, b, (TextBlock)b.Child, RenderCtx.Text(p.Get("text")), RenderCtx.Str(p.Get("variant"), "neutral"), RenderCtx.Str(p.Get("size"), "md"));
                });

            Reg(ctx, "TagBlock",
                delegate(RenderCtx c, OMap n) { FlowStack s = new FlowStack(); s.Wrap = true; s.Vertical = false; s.Gap = 6; s.Align = "start"; return s; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack s = (FlowStack)el;
                    List<object> tags = RenderCtx.List(Props(n).Get("tags"));
                    string size = RenderCtx.Str(Props(n).Get("size"), "md");
                    while (s.Children.Count > tags.Count) s.Children.RemoveAt(s.Children.Count - 1);
                    while (s.Children.Count < tags.Count)
                    {
                        Border b = new Border();
                        b.CornerRadius = new CornerRadius(c.Theme.Airy ? 12 : 10); b.Padding = c.Theme.Airy ? new Thickness(10, 3, 10, 3) : new Thickness(8, 2, 8, 2);
                        b.Child = c.Theme.Label("", 12, true, null);
                        s.Children.Add(b);
                    }
                    for (int i = 0; i < tags.Count; i++)
                    {
                        Border b = (Border)s.Children[i];
                        StyleTag(c, b, (TextBlock)b.Child, RenderCtx.Text(tags[i]), "neutral", size);
                    }
                });

            Reg(ctx, "Image",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    Image img = new Image();
                    img.Stretch = Stretch.Uniform; img.StretchDirection = StretchDirection.DownOnly;
                    img.MaxHeight = 360; img.HorizontalAlignment = HorizontalAlignment.Left;
                    sp.Children.Add(img);
                    sp.Children.Add(c.Theme.Label("", 12, false, c.Theme.Muted));
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    string src = RenderCtx.Text(p.Get("src"));
                    Meta m = RenderCtx.MetaOf(sp);
                    Image img = (Image)sp.Children[0];
                    object prev;
                    if (!m.Data.TryGetValue("src", out prev) || (string)prev != src)
                    {
                        m.Data["src"] = src;
                        img.Source = LoadImage(c, src);
                    }
                    TextBlock alt = (TextBlock)sp.Children[1];
                    SetText(alt, RenderCtx.Text(p.Get("alt")));
                    Visible(img, img.Source != null);
                    Visible(alt, alt.Text != "" && img.Source == null);
                });

            Reg(ctx, "Metric",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    TextBlock lab = c.Theme.Label("", 12, false, c.Theme.Muted); lab.FontWeight = FontWeights.Medium;
                    sp.Children.Add(lab);
                    StackPanel row = new StackPanel(); row.Orientation = Orientation.Horizontal; row.Margin = new Thickness(0, 0, 0, 0);
                    TextBlock num = c.Theme.Label("", 36, true, null);
                    num.FontFamily = c.Theme.FontDisplay; num.TextWrapping = TextWrapping.NoWrap;
                    System.Windows.Documents.Typography.SetNumeralAlignment(num, FontNumeralAlignment.Tabular);
                    TextBlock unit = c.Theme.Label("", 16, false, c.Theme.TextTertiary);
                    unit.TextWrapping = TextWrapping.NoWrap; unit.VerticalAlignment = VerticalAlignment.Bottom; unit.Margin = new Thickness(6, 0, 0, 7);
                    row.Children.Add(num); row.Children.Add(unit);
                    sp.Children.Add(row);
                    TextBlock d = c.Theme.Label("", 12, false, null); d.FontWeight = FontWeights.Medium; d.Margin = new Thickness(0, 2, 0, 0);
                    sp.Children.Add(d);
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    SetText((TextBlock)sp.Children[0], RenderCtx.Text(p.Get("label")));
                    StackPanel row = (StackPanel)sp.Children[1];
                    TextBlock num = (TextBlock)row.Children[0], unit = (TextBlock)row.Children[1];
                    string value = RenderCtx.Text(p.Get("value")), pre, nt, post;
                    if (Motion.Split(value, out pre, out nt, out post) && post.Trim() != "" && pre.Trim() == "")
                    {
                        // "1419.9 MB" / "12 total": the number is the figure, the rest is a small unit
                        value = pre + nt; SetText(unit, post.Trim()); Visible(unit, true);
                    }
                    else { SetText(unit, ""); Visible(unit, false); }
                    Meta mm = RenderCtx.MetaOf(sp);
                    if (mm != null) Motion.CountUp(num, value, mm);
                    else SetText(num, value);
                    TextBlock d = (TextBlock)sp.Children[2];
                    SetText(d, RenderCtx.Text(p.Get("delta")));
                    string var = RenderCtx.Str(p.Get("variant"), "neutral");
                    d.Foreground = var == "neutral" ? c.Theme.TextTertiary : c.Theme.Tone(var);
                    Visible(d, d.Text != "");
                });

            Reg(ctx, "ProgressBar",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    sp.Children.Add(c.Theme.Label("", 12, false, c.Theme.Muted));
                    ProgressBar pb = new ProgressBar();
                    pb.Height = c.Theme.Airy ? 6 : 8; pb.Foreground = c.Theme.Accent; pb.Background = c.Theme.Line; pb.BorderThickness = new Thickness(0);
                    if (c.Theme.Airy) { pb.Template = c.Theme.ProgressTemplate; pb.Margin = new Thickness(0, 4, 0, 0); }
                    sp.Children.Add(pb);
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    TextBlock l = (TextBlock)sp.Children[0];
                    SetText(l, RenderCtx.Text(p.Get("label")));
                    Visible(l, l.Text != "");
                    ProgressBar pb = (ProgressBar)sp.Children[1];
                    double max = Math.Max(RenderCtx.Num(p.Get("max"), 100), 0.0001);
                    pb.Maximum = max;
                    pb.Value = Math.Max(0, Math.Min(max, RenderCtx.Num(p.Get("value"), 0)));
                });

            Reg(ctx, "Icon",
                delegate(RenderCtx c, OMap n) { TextBlock t = c.Theme.Label("", 14, false, null); t.FontFamily = new FontFamily("Segoe UI Symbol"); return t; },
                delegate(FrameworkElement el, OMap n, RenderCtx c) { SetText((TextBlock)el, GlyphFor(RenderCtx.Text(Props(n).Get("name")))); });
        }

        private static void CalloutDrop(FrameworkElement el, RenderCtx c)
        {
            Meta m = RenderCtx.MetaOf(el);
            object t;
            if (m != null && m.Data.TryGetValue("dismiss", out t)) ((DispatcherTimer)t).Stop();
        }

        private static void StyleTag(RenderCtx c, Border b, TextBlock t, string text, string variant, string size)
        {
            SetText(t, text);
            t.Foreground = c.Theme.Tone(variant == "neutral" ? "x" : variant);
            if (variant == "neutral") t.Foreground = c.Theme.Text;
            b.Background = c.Theme.ToneBg(variant);
            t.FontSize = size == "sm" ? 11 : size == "lg" ? 14 : 12;
            if (c.Theme.Airy) t.FontFamily = new FontFamily(c.Theme.MonoFont);
        }

        private static readonly Dictionary<string, string> Glyphs = BuildGlyphs();

        private static Dictionary<string, string> BuildGlyphs()
        {
            Dictionary<string, string> g = new Dictionary<string, string>();
            g["check"] = "\u2713"; g["x"] = "\u2715"; g["close"] = "\u2715"; g["plus"] = "+"; g["minus"] = "\u2212";
            g["star"] = "\u2605"; g["home"] = "\u2302"; g["settings"] = "\u2699"; g["warning"] = "\u26a0"; g["info"] = "\u2139";
            g["arrow-right"] = "\u2192"; g["arrow-left"] = "\u2190"; g["arrow-up"] = "\u2191"; g["arrow-down"] = "\u2193";
            g["edit"] = "\u270e"; g["play"] = "\u25b6"; g["refresh"] = "\u21bb"; g["heart"] = "\u2665"; g["mail"] = "\u2709";
            g["trash"] = "\ud83d\uddd1"; g["search"] = "\ud83d\udd0d"; g["user"] = "\ud83d\udc64"; g["bell"] = "\ud83d\udd14";
            g["lock"] = "\ud83d\udd12"; g["calendar"] = "\ud83d\udcc5"; g["download"] = "\u2b07"; g["upload"] = "\u2b06";
            return g;
        }

        public static string GlyphFor(string name)
        {
            string s;
            if (Glyphs.TryGetValue(name, out s)) return s;
            return name == "" ? "" : "[" + name + "]";
        }

        // ---- images: local files only --------------------------------------------------------

        /// <summary>Absolute local image path for src, or null. URLs, UNC paths and non-image files are refused.</summary>
        public static string LocalImagePath(string src)
        {
            if (string.IsNullOrWhiteSpace(src)) return null;
            string s = src.Trim();
            try
            {
                if (s.StartsWith("file:///", StringComparison.OrdinalIgnoreCase)) s = new Uri(s).LocalPath;
                if (s.IndexOf("://", StringComparison.Ordinal) >= 0) return null;
                if (s.StartsWith("\\\\") || s.StartsWith("//")) return null;
                if (!Path.IsPathRooted(s)) return null;
                string ext = Path.GetExtension(s).ToLowerInvariant();
                if (ext != ".png" && ext != ".jpg" && ext != ".jpeg" && ext != ".gif" && ext != ".bmp" && ext != ".ico") return null;
                FileInfo fi = new FileInfo(s);
                if (!fi.Exists || fi.Length > 25 * 1024 * 1024) return null;
                return fi.FullName;
            }
            catch (Exception) { return null; }
        }

        public static ImageSource LoadImage(RenderCtx ctx, string src)
        {
            if (ctx.ImageResolver != null) return ctx.ImageResolver(src);
            string path = LocalImagePath(src);
            if (path == null) return null;
            try
            {
                BitmapImage bi = new BitmapImage();
                bi.BeginInit();
                bi.CacheOption = BitmapCacheOption.OnLoad;
                bi.UriSource = new Uri(path, UriKind.Absolute);
                bi.EndInit();
                bi.Freeze();
                return bi;
            }
            catch (Exception) { return null; }
        }
    }
}
