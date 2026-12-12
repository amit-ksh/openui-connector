// One panel for every Stack-like container: row or column, gap, cross-axis alignment,
// justify (start/center/end/between/around/evenly) and wrapping rows.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;

namespace OpenUI.Wpf
{
    public sealed class FlowStack : Panel
    {
        private bool _vertical = true, _wrap;
        private double _gap = 8;
        private string _align = "stretch", _justify = "start";

        public bool Vertical { get { return _vertical; } set { if (_vertical != value) { _vertical = value; InvalidateMeasure(); } } }
        public bool Wrap { get { return _wrap; } set { if (_wrap != value) { _wrap = value; InvalidateMeasure(); } } }
        public double Gap { get { return _gap; } set { if (_gap != value) { _gap = value; InvalidateMeasure(); } } }
        public string Align { get { return _align; } set { if (_align != value) { _align = value; InvalidateArrange(); } } }
        public string Justify { get { return _justify; } set { if (_justify != value) { _justify = value; InvalidateArrange(); } } }

        /// <summary>> 0: a row whose children share the width equally (like a UniformGrid) and wrap below this minimum width.</summary>
        private double _equalMin;
        public double EqualMin { get { return _equalMin; } set { if (_equalMin != value) { _equalMin = value; InvalidateMeasure(); } } }

        private int EqualCols(double aw, int n)
        {
            int cols = (int)Math.Floor((aw + _gap) / (_equalMin + _gap));
            return Math.Max(1, Math.Min(n, cols));
        }

        private List<UIElement> Kids()
        {
            List<UIElement> l = new List<UIElement>();
            foreach (UIElement e in InternalChildren)
                if (e != null && e.Visibility != Visibility.Collapsed) l.Add(e);
            return l;
        }

        protected override Size MeasureOverride(Size avail)
        {
            List<UIElement> kids = Kids();
            if (kids.Count == 0) return new Size(0, 0);
            double aw = avail.Width, ah = avail.Height;
            double inf = double.PositiveInfinity;
            if (_vertical)
            {
                double w = 0, h = 0;
                foreach (UIElement k in kids)
                {
                    k.Measure(new Size(aw, inf));
                    w = Math.Max(w, k.DesiredSize.Width);
                    h += k.DesiredSize.Height;
                }
                return new Size(w, h + _gap * (kids.Count - 1));
            }
            if (_equalMin > 0 && !double.IsInfinity(aw))
            {
                int cols = EqualCols(aw, kids.Count);
                double cw = (aw - _gap * (cols - 1)) / cols, th2 = 0, rowH2 = 0;
                for (int i = 0; i < kids.Count; i++)
                {
                    kids[i].Measure(new Size(cw, inf));
                    rowH2 = Math.Max(rowH2, kids[i].DesiredSize.Height);
                    if (i % cols == cols - 1 || i == kids.Count - 1) { th2 += rowH2; rowH2 = 0; }
                }
                return new Size(aw, th2 + _gap * (((kids.Count + cols - 1) / cols) - 1));
            }
            if (_wrap)
            {
                double lineW = 0, lineH = 0, w = 0, h = 0;
                foreach (UIElement k in kids)
                {
                    k.Measure(new Size(aw, inf));
                    Size d = k.DesiredSize;
                    if (lineW > 0 && lineW + _gap + d.Width > aw)
                    {
                        w = Math.Max(w, lineW); h += lineH + _gap; lineW = 0; lineH = 0;
                    }
                    lineW += (lineW > 0 ? _gap : 0) + d.Width;
                    lineH = Math.Max(lineH, d.Height);
                }
                return new Size(Math.Max(w, lineW), h + lineH);
            }
            double total = 0;
            foreach (UIElement k in kids)
            {
                k.Measure(new Size(inf, ah));
                total += k.DesiredSize.Width;
            }
            double gaps = _gap * (kids.Count - 1);
            if (!double.IsInfinity(aw) && total + gaps > aw && total > 0)
            {
                double share = Math.Max(0, aw - gaps) / total;
                foreach (UIElement k in kids)
                    k.Measure(new Size(Math.Max(1, k.DesiredSize.Width * share), ah));
            }
            double tw = gaps, th = 0;
            foreach (UIElement k in kids) { tw += k.DesiredSize.Width; th = Math.Max(th, k.DesiredSize.Height); }
            return new Size(tw, th);
        }

