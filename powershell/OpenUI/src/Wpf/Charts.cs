// Charts drawn straight onto a DrawingContext: BarChart, HorizontalBarChart, LineChart,
// AreaChart, PieChart (pie, donut, semicircular) and RadarChart, with a legend, grid,
// axis titles and hover tooltips. Data comes from evaluated props only.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using OpenUI.Core;

namespace OpenUI.Wpf
{
    public sealed class ChartCanvas : FrameworkElement
    {
        public string Kind = "bar";          // bar hbar line area pie radar
        public string Variant = "";
        public string Appearance = "";
        public string XLabel = "", YLabel = "";
        public List<string> Labels = new List<string>();
        public List<string> Names = new List<string>();
        public List<double[]> Series = new List<double[]>();
        public Theme Theme;
        private readonly List<KeyValuePair<Rect, string>> _hits = new List<KeyValuePair<Rect, string>>();
        private string _tip;

        public ChartCanvas()
        {
            SnapsToDevicePixels = true;
            ToolTipService.SetInitialShowDelay(this, 100);
        }

        public void SetData(string kind, List<string> labels, List<string> names, List<double[]> series)
        {
            Kind = kind; Labels = labels; Names = names; Series = series;
            InvalidateVisual();
        }

        protected override Size MeasureOverride(Size a)
        {
            double w = double.IsInfinity(a.Width) ? 480 : a.Width;
            return new Size(w, Height > 0 ? Height : 240);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            Point p = e.GetPosition(this);
            string tip = null;
            foreach (KeyValuePair<Rect, string> h in _hits) if (h.Key.Contains(p)) { tip = h.Value; break; }
            if (tip != _tip) { _tip = tip; ToolTip = tip; }
        }

        private FormattedText Text(string s, double size, Brush b)
        {
#pragma warning disable 618
            return new FormattedText(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(Theme != null ? Theme.FontText : new FontFamily("Segoe UI"), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal), size, b);
#pragma warning restore 618
        }

        private static string Num(double v) { return Ecma.NumberToString(Math.Round(v * 100) / 100); }

        private static double NiceMax(double max, out double step)
        {
            if (max <= 0) { step = 1; return 4; }
            double raw = max / 4;
            double mag = Math.Pow(10, Math.Floor(Math.Log10(raw)));
            double f = raw / mag;
            double nice = f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10;
            step = nice * mag;
            return Math.Ceiling(max / step - 1e-9) * step;
        }

        private Brush SeriesBrush(int i) { SolidColorBrush b = new SolidColorBrush(Theme.SeriesColor(i)); b.Freeze(); return b; }

