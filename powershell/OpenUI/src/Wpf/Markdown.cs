// Small Markdown subset rendered into TextBlock.Inlines (headings, paragraphs, bullet and
// numbered lists, quotes, fenced code, bold, italic, strike, inline code, links, rules).
// Everything becomes Run.Text: model text is never parsed as XAML or markup of any kind.
// Links raise onLink(url) for http(s) and mailto only; no navigation happens here.
using System;
using System.Collections.Generic;
using System.Text;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Controls;

namespace OpenUI.Wpf
{
    public static class Markdown
    {
        public static void Render(string md, TextBlock target, Theme theme, Action<string> onLink)
        {
            target.Inlines.Clear();
            string[] lines = (md ?? "").Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
            bool first = true;
            List<string> para = new List<string>();
            int i = 0;
            while (i < lines.Length)
            {
                string line = lines[i];
                string t = line.Trim();
                if (t.StartsWith("```", StringComparison.Ordinal))
                {
                    FlushPara(para, target, theme, onLink, ref first);
                    StringBuilder code = new StringBuilder();
                    i++;
                    while (i < lines.Length && !lines[i].Trim().StartsWith("```", StringComparison.Ordinal))
                    {
                        if (code.Length > 0) code.Append('\n');
                        code.Append(lines[i]);
                        i++;
                    }
                    i++;
                    Break(target, ref first);
                    Run r = new Run(code.ToString());
                    r.FontFamily = new FontFamily("Consolas"); r.Background = theme.Sunk; r.FontSize = 12.5;
                    target.Inlines.Add(r);
                    continue;
                }
                if (t == "") { FlushPara(para, target, theme, onLink, ref first); i++; continue; }
                int level = 0;
                while (level < t.Length && level < 6 && t[level] == '#') level++;
                if (level > 0 && level < t.Length && t[level] == ' ')
                {
                    FlushPara(para, target, theme, onLink, ref first);
                    Break(target, ref first);
                    double[] sizes = { 24, 20, 17, 15, 14, 13 };
                    Style st = new Style();
                    st.Size = sizes[level - 1]; st.Bold = true;
                    Inline(t.Substring(level + 1).Trim(), target, theme, onLink, st);
                    i++;
                    continue;
                }
                if (t.Length >= 3 && IsRule(t))
                {
                    FlushPara(para, target, theme, onLink, ref first);
                    Break(target, ref first);
                    Run r = new Run(new string('\u2500', 24)); r.Foreground = theme.Line;
                    target.Inlines.Add(r);
                    i++;
                    continue;
                }
                string item = ListItem(t);
                if (item != null)
                {
                    FlushPara(para, target, theme, onLink, ref first);
                    Break(target, ref first);
                    int indent = line.Length - line.TrimStart().Length;
                    Run bullet = new Run(new string(' ', Math.Min(indent, 12)) + (char.IsDigit(t[0]) ? t.Substring(0, t.IndexOf(' ') + 1) : "\u2022 "));
                    bullet.Foreground = theme.Muted;
                    target.Inlines.Add(bullet);
                    Inline(item, target, theme, onLink, new Style());
                    i++;
                    continue;
                }
                if (t.StartsWith(">", StringComparison.Ordinal))
                {
                    FlushPara(para, target, theme, onLink, ref first);
                    Break(target, ref first);
                    Run bar = new Run("\u2502 "); bar.Foreground = theme.Line;
                    target.Inlines.Add(bar);
                    Style q = new Style(); q.Italic = true; q.Muted = true;
                    Inline(t.Substring(1).Trim(), target, theme, onLink, q);
                    i++;
                    continue;
                }
                para.Add(t);
                i++;
            }
            FlushPara(para, target, theme, onLink, ref first);
        }

        private sealed class Style
        {
            public bool Bold, Italic, Strike, Muted;
            public double Size;
            public Style Copy() { Style s = new Style(); s.Bold = Bold; s.Italic = Italic; s.Strike = Strike; s.Muted = Muted; s.Size = Size; return s; }
        }

        private static bool IsRule(string t)
        {
            char c = t[0];
            if (c != '-' && c != '*' && c != '_') return false;
            foreach (char x in t) if (x != c && x != ' ') return false;
            return t.Replace(" ", "").Length >= 3;
        }

        private static string ListItem(string t)
        {
            if (t.Length > 2 && (t[0] == '-' || t[0] == '*' || t[0] == '+') && t[1] == ' ') return t.Substring(2).Trim();
            int d = 0;
            while (d < t.Length && char.IsDigit(t[d])) d++;
            if (d > 0 && d + 1 < t.Length && (t[d] == '.' || t[d] == ')') && t[d + 1] == ' ') return t.Substring(d + 2).Trim();
            return null;
        }

