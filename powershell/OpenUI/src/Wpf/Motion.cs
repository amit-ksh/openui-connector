// Small visual-only animations: fade + slide-in for controls created while a program streams in, and a
// count-up for Metric numbers. Never changes data: the final text is always the exact evaluated value.
// Tests switch it off with Motion.Enabled = false or the environment variable OPENUI_NO_ANIMATION=1.
using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace OpenUI.Wpf
{
    public static class Motion
    {
        public static bool Enabled = Environment.GetEnvironmentVariable("OPENUI_NO_ANIMATION") != "1";
        public static int EnterMs = 180;
        public static int CountMs = 300;

        /// <summary>Fade and slide a freshly created control in (once; later updates never replay it).</summary>
        public static void Enter(FrameworkElement fe)
        {
            if (!Enabled || fe == null || fe.RenderTransform != Transform.Identity && fe.RenderTransform != null) return;
            TranslateTransform tt = new TranslateTransform(0, 10);
            fe.RenderTransform = tt;
            Duration d = new Duration(TimeSpan.FromMilliseconds(EnterMs));
            CubicEase ease = new CubicEase(); ease.EasingMode = EasingMode.EaseOut;
            DoubleAnimation fade = new DoubleAnimation(0, 1, d); fade.FillBehavior = FillBehavior.Stop;
            DoubleAnimation slide = new DoubleAnimation(10, 0, d); slide.EasingFunction = ease;
            slide.Completed += delegate { fe.RenderTransform = Transform.Identity; };
            fe.BeginAnimation(UIElement.OpacityProperty, fade);
            tt.BeginAnimation(TranslateTransform.YProperty, slide);
        }

        /// <summary>Split "prefix 1,234.5 suffix" into prefix, number text and suffix (false when there is no number).</summary>
        private static bool Split(string text, out string pre, out string num, out string post)
        {
            pre = num = post = "";
            int i = 0;
            while (i < text.Length && !char.IsDigit(text[i]) && text[i] != '-') i++;
            int st = i;
            if (i < text.Length && text[i] == '-') i++;
            if (i >= text.Length || !char.IsDigit(text[i])) return false;
            while (i < text.Length && (char.IsDigit(text[i]) || text[i] == ',')) i++;
            if (i + 1 < text.Length && text[i] == '.' && char.IsDigit(text[i + 1]))
            {
                i++;
                while (i < text.Length && char.IsDigit(text[i])) i++;
            }
            pre = text.Substring(0, st); num = text.Substring(st, i - st); post = text.Substring(i);
            return true;
        }

        /// <summary>Show text in tb; when it is a number (with optional prefix / suffix) count up from the previous value.</summary>
        public static void CountUp(TextBlock tb, string text, Meta m)
        {
            DispatcherTimer old = m.Data.ContainsKey("count") ? m.Data["count"] as DispatcherTimer : null;
            if (old != null) old.Stop();
            string pre, numText, post;
            bool isNum = Split(text, out pre, out numText, out post);
            double from = 0;
            object prev;
            if (m.Data.TryGetValue("countval", out prev)) from = (double)prev;
            double target;
            if (!Enabled || !isNum || !double.TryParse(numText.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out target))
            {
                m.Data.Remove("countval");
                if (tb.Text != text) tb.Text = text;
                return;
            }
            if (m.Data.ContainsKey("counttext") && (string)m.Data["counttext"] == text) { if (tb.Text != text && old == null) tb.Text = text; return; }
            m.Data["counttext"] = text; m.Data["countval"] = target;
            int dec = numText.IndexOf('.') < 0 ? 0 : numText.Length - numText.IndexOf('.') - 1;
            bool group = numText.IndexOf(',') >= 0;
            if (from == target) { tb.Text = text; return; }
            DateTime t0 = DateTime.UtcNow;
            DispatcherTimer t = new DispatcherTimer(DispatcherPriority.Render);
            t.Interval = TimeSpan.FromMilliseconds(16);
            double f0 = from;
            t.Tick += delegate
            {
                double k = (DateTime.UtcNow - t0).TotalMilliseconds / CountMs;
                if (k >= 1) { t.Stop(); tb.Text = text; return; }
                k = 1 - Math.Pow(1 - k, 3);
                double v = f0 + (target - f0) * k;
                tb.Text = pre + v.ToString((group ? "N" : "F") + dec, CultureInfo.InvariantCulture) + post;
            };
            m.Data["count"] = t;
            t.Start();
        }
    }
}
