// Form and fields. Values live in the Runtime (never in the widgets): a field writes on
// user input and reads back on every reconcile, so Reset actions and $binding variables
// update the widget, while the widget the user is typing in is only touched when its text
// really differs (focus and caret survive). Fields stay disabled until the stream ends.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    /// <summary>A TextBox that draws a placeholder while empty.</summary>
    public class HintTextBox : TextBox
    {
        public string Placeholder = "";
        public Brush HintBrush = Brushes.Gray;
        /// <summary>Rounded background painted by the control itself (the themed template is transparent so the hint stays visible).</summary>
        public Brush Fill;
        public double FillRadius;

        public HintTextBox() { TextChanged += delegate { InvalidateVisual(); }; }

        protected override void OnRender(DrawingContext dc)
        {
            base.OnRender(dc);
            if (Fill != null) dc.DrawRoundedRectangle(Fill, null, new Rect(0, 0, ActualWidth, ActualHeight), FillRadius, FillRadius);
            if (Text.Length > 0 || Placeholder == "") return;
#pragma warning disable 618
            FormattedText ft = new FormattedText(Placeholder, CultureInfo.CurrentUICulture, FlowDirection,
                new Typeface(FontFamily, FontStyle, FontWeight, FontStretch), FontSize, HintBrush);
#pragma warning restore 618
            ft.MaxTextWidth = Math.Max(1, ActualWidth - Padding.Left - Padding.Right - 4);
            ft.MaxLineCount = 1;
            double y = AcceptsReturn ? Padding.Top + 1 : Math.Max(0, (ActualHeight - ft.Height) / 2);
            dc.DrawText(ft, new Point(Padding.Left + 3, y));
        }
    }

    public static partial class StdComponents
    {
        private static void RegisterForms(RenderCtx ctx)
        {
            Reg(ctx, "Form",
                delegate(RenderCtx c, OMap n) { FlowStack s = new FlowStack(); s.Gap = 10; return s; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack s = (FlowStack)el;
                    OMap p = Props(n);
                    List<object> items = new List<object>(RenderCtx.List(p.Get("fields")));
                    items.Add(p.Get("buttons"));
                    c.SyncChildren(s, items, "f", RenderCtx.Text(p.Get("name")));
                });

            Reg(ctx, "FormControl",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    sp.Children.Add(c.Theme.Label("", 12, true, null));
                    FlowStack host = new FlowStack(); host.Gap = 4;
                    host.Margin = new Thickness(0, 4, 0, 0);
                    sp.Children.Add(host);
                    sp.Children.Add(c.Theme.Label("", 11, false, c.Theme.Muted));
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    SetText((TextBlock)sp.Children[0], RenderCtx.Text(p.Get("label")));
                    c.SyncChildren((Panel)sp.Children[1], p.Get("input"), "i", RenderCtx.FormOf(sp));
                    TextBlock hint = (TextBlock)sp.Children[2];
                    SetText(hint, RenderCtx.Text(p.Get("hint")));
                    Visible(hint, hint.Text != "");
                });

            ctx.Register("Input", new DelegateComponent(
                delegate(RenderCtx c, OMap n)
                {
                    if (RenderCtx.Is(Props(n).Get("type"), "password"))
                    {
                        PasswordBox pb = new PasswordBox();
                        c.Theme.StyleInput(pb);
                        pb.PasswordChanged += delegate { c.WriteField(pb, "input", pb.Password); };
                        return pb;
                    }
                    HintTextBox tb = new HintTextBox();
                    c.Theme.StyleInput(tb);
                    tb.HintBrush = c.Theme.Muted;
                    tb.TextChanged += delegate { c.WriteField(tb, "input", tb.Text); };
                    return tb;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    OMap p = Props(n);
                    string v = RenderCtx.Text(c.ReadField(el));
                    el.IsEnabled = !c.Streaming;
                    PasswordBox pb = el as PasswordBox;
                    if (pb != null) { if (pb.Password != v) pb.Password = v; return; }
                    HintTextBox tb = (HintTextBox)el;
                    string ph = RenderCtx.Text(p.Get("placeholder"));
                    if (tb.Placeholder != ph) { tb.Placeholder = ph; tb.InvalidateVisual(); }
                    SetTextKeepCaret(tb, v);
                },
                delegate(OMap n) { return RenderCtx.Is(Props(n).Get("type"), "password") ? "pw" : "tb"; },
                null));

            Reg(ctx, "TextArea",
                delegate(RenderCtx c, OMap n)
                {
                    HintTextBox tb = new HintTextBox();
                    c.Theme.StyleInput(tb);
                    tb.HintBrush = c.Theme.Muted;
                    tb.AcceptsReturn = true; tb.TextWrapping = TextWrapping.Wrap;
                    tb.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
                    tb.VerticalContentAlignment = VerticalAlignment.Top;
                    tb.TextChanged += delegate { c.WriteField(tb, "textarea", tb.Text); };
                    return tb;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    HintTextBox tb = (HintTextBox)el;
                    OMap p = Props(n);
                    tb.IsEnabled = !c.Streaming;
                    string ph = RenderCtx.Text(p.Get("placeholder"));
                    if (tb.Placeholder != ph) { tb.Placeholder = ph; tb.InvalidateVisual(); }
                    tb.MinHeight = Math.Max(RenderCtx.Num(p.Get("rows"), 3), 1) * 22 + 10;
                    SetTextKeepCaret(tb, RenderCtx.Text(c.ReadField(tb)));
                });

            Reg(ctx, "Select",
                delegate(RenderCtx c, OMap n)
                {
                    ComboBox cb = new ComboBox();
                    c.Theme.StyleInput(cb);
                    cb.SelectionChanged += delegate
                    {
                        if (c.Updating > 0) return;
                        Meta m = RenderCtx.MetaOf(cb);
                        List<string> values = m.Data.ContainsKey("values") ? (List<string>)m.Data["values"] : new List<string>();
                        int i = cb.SelectedIndex;
                        if (i >= 0 && i < values.Count && values[i] != null) c.WriteField(cb, "select", values[i]);
                    };
                    return cb;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    ComboBox cb = (ComboBox)el;
                    OMap p = Props(n);
                    Meta m = RenderCtx.MetaOf(cb);
                    List<string> values = new List<string>();
                    List<string> labels = new List<string>();
                    string ph = RenderCtx.Text(p.Get("placeholder"));
                    if (ph != "") { values.Add(null); labels.Add(ph); }
                    foreach (object it in RenderCtx.List(p.Get("items")))
                    {
                        if (!Ast.IsElement(it)) continue;
                        OMap ip = Props((OMap)it);
                        values.Add(RenderCtx.Text(ip.Get("value")));
                        labels.Add(RenderCtx.Text(ip.Get("label")));
                    }
                    string sig = string.Join("\u0001", labels.ToArray()) + "\u0002" + (ph != "");
                    object old;
                    if (!m.Data.TryGetValue("sig", out old) || (string)old != sig)
                    {
                        m.Data["sig"] = sig;
                        cb.Items.Clear();
                        for (int i = 0; i < labels.Count; i++)
                        {
                            ComboBoxItem item = new ComboBoxItem();
                            item.Content = labels[i];
                            if (values[i] == null) { item.IsEnabled = false; item.Foreground = c.Theme.Muted; }
                            cb.Items.Add(item);
                        }
                    }
                    m.Data["values"] = values;
                    cb.IsEnabled = !c.Streaming;
                    object cur = c.ReadField(cb);
                    int idx = cur == null ? -1 : values.IndexOf(RenderCtx.Text(cur));
                    if (idx < 0 && ph != "") idx = 0;
                    if (cb.SelectedIndex != idx) cb.SelectedIndex = idx;
                });

            Reg(ctx, "Slider",
                delegate(RenderCtx c, OMap n)
                {
                    DockPanel dp = new DockPanel();
                    TextBlock readout = c.Theme.Label("", 12, false, c.Theme.Muted);
                    readout.MinWidth = 44; readout.TextAlignment = TextAlignment.Right; readout.VerticalAlignment = VerticalAlignment.Center;
                    DockPanel.SetDock(readout, Dock.Right);
                    dp.Children.Add(readout);
                    Slider s = new Slider();
                    s.MinWidth = 140; s.VerticalAlignment = VerticalAlignment.Center;
                    s.ValueChanged += delegate
                    {
                        if (c.Updating > 0) return;
                        List<object> arr = new List<object>();
                        arr.Add(s.Value);
                        c.WriteField(dp, "slider", arr);
                        SetText(readout, Ecma.NumberToString(s.Value));
                    };
                    dp.Children.Add(s);
                    return dp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    DockPanel dp = (DockPanel)el;
                    OMap p = Props(n);
                    Slider s = (Slider)dp.Children[1];
                    double lo = RenderCtx.Num(p.Get("min"), 0);
                    double hi = Math.Max(RenderCtx.Num(p.Get("max"), lo + 1), lo + 0.0001);
                    double step = RenderCtx.Num(p.Get("step"), 0);
                    bool discrete = RenderCtx.Is(p.Get("variant"), "discrete");
                    s.Minimum = lo; s.Maximum = hi;
                    if (step <= 0 && discrete) step = 1;
                    s.TickFrequency = step > 0 ? step : (hi - lo) / 100;
                    s.IsSnapToTickEnabled = step > 0;
                    s.IsEnabled = !c.Streaming;
                    s.ToolTip = RenderCtx.Text(p.Get("label")) == "" ? null : RenderCtx.Text(p.Get("label"));
                    List<object> dv = RenderCtx.List(p.Get("defaultValue"));
                    if (!c.Streaming && dv.Count > 0) c.ApplyDefault(dp, "slider", dv);
                    object cur = c.ReadField(dp);
                    List<object> arr = cur is List<object> ? (List<object>)cur : dv;
                    double v = arr.Count > 0 ? RenderCtx.Num(arr[0], lo) : lo;
                    v = Math.Max(lo, Math.Min(hi, v));
                    if (Math.Abs(s.Value - v) > 1e-9) s.Value = v;
                    SetText((TextBlock)dp.Children[0], Ecma.NumberToString(s.Value));
                });

            ctx.Register("CheckBoxGroup", new ToggleGroup(false));
            ctx.Register("SwitchGroup", new ToggleGroup(true));

            Reg(ctx, "RadioGroup",
                delegate(RenderCtx c, OMap n)
                {
                    StackPanel sp = new StackPanel();
                    return sp;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    StackPanel sp = (StackPanel)el;
                    OMap p = Props(n);
                    Meta m = RenderCtx.MetaOf(sp);
                    if (!m.Data.ContainsKey("group")) m.Data["group"] = Guid.NewGuid().ToString("N");
                    string group = (string)m.Data["group"];
                    List<OMap> items = new List<OMap>();
                    foreach (object it in RenderCtx.List(p.Get("items"))) if (Ast.IsElement(it)) items.Add(Props((OMap)it));
                    while (sp.Children.Count > items.Count) sp.Children.RemoveAt(sp.Children.Count - 1);
                    while (sp.Children.Count < items.Count)
                    {
                        RadioButton rb = new RadioButton();
                        rb.GroupName = group; rb.Foreground = c.Theme.Text; rb.Margin = new Thickness(0, 2, 0, 2);
                        rb.Click += delegate
                        {
                            if (rb.IsChecked == true) c.WriteField(sp, "radio", rb.Tag as string);
                        };
                        sp.Children.Add(rb);
                    }
                    if (!c.Streaming && p.Get("defaultValue") != null) c.ApplyDefault(sp, "radio", RenderCtx.Text(p.Get("defaultValue")));
                    object cur = c.ReadField(sp);
                    for (int i = 0; i < items.Count; i++)
                    {
                        RadioButton rb = (RadioButton)sp.Children[i];
                        string value = RenderCtx.Text(items[i].Get("value"));
                        rb.Tag = value;
                        if ((string)rb.Content != RenderCtx.Text(items[i].Get("label"))) rb.Content = RenderCtx.Text(items[i].Get("label"));
                        string desc = RenderCtx.Text(items[i].Get("description"));
                        rb.ToolTip = desc == "" ? null : desc;
                        rb.IsEnabled = !c.Streaming;
                        bool on = cur != null && RenderCtx.Text(cur) == value;
                        if (rb.IsChecked != on) rb.IsChecked = on;
                    }
                });

            Reg(ctx, "Button",
                delegate(RenderCtx c, OMap n)
                {
                    Button b = new Button();
                    b.Click += delegate
                    {
                        OMap p = RenderCtx.PropsOf(b);
                        c.Press(RenderCtx.Text(p.Get("label")), b, p.Get("action"));
                    };
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Button b = (Button)el;
                    OMap p = Props(n);
                    StyleButtonProps(c, b, p);
                    string label = RenderCtx.Text(p.Get("label"));
                    if (!(b.Content is string) || (string)b.Content != label) b.Content = label;
                    b.IsEnabled = !c.Streaming;
                });

            Reg(ctx, "IconButton",
                delegate(RenderCtx c, OMap n)
                {
                    Button b = new Button();
                    b.FontFamily = new FontFamily("Segoe UI Symbol");
                    b.Click += delegate
                    {
                        OMap p = RenderCtx.PropsOf(b);
                        c.Press(RenderCtx.Text(p.Get("name")), b, p.Get("action"));
                    };
                    return b;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    Button b = (Button)el;
                    OMap p = Props(n);
                    StyleButtonProps(c, b, p);
                    object icon = p.Get("icon");
                    string iconName = Ast.IsElement(icon) ? RenderCtx.Text(Props((OMap)icon).Get("name")) : RenderCtx.Text(icon);
                    string g = GlyphFor(iconName);
                    if (g == "") g = RenderCtx.Text(p.Get("name"));
                    if (!(b.Content is string) || (string)b.Content != g) b.Content = g;
                    b.ToolTip = RenderCtx.Text(p.Get("name")) == "" ? null : RenderCtx.Text(p.Get("name"));
                    b.IsEnabled = !c.Streaming;
                });

            Reg(ctx, "Buttons",
                delegate(RenderCtx c, OMap n) { FlowStack s = new FlowStack(); s.Vertical = false; s.Wrap = true; s.Align = "start"; return s; },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack s = (FlowStack)el;
                    OMap p = Props(n);
                    s.Vertical = RenderCtx.Is(p.Get("direction"), "column");
                    s.Wrap = !s.Vertical;
                    c.SyncChildren(s, p.Get("buttons"), "b", RenderCtx.FormOf(s));
                });

            ctx.Register("DatePicker", new DelegateComponent(
                delegate(RenderCtx c, OMap n)
                {
                    FlowStack row = new FlowStack(); row.Vertical = false; row.Align = "center"; row.Gap = 8;
                    bool range = RenderCtx.Is(Props(n).Get("mode"), "range");
                    for (int k = 0; k < (range ? 2 : 1); k++)
                    {
                        DatePicker dpk = new DatePicker();
                        dpk.Foreground = c.Theme.Text;
                        dpk.SelectedDateChanged += delegate
                        {
                            if (c.Updating > 0) return;
                            List<DatePicker> pick = new List<DatePicker>();
                            foreach (UIElement u in row.Children) { DatePicker d = u as DatePicker; if (d != null) pick.Add(d); }
                            if (pick.Count == 1) c.WriteField(row, "datepicker", IsoOf(pick[0].SelectedDate));
                            else c.WriteField(row, "datepicker", new OMap().Put("from", IsoOf(pick[0].SelectedDate)).Put("to", IsoOf(pick[1].SelectedDate)));
                        };
                        if (k == 1) row.Children.Add(c.Theme.Label("to", 12, false, c.Theme.Muted));
                        row.Children.Add(dpk);
                    }
                    return row;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    FlowStack row = (FlowStack)el;
                    object stored = c.ReadField(row);
                    List<DatePicker> pick = new List<DatePicker>();
                    foreach (UIElement u in row.Children) { DatePicker d = u as DatePicker; if (d != null) pick.Add(d); }
                    for (int k = 0; k < pick.Count; k++)
                    {
                        object v = stored;
                        if (pick.Count == 2) { OMap sm = stored as OMap; v = sm == null ? null : sm.Get(k == 0 ? "from" : "to"); }
                        DateTime? want = ParseIso(v as string);
                        pick[k].IsEnabled = !c.Streaming;
                        if (pick[k].SelectedDate != want) pick[k].SelectedDate = want;
                    }
                },
                delegate(OMap n) { return RenderCtx.Is(Props(n).Get("mode"), "range") ? "range" : "single"; },
                null));
        }

        private static string IsoOf(DateTime? d)
        {
            return d.HasValue ? d.Value.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : null;
        }

        private static DateTime? ParseIso(string s)
        {
            if (s == null || s.Length < 10) return null;
            DateTime d;
            if (DateTime.TryParseExact(s.Substring(0, 10), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out d)) return d;
            return null;
        }

        private static void StyleButtonProps(RenderCtx c, Button b, OMap p)
        {
            string variant = RenderCtx.Str(p.Get("variant"), "primary");
            bool destructive = RenderCtx.Is(p.Get("type"), "destructive");
            string size = RenderCtx.Str(p.Get("size"), "medium");
            Meta m = RenderCtx.MetaOf(b);
            string sig = variant + "|" + destructive + "|" + size;
            object old;
            if (m.Data.TryGetValue("style", out old) && (string)old == sig) return;
            m.Data["style"] = sig;
            c.Theme.StyleButton(b, variant, destructive);
            double pad = size == "extra-small" ? 4 : size == "small" ? 5 : size == "large" ? 9 : 6;
            b.Padding = new Thickness(pad + 8, pad, pad + 8, pad);
            b.FontSize = size == "extra-small" ? 11 : size == "small" ? 12 : size == "large" ? 15 : 13;
        }

        /// <summary>Keep focus and caret: only write when the text really differs.</summary>
        public static void SetTextKeepCaret(TextBox tb, string v)
        {
            if (tb.Text == v) return;
            int caret = tb.CaretIndex;
            tb.Text = v;
            tb.CaretIndex = Math.Min(caret, v.Length);
        }

        /// <summary>CheckBoxGroup and SwitchGroup: Record of item name to bool, one toggle per item.</summary>
        private sealed class ToggleGroup : WpfComponent
        {
            private readonly bool _switch;
            public ToggleGroup(bool useSwitch) { _switch = useSwitch; }

            public override FrameworkElement Create(RenderCtx ctx, OMap node)
            {
                StackPanel sp = new StackPanel();
                return sp;
            }

            public override void Update(FrameworkElement control, OMap node, RenderCtx ctx)
            {
                StackPanel sp = (StackPanel)control;
                List<OMap> items = new List<OMap>();
                foreach (object it in RenderCtx.List(Props(node).Get("items"))) if (Ast.IsElement(it)) items.Add(Props((OMap)it));
                while (sp.Children.Count > items.Count) sp.Children.RemoveAt(sp.Children.Count - 1);
                while (sp.Children.Count < items.Count) sp.Children.Add(MakeToggle(ctx, sp));
                object stored = ctx.ReadField(sp);
                OMap rec = stored as OMap;
                for (int i = 0; i < items.Count; i++)
                {
                    ToggleButton t = (ToggleButton)sp.Children[i];
                    OMap p = items[i];
                    string name = RenderCtx.Text(p.Get("name"));
                    t.Tag = name;
                    string label = RenderCtx.Text(p.Get("label"));
                    if (!(t.Content is string) || (string)t.Content != label) t.Content = label;
                    string desc = RenderCtx.Text(p.Get("description"));
                    t.ToolTip = desc == "" ? null : desc;
                    t.IsEnabled = !ctx.Streaming;
                    bool on = rec != null && rec.Has(name) ? rec.Get(name) is bool && (bool)rec.Get(name) : (p.Get("defaultChecked") is bool && (bool)p.Get("defaultChecked"));
                    if (t.IsChecked != on) t.IsChecked = on;
                }
            }

            private ToggleButton MakeToggle(RenderCtx ctx, StackPanel group)
            {
                ToggleButton t;
                if (_switch) { t = new ToggleButton(); ctx.Theme.StyleSwitch(t); t.Margin = new Thickness(0, 3, 0, 3); }
                else { CheckBox cb = new CheckBox(); cb.Foreground = ctx.Theme.Text; cb.Margin = new Thickness(0, 2, 0, 2); t = cb; }
                string type = _switch ? "switch" : "checkbox";
                t.Click += delegate
                {
                    OMap record = new OMap();
                    foreach (UIElement u in group.Children)
                    {
                        ToggleButton s = u as ToggleButton;
                        if (s != null) record.Set(s.Tag as string ?? "", s.IsChecked == true);
                    }
                    ctx.WriteField(group, type, record);
                };
                return t;
            }
        }
    }
}