        private static void Break(TextBlock target, ref bool first)
        {
            if (!first) target.Inlines.Add(new LineBreak());
            first = false;
        }

        private static void FlushPara(List<string> para, TextBlock target, Theme theme, Action<string> onLink, ref bool first)
        {
            if (para.Count == 0) return;
            if (!first) target.Inlines.Add(new LineBreak());
            if (!first) target.Inlines.Add(new LineBreak());
            first = false;
            Inline(string.Join(" ", para.ToArray()), target, theme, onLink, new Style());
            para.Clear();
        }

        private static void Emit(string text, TextBlock target, Theme theme, Style st)
        {
            if (text == "") return;
            Run r = new Run(text);
            if (st.Bold) r.FontWeight = FontWeights.Bold;
            if (st.Italic) r.FontStyle = FontStyles.Italic;
            if (st.Strike) r.TextDecorations = TextDecorations.Strikethrough;
            if (st.Muted) r.Foreground = theme.Muted;
            if (st.Size > 0) r.FontSize = st.Size;
            target.Inlines.Add(r);
        }

        private static bool SafeUrl(string url)
        {
            return url.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || url.StartsWith("https://", StringComparison.OrdinalIgnoreCase)
                || url.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase);
        }

        private static void Inline(string s, TextBlock target, Theme theme, Action<string> onLink, Style st)
        {
            StringBuilder plain = new StringBuilder();
            int i = 0;
            while (i < s.Length)
            {
                char c = s[i];
                int end;
                if (c == '`' && (end = s.IndexOf('`', i + 1)) > i)
                {
                    Emit(plain.ToString(), target, theme, st); plain.Length = 0;
                    Run r = new Run(s.Substring(i + 1, end - i - 1));
                    r.FontFamily = new FontFamily("Consolas"); r.Background = theme.Sunk;
                    target.Inlines.Add(r);
                    i = end + 1; continue;
                }
                if ((c == '*' || c == '_') && i + 1 < s.Length && s[i + 1] == c && (end = s.IndexOf(new string(c, 2), i + 2, StringComparison.Ordinal)) > i + 2)
                {
                    Emit(plain.ToString(), target, theme, st); plain.Length = 0;
                    Style b = st.Copy(); b.Bold = true;
                    Inline(s.Substring(i + 2, end - i - 2), target, theme, onLink, b);
                    i = end + 2; continue;
                }
                if (c == '~' && i + 1 < s.Length && s[i + 1] == '~' && (end = s.IndexOf("~~", i + 2, StringComparison.Ordinal)) > i + 2)
                {
                    Emit(plain.ToString(), target, theme, st); plain.Length = 0;
                    Style x = st.Copy(); x.Strike = true;
                    Inline(s.Substring(i + 2, end - i - 2), target, theme, onLink, x);
                    i = end + 2; continue;
                }
                if ((c == '*' || c == '_') && i + 1 < s.Length && s[i + 1] != ' ' && (c == '*' || i == 0 || !char.IsLetterOrDigit(s[i - 1]))
                    && (end = s.IndexOf(c, i + 1)) > i + 1 && s[end - 1] != ' ')
                {
                    Emit(plain.ToString(), target, theme, st); plain.Length = 0;
                    Style it = st.Copy(); it.Italic = true;
                    Inline(s.Substring(i + 1, end - i - 1), target, theme, onLink, it);
                    i = end + 1; continue;
                }
                if (c == '[')
                {
                    int close = s.IndexOf(']', i + 1);
                    if (close > i && close + 1 < s.Length && s[close + 1] == '(')
                    {
                        int paren = s.IndexOf(')', close + 2);
                        if (paren > close)
                        {
                            Emit(plain.ToString(), target, theme, st); plain.Length = 0;
                            string label = s.Substring(i + 1, close - i - 1);
                            string url = s.Substring(close + 2, paren - close - 2).Trim();
                            Run lr = new Run(label);
                            lr.Foreground = theme.Accent;
                            if (st.Bold) lr.FontWeight = FontWeights.Bold;
                            if (SafeUrl(url) && onLink != null)
                            {
                                Hyperlink h = new Hyperlink(lr);
                                h.Foreground = theme.Accent;
                                h.ToolTip = url;
                                string u = url;
                                h.Click += delegate { onLink(u); };
                                target.Inlines.Add(h);
                            }
                            else
                            {
                                lr.TextDecorations = TextDecorations.Underline;
                                target.Inlines.Add(lr);
                            }
                            i = paren + 1; continue;
                        }
                    }
                }
                plain.Append(c);
                i++;
            }
            Emit(plain.ToString(), target, theme, st);
        }
    }
}