        private double CrossOffset(double cross, double size)
        {
            switch (_align)
            {
                case "center": return (cross - size) / 2;
                case "end": return cross - size;
                default: return 0;
            }
        }

        private void Spread(double extra, int n, out double lead, out double between)
        {
            lead = 0; between = 0;
            if (extra <= 0 || double.IsInfinity(extra) || n == 0) return;
            switch (_justify)
            {
                case "center": lead = extra / 2; break;
                case "end": lead = extra; break;
                case "between": if (n > 1) between = extra / (n - 1); break;
                case "around": between = extra / n; lead = between / 2; break;
                case "evenly": between = extra / (n + 1); lead = between; break;
            }
        }

        protected override Size ArrangeOverride(Size fin)
        {
            List<UIElement> kids = Kids();
            if (kids.Count == 0) return fin;
            if (_vertical)
            {
                double content = _gap * (kids.Count - 1);
                foreach (UIElement k in kids) content += k.DesiredSize.Height;
                double lead, between;
                Spread(fin.Height - content, kids.Count, out lead, out between);
                double y = lead;
                foreach (UIElement k in kids)
                {
                    Size d = k.DesiredSize;
                    double w = _align == "stretch" ? fin.Width : Math.Min(d.Width, fin.Width);
                    k.Arrange(new Rect(_align == "stretch" ? 0 : CrossOffset(fin.Width, w), y, w, d.Height));
                    y += d.Height + _gap + between;
                }
                return fin;
            }
            if (_equalMin > 0 && !double.IsInfinity(fin.Width))
            {
                int cols = EqualCols(fin.Width, kids.Count);
                double cw = (fin.Width - _gap * (cols - 1)) / cols, y = 0;
                for (int r = 0; r * cols < kids.Count; r++)
                {
                    double rh = 0;
                    for (int i = r * cols; i < Math.Min(kids.Count, (r + 1) * cols); i++) rh = Math.Max(rh, kids[i].DesiredSize.Height);
                    for (int i = r * cols; i < Math.Min(kids.Count, (r + 1) * cols); i++)
                        kids[i].Arrange(new Rect((i - r * cols) * (cw + _gap), y, cw, rh));
                    y += rh + _gap;
                }
                return fin;
            }
            if (_wrap)
            {
                double x = 0, y = 0, lineH = 0;
                List<UIElement> line = new List<UIElement>();
                foreach (UIElement k in kids)
                {
                    Size d = k.DesiredSize;
                    if (x > 0 && x + _gap + d.Width > fin.Width)
                    {
                        FlushLine(line, y, lineH); y += lineH + _gap; x = 0; lineH = 0; line.Clear();
                    }
                    if (x > 0) x += _gap;
                    k.Arrange(new Rect(x, y, Math.Min(d.Width, fin.Width), d.Height));
                    x += d.Width; lineH = Math.Max(lineH, d.Height); line.Add(k);
                }
                FlushLine(line, y, lineH);
                return fin;
            }
            double tw = _gap * (kids.Count - 1), maxH = 0;
            foreach (UIElement k in kids) { tw += k.DesiredSize.Width; maxH = Math.Max(maxH, k.DesiredSize.Height); }
            double ld, bw;
            Spread(fin.Width - tw, kids.Count, out ld, out bw);
            double cx = ld;
            double rowH = maxH;
            foreach (UIElement k in kids)
            {
                Size d = k.DesiredSize;
                double h = _align == "stretch" ? rowH : d.Height;
                k.Arrange(new Rect(cx, _align == "stretch" ? 0 : CrossOffset(rowH, h), d.Width, h));
                cx += d.Width + _gap + bw;
            }
            return fin;
        }

        private void FlushLine(List<UIElement> line, double y, double lineH)
        {
            if (_align == "stretch" || _align == "start") return;
            foreach (UIElement k in line)
            {
                double dy = CrossOffset(lineH, k.DesiredSize.Height);
                if (dy == 0) continue;
                System.Windows.Vector off = System.Windows.Media.VisualTreeHelper.GetOffset(k);
                k.Arrange(new Rect(off.X, y + dy, k.DesiredSize.Width, k.DesiredSize.Height));
            }
        }
    }
}