        protected override void OnRender(DrawingContext dc)
        {
            _hits.Clear();
            double W = ActualWidth, H = ActualHeight;
            dc.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, W, H));
            if (Theme == null || W < 20 || H < 20) return;
            if (Series.Count == 0 || (Kind != "pie" && Labels.Count == 0)) { DrawEmpty(dc, W, H); return; }
            double top = 8;
            if (Kind != "pie" && Series.Count > 1) top = DrawLegend(dc, W, Names, 4);
            if (Kind == "pie") DrawPie(dc, W, H);
            else if (Kind == "radar") DrawRadar(dc, W, H, top);
            else if (Kind == "hbar") DrawBars(dc, W, H, top, true);
            else if (Kind == "bar") DrawBars(dc, W, H, top, false);
            else DrawLines(dc, W, H, top);
        }

        private void DrawEmpty(DrawingContext dc, double W, double H)
        {
            FormattedText t = Text("No data", 14, Theme.Muted);
            dc.DrawText(t, new Point((W - t.Width) / 2, (H - t.Height) / 2));
        }

        private double DrawLegend(DrawingContext dc, double W, List<string> names, double y)
        {
            double x = 8, rowH = 18;
            for (int i = 0; i < names.Count; i++)
            {
                FormattedText t = Text(names[i], 12, Theme.Text);
                if (x + 16 + t.Width > W && x > 8) { x = 8; y += rowH; }
                dc.DrawRectangle(SeriesBrush(i), null, new Rect(x, y + 4, 10, 10));
                dc.DrawText(t, new Point(x + 14, y + 1));
                x += 14 + t.Width + 14;
            }
            return y + rowH + 6;
        }

        private double Max(bool stacked, out double min)
        {
            double max = 0; min = 0;
            for (int i = 0; i < Labels.Count; i++)
            {
                double sum = 0;
                foreach (double[] s in Series)
                {
                    double v = i < s.Length ? s[i] : 0;
                    if (stacked) sum += v; else max = Math.Max(max, v);
                    min = Math.Min(min, v);
                }
                if (stacked) max = Math.Max(max, sum);
            }
            return max;
        }

        private void DrawBars(DrawingContext dc, double W, double H, double top, bool horizontal)
        {
            bool stacked = Variant == "stacked";
            double min;
            double step;
            double ymax = NiceMax(Max(stacked, out min), out step);
            double left = horizontal ? (Theme.Airy ? 120 : 60) + (YLabel != "" ? 16 : 0) : 44, right = 14, bottom = 26 + (XLabel != "" ? 14 : 0);
            Rect plot = new Rect(left, top, Math.Max(10, W - left - right), Math.Max(10, H - top - bottom));
            Pen grid = new Pen(Theme.Gridline, 1);
            if (Theme.Airy) grid.DashStyle = new DashStyle(new double[] { 3, 4 }, 0);
            int n = Labels.Count;
            for (double v = 0; v <= ymax + 1e-9; v += step)
            {
                FormattedText t = Text(Num(v), 12, Theme.Muted);
                if (horizontal)
                {
                    double x = plot.Left + plot.Width * v / ymax;
                    dc.DrawLine(grid, new Point(x, plot.Top), new Point(x, plot.Bottom));
                    dc.DrawText(t, new Point(x - t.Width / 2, plot.Bottom + 3));
                }
                else
                {
                    double y = plot.Bottom - plot.Height * v / ymax;
                    dc.DrawLine(grid, new Point(plot.Left, y), new Point(plot.Right, y));
                    dc.DrawText(t, new Point(plot.Left - t.Width - 6, y - t.Height / 2));
                }
            }
            double band = (horizontal ? plot.Height : plot.Width) / n;
            int sc = Series.Count;
            int hi = -1;
            if (sc == 1)
            {
                double best = double.MinValue;
                for (int q = 0; q < n && q < Series[0].Length; q++) if (Series[0][q] > best) { best = Series[0][q]; hi = q; }
            }
            for (int i = 0; i < n; i++)
            {
                FormattedText lt = Text(Labels[i], 12, Theme.Muted);
                lt.MaxTextWidth = Math.Max(10, horizontal ? left - 8 - (YLabel != "" ? 16 : 0) : band); lt.MaxLineCount = 1; lt.Trimming = TextTrimming.CharacterEllipsis;
                double stackPos = 0;
                for (int s = 0; s < sc; s++)
                {
                    double v = i < Series[s].Length ? Math.Max(0, Series[s][i]) : 0;
                    double len = (horizontal ? plot.Width : plot.Height) * v / ymax;
                    double thick = stacked ? band * 0.62 : band * (Theme.Airy ? 0.56 : 0.7) / sc;
                    double off = stacked ? band * 0.19 : band * (Theme.Airy ? 0.22 : 0.15) + s * thick;
                    Rect r;
                    if (horizontal)
                        r = new Rect(plot.Left + (stacked ? stackPos : 0), plot.Top + i * band + off, len, thick);
                    else
                        r = new Rect(plot.Left + i * band + off, plot.Bottom - len - (stacked ? stackPos : 0), thick, len);
                    if (stacked) stackPos += len;
                    if (len > 0)
                    {
                        Brush fillB = SeriesBrush(s);
                        double rad = 2;
                        if (Theme.Airy)
                        {
                            rad = Math.Max(2, Math.Min(8, (horizontal ? r.Height : r.Width) / 2));
                            if (sc == 1 && !stacked) fillB = i == hi ? Theme.BarHigh : Theme.BarBase;
                        }
                        dc.DrawRoundedRectangle(fillB, null, r, rad, rad);
                        _hits.Add(new KeyValuePair<Rect, string>(r, Names[s] + " / " + Labels[i] + ": " + Num(v)));
                    }
                }
                if (horizontal) dc.DrawText(lt, new Point(YLabel != "" ? 22 : 4, plot.Top + i * band + band / 2 - lt.Height / 2));
                else dc.DrawText(lt, new Point(plot.Left + i * band + (band - Math.Min(lt.Width, band)) / 2, plot.Bottom + 4));
            }
            DrawAxisTitles(dc, W, H, plot);
        }

        private void DrawAxisTitles(DrawingContext dc, double W, double H, Rect plot)
        {
            if (XLabel != "")
            {
                FormattedText t = Text(XLabel, 12, Theme.Muted);
                dc.DrawText(t, new Point(plot.Left + (plot.Width - t.Width) / 2, H - t.Height - 1));
            }
            if (YLabel != "")
            {
                FormattedText t = Text(YLabel, 12, Theme.Muted);
                dc.PushTransform(new RotateTransform(-90, 10, plot.Top + plot.Height / 2));
                dc.DrawText(t, new Point(10 - t.Width / 2, plot.Top + plot.Height / 2 - t.Height / 2));
                dc.Pop();
            }
        }

        private void DrawLines(DrawingContext dc, double W, double H, double top)
        {
            bool area = Kind == "area";
            double min;
            double step;
            double ymax = NiceMax(Max(false, out min), out step);
            double left = 44, right = 16, bottom = 26 + (XLabel != "" ? 14 : 0);
            Rect plot = new Rect(left, top, Math.Max(10, W - left - right), Math.Max(10, H - top - bottom));
            Pen grid = new Pen(Theme.Gridline, 1);
            if (Theme.Airy) grid.DashStyle = new DashStyle(new double[] { 3, 4 }, 0);
            for (double v = 0; v <= ymax + 1e-9; v += step)
            {
                double y = plot.Bottom - plot.Height * v / ymax;
                dc.DrawLine(grid, new Point(plot.Left, y), new Point(plot.Right, y));
                FormattedText t = Text(Num(v), 12, Theme.Muted);
                dc.DrawText(t, new Point(plot.Left - t.Width - 6, y - t.Height / 2));
            }
            int n = Labels.Count;
            double band = plot.Width / n;
            for (int i = 0; i < n; i++)
            {
                FormattedText lt = Text(Labels[i], 12, Theme.Muted);
                lt.MaxTextWidth = Math.Max(10, band); lt.MaxLineCount = 1; lt.Trimming = TextTrimming.CharacterEllipsis;
                dc.DrawText(lt, new Point(plot.Left + i * band + (band - Math.Min(lt.Width, band)) / 2, plot.Bottom + 4));
            }
            for (int s = 0; s < Series.Count; s++)
            {
                List<Point> pts = new List<Point>();
                for (int i = 0; i < n; i++)
                {
                    double v = i < Series[s].Length ? Series[s][i] : 0;
                    pts.Add(new Point(plot.Left + (i + 0.5) * band, plot.Bottom - plot.Height * Math.Max(0, v) / ymax));
                }
                Brush color = SeriesBrush(s);
                StreamGeometry g = new StreamGeometry();
                using (StreamGeometryContext ctx = g.Open())
                {
                    ctx.BeginFigure(pts[0], false, false);
                    for (int i = 1; i < pts.Count; i++)
                    {
                        if (Variant == "step")
                        {
                            ctx.LineTo(new Point(pts[i].X, pts[i - 1].Y), true, false);
                            ctx.LineTo(pts[i], true, false);
                        }
                        else if (Variant == "natural")
                        {
                            double dx = (pts[i].X - pts[i - 1].X) / 3;
                            ctx.BezierTo(new Point(pts[i - 1].X + dx, pts[i - 1].Y), new Point(pts[i].X - dx, pts[i].Y), pts[i], true, false);
                        }
                        else ctx.LineTo(pts[i], true, false);
                    }
                }
                g.Freeze();
                if (area)
                {
                    StreamGeometry fill = new StreamGeometry();
                    using (StreamGeometryContext ctx = fill.Open())
                    {
                        ctx.BeginFigure(new Point(pts[0].X, plot.Bottom), true, true);
                        ctx.LineTo(pts[0], false, false);
                        for (int i = 1; i < pts.Count; i++)
                        {
                            if (Variant == "step") { ctx.LineTo(new Point(pts[i].X, pts[i - 1].Y), false, false); ctx.LineTo(pts[i], false, false); }
                            else if (Variant == "natural")
                            {
                                double dx = (pts[i].X - pts[i - 1].X) / 3;
                                ctx.BezierTo(new Point(pts[i - 1].X + dx, pts[i - 1].Y), new Point(pts[i].X - dx, pts[i].Y), pts[i], false, false);
                            }
                            else ctx.LineTo(pts[i], false, false);
                        }
                        ctx.LineTo(new Point(pts[pts.Count - 1].X, plot.Bottom), false, false);
                    }
                    fill.Freeze();
                    Color c = Theme.SeriesColor(s); c.A = 56;
                    Brush areaB = new SolidColorBrush(c);
                    if (Theme.Airy)
                    {
                        Color c0 = Theme.SeriesColor(s), c1 = c0; c0.A = 110; c1.A = 0;
                        areaB = new LinearGradientBrush(c0, c1, 90);
                    }
                    dc.DrawGeometry(areaB, null, fill);
                }
                Pen linePen = new Pen(color, Theme.Airy ? 2.5 : 2);
                if (Theme.Airy) { linePen.LineJoin = PenLineJoin.Round; linePen.StartLineCap = PenLineCap.Round; linePen.EndLineCap = PenLineCap.Round; }
                dc.DrawGeometry(null, linePen, g);
                for (int i = 0; i < pts.Count; i++)
                {
                    if (!Theme.Airy || i == pts.Count - 1) dc.DrawEllipse(Theme.Surface, new Pen(color, 2), pts[i], 3.5, 3.5);
                    double v = i < Series[s].Length ? Series[s][i] : 0;
                    _hits.Add(new KeyValuePair<Rect, string>(new Rect(pts[i].X - 8, pts[i].Y - 8, 16, 16), Names[s] + " / " + Labels[i] + ": " + Num(v)));
                }
            }
            DrawAxisTitles(dc, W, H, plot);
        }

        private void DrawPie(DrawingContext dc, double W, double H)
        {
            double[] values = Series[0];
            double total = 0;
            foreach (double v in values) total += Math.Max(0, v);
            if (total <= 0) { DrawEmpty(dc, W, H); return; }
            bool semi = Appearance == "semiCircular";
            bool donut = Variant == "donut";
            double legendW = 150;
            double cx = Math.Max(60, (W - legendW) / 2);
            double r = Math.Max(20, Math.Min(cx - 8, semi ? H - 24 : H / 2 - 8));
            double cy = semi ? H - 14 : H / 2;
            Point center = new Point(cx, cy);
            double start = semi ? 180 : -90, sweepTotal = semi ? 180 : 360;
            for (int i = 0; i < values.Length; i++)
            {
                double v = Math.Max(0, values[i]);
                if (v <= 0) continue;
                double sweep = sweepTotal * v / total;
                Geometry g = Wedge(center, r, donut ? r * (Theme.Airy ? 0.68 : 0.55) : 0, start, sweep);
                dc.DrawGeometry(SeriesBrush(i), new Pen(Theme.Surface, 1.5), g);
                string name = i < Labels.Count ? Labels[i] : "";
                _hits.Add(new KeyValuePair<Rect, string>(WedgeBounds(center, r, start, sweep), name + ": " + Num(values[i]) + " (" + Num(100 * v / total) + "%)"));
                start += sweep;
            }
            double y = 10;
            for (int i = 0; i < values.Length && y < H - 10; i++)
            {
                dc.DrawRectangle(SeriesBrush(i), null, new Rect(W - legendW + 8, y + 3, 10, 10));
                FormattedText t = Text((i < Labels.Count ? Labels[i] : "") + "  " + Num(100 * Math.Max(0, values[i]) / total) + "%", 13, Theme.Text);
                t.MaxTextWidth = legendW - 30; t.MaxLineCount = 1; t.Trimming = TextTrimming.CharacterEllipsis;
                dc.DrawText(t, new Point(W - legendW + 24, y));
                y += 20;
            }
        }

        private static Point Polar(Point c, double r, double deg)
        {
            double a = deg * Math.PI / 180;
            return new Point(c.X + r * Math.Cos(a), c.Y + r * Math.Sin(a));
        }

        private static Geometry Wedge(Point c, double r, double inner, double start, double sweep)
        {
            if (sweep >= 359.99) sweep = 359.99;
            bool large = sweep > 180;
            StreamGeometry g = new StreamGeometry();
            using (StreamGeometryContext ctx = g.Open())
            {
                Point p1 = Polar(c, r, start), p2 = Polar(c, r, start + sweep);
                if (inner <= 0)
                {
                    ctx.BeginFigure(c, true, true);
                    ctx.LineTo(p1, true, false);
                    ctx.ArcTo(p2, new Size(r, r), 0, large, SweepDirection.Clockwise, true, false);
                }
                else
                {
                    ctx.BeginFigure(p1, true, true);
                    ctx.ArcTo(p2, new Size(r, r), 0, large, SweepDirection.Clockwise, true, false);
                    ctx.LineTo(Polar(c, inner, start + sweep), true, false);
                    ctx.ArcTo(Polar(c, inner, start), new Size(inner, inner), 0, large, SweepDirection.Counterclockwise, true, false);
                }
            }
            g.Freeze();
            return g;
        }

        private static Rect WedgeBounds(Point c, double r, double start, double sweep)
        {
            Point m = Polar(c, r * 0.7, start + sweep / 2);
            double s = Math.Max(12, r * 0.35);
            return new Rect(m.X - s, m.Y - s, s * 2, s * 2);
        }

        private void DrawRadar(DrawingContext dc, double W, double H, double top)
        {
            int n = Labels.Count;
            if (n < 3) { DrawEmpty(dc, W, H); return; }
            double max = 0;
            foreach (double[] s in Series) foreach (double v in s) max = Math.Max(max, v);
            double step;
            max = NiceMax(max, out step);
            Point c = new Point(W / 2, top + (H - top) / 2);
            double r = Math.Max(20, Math.Min(W, H - top) / 2 - 26);
            Pen grid = new Pen(Theme.Gridline, 1);
            for (int ring = 1; ring <= 4; ring++)
            {
                StreamGeometry g = new StreamGeometry();
                using (StreamGeometryContext ctx = g.Open())
                {
                    for (int i = 0; i < n; i++)
                    {
                        Point p = Polar(c, r * ring / 4, -90 + 360.0 * i / n);
                        if (i == 0) ctx.BeginFigure(p, false, true); else ctx.LineTo(p, true, false);
                    }
                }
                dc.DrawGeometry(null, grid, g);
            }
            for (int i = 0; i < n; i++)
            {
                double ang = -90 + 360.0 * i / n;
                dc.DrawLine(grid, c, Polar(c, r, ang));
                FormattedText t = Text(Labels[i], 12, Theme.Muted);
                Point lp = Polar(c, r + 12, ang);
                dc.DrawText(t, new Point(lp.X - t.Width / 2, lp.Y - t.Height / 2));
            }
            for (int s = 0; s < Series.Count; s++)
            {
                StreamGeometry g = new StreamGeometry();
                List<Point> pts = new List<Point>();
                using (StreamGeometryContext ctx = g.Open())
                {
                    for (int i = 0; i < n; i++)
                    {
                        double v = i < Series[s].Length ? Math.Max(0, Series[s][i]) : 0;
                        Point p = Polar(c, r * v / max, -90 + 360.0 * i / n);
                        pts.Add(p);
                        if (i == 0) ctx.BeginFigure(p, true, true); else ctx.LineTo(p, true, false);
                    }
                }
                g.Freeze();
                Color col = Theme.SeriesColor(s);
                Color fill = col; fill.A = 56;
                dc.DrawGeometry(new SolidColorBrush(fill), new Pen(new SolidColorBrush(col), 2), g);
                for (int i = 0; i < n; i++)
                    _hits.Add(new KeyValuePair<Rect, string>(new Rect(pts[i].X - 8, pts[i].Y - 8, 16, 16), Names[s] + " / " + Labels[i] + ": " + Num(i < Series[s].Length ? Series[s][i] : 0)));
            }
        }
    }

    public static partial class StdComponents
    {
        private static List<string> Strings(object v)
        {
            List<string> l = new List<string>();
            foreach (object o in RenderCtx.List(v)) l.Add(RenderCtx.Text(o));
            return l;
        }

        private static double[] Numbers(object v)
        {
            List<object> l = RenderCtx.List(v);
            double[] d = new double[l.Count];
            for (int i = 0; i < d.Length; i++) d[i] = l[i] is double ? (double)l[i] : 0;
            return d;
        }

        private static void RegisterChart(RenderCtx ctx, string name, string kind, double height)
        {
            Reg(ctx, name,
                delegate(RenderCtx c, OMap n)
                {
                    ChartCanvas cc = new ChartCanvas();
                    cc.Theme = c.Theme;
                    cc.MinWidth = 220;
                    return cc;
                },
                delegate(FrameworkElement el, OMap n, RenderCtx c)
                {
                    ChartCanvas cc = (ChartCanvas)el;
                    OMap p = Props(n);
                    List<string> names = new List<string>();
                    List<double[]> series = new List<double[]>();
                    List<string> labels = Strings(p.Get("labels"));
                    if (kind == "pie")
                    {
                        series.Add(Numbers(p.Get("values")));
                        names.Add("");
                    }
                    else
                    {
                        foreach (object so in RenderCtx.List(p.Get("series")))
                        {
                            if (!Ast.IsElement(so)) continue;
                            OMap sp = Props((OMap)so);
                            names.Add(RenderCtx.Text(sp.Get("category")));
                            series.Add(Numbers(sp.Get("values")));
                        }
                    }
                    cc.Variant = RenderCtx.Str(p.Get("variant"), "");
                    cc.Appearance = RenderCtx.Str(p.Get("appearance"), "");
                    cc.XLabel = RenderCtx.Text(p.Get("xLabel"));
                    cc.YLabel = RenderCtx.Text(p.Get("yLabel"));
                    cc.Height = Math.Max(120, Math.Min(800, RenderCtx.Num(p.Get("height"), height)));
                    cc.SetData(kind, labels, names, series);
                });
        }

        private static void RegisterCharts(RenderCtx ctx)
        {
            RegisterChart(ctx, "BarChart", "bar", 240);
            RegisterChart(ctx, "HorizontalBarChart", "hbar", 240);
            RegisterChart(ctx, "LineChart", "line", 240);
            RegisterChart(ctx, "AreaChart", "area", 240);
            RegisterChart(ctx, "PieChart", "pie", 220);
            RegisterChart(ctx, "RadarChart", "radar", 280);
        }
    }
}
