// Clean modern theme built in code: one palette (light or dark), brushes, a rounded button
// template and a switch template. The two XAML snippets below are constant strings of this
// library; model text is NEVER parsed as XAML anywhere in the renderer.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;

namespace OpenUI.Wpf
{
    public sealed class Theme
    {
        public bool Dark;
        // Design tokens (powershell/OpenUI/design/tokens.json; a test keeps these equal to the file).
        public Brush Window, Surface, Sunk, Line, Text, Muted, TextTertiary;
        public Brush Accent, Primary, AccentHover, PrimaryText, AccentSubtle, AccentInk;
        public Brush Success, SuccessSubtle, Warning, WarningSubtle, Danger, DangerSubtle, DangerText;
        public Brush Focus, ChartMuted, ChartStrong, Gridline;
        /// <summary>Compat names: AccentText = text on the accent fill, InputBg = surface, Header = surface-muted, Edge = border.</summary>
        public Brush AccentText, InputBg, Header, Edge, BarBase, BarHigh;
        public double CardRadius = 12, ButtonRadius = 6, InputRadius = 6;
        /// <summary>Both themes use the same design system; kept as a flag for code that still branches on it.</summary>
        public bool Airy = true;
        public string MonoFont = "Consolas";
        public FontFamily FontText = new FontFamily("Segoe UI"), FontDisplay = new FontFamily("Segoe UI"), FontMono = new FontFamily("Consolas");
        public string[] SeriesHex = new string[6];
        public readonly ResourceDictionary Resources = new ResourceDictionary();
        public ControlTemplate ProgressTemplate;
        private ControlTemplate _buttonTemplate, _pillTemplate, _switchTemplate, _inputTemplate, _pillInputTemplate;

        private const string Ns = "xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" xmlns:x=\"http://schemas.microsoft.com/winfx/2006/xaml\"";

        private const string ButtonXaml =
            "<ControlTemplate " + Ns + " TargetType=\"{x:Type ButtonBase}\">" +
            "<Border x:Name=\"bd\" Background=\"{TemplateBinding Background}\" BorderBrush=\"{TemplateBinding BorderBrush}\" " +
            "BorderThickness=\"{TemplateBinding BorderThickness}\" CornerRadius=\"@R@\" Padding=\"{TemplateBinding Padding}\" SnapsToDevicePixels=\"True\">" +
            "<ContentPresenter HorizontalAlignment=\"Center\" VerticalAlignment=\"Center\" RecognizesAccessKey=\"False\"/></Border>" +
            "<ControlTemplate.Triggers>" +
            "<Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.85\"/></Trigger>" +
            "<Trigger Property=\"IsPressed\" Value=\"True\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.65\"/></Trigger>" +
            "<Trigger Property=\"IsEnabled\" Value=\"False\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.45\"/></Trigger>" +
            "</ControlTemplate.Triggers></ControlTemplate>";

        private const string InputXaml =
            "<ControlTemplate " + Ns + " TargetType=\"{x:Type TextBoxBase}\">" +
            "<Border x:Name=\"bd\" Background=\"{TemplateBinding Background}\" BorderBrush=\"{TemplateBinding BorderBrush}\" " +
            "BorderThickness=\"{TemplateBinding BorderThickness}\" CornerRadius=\"@R@\" SnapsToDevicePixels=\"True\">" +
            "<ScrollViewer x:Name=\"PART_ContentHost\" Focusable=\"False\" HorizontalScrollBarVisibility=\"Hidden\" VerticalScrollBarVisibility=\"Hidden\" Margin=\"{TemplateBinding Padding}\"/></Border>" +
            "<ControlTemplate.Triggers>" +
            "<Trigger Property=\"IsKeyboardFocused\" Value=\"True\"><Setter TargetName=\"bd\" Property=\"BorderBrush\" Value=\"@ACCENT@\"/></Trigger>" +
            "<Trigger Property=\"IsEnabled\" Value=\"False\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.5\"/></Trigger>" +
            "</ControlTemplate.Triggers></ControlTemplate>";

        // Background = track (off), BorderBrush = track (on), Foreground = label.
        private const string SwitchXaml =
            "<ControlTemplate " + Ns + " TargetType=\"{x:Type ToggleButton}\">" +
            "<StackPanel Orientation=\"Horizontal\" Background=\"Transparent\">" +
            "<Border x:Name=\"track\" Width=\"36\" Height=\"20\" CornerRadius=\"10\" Background=\"{TemplateBinding Background}\" VerticalAlignment=\"Center\">" +
            "<Ellipse x:Name=\"knob\" Width=\"14\" Height=\"14\" Fill=\"White\" HorizontalAlignment=\"Left\" Margin=\"3,0,3,0\"/></Border>" +
            "<ContentPresenter Margin=\"8,0,0,0\" VerticalAlignment=\"Center\" RecognizesAccessKey=\"False\"/></StackPanel>" +
            "<ControlTemplate.Triggers>" +
            "<Trigger Property=\"IsChecked\" Value=\"True\">" +
            "<Setter TargetName=\"track\" Property=\"Background\" Value=\"{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}\"/>" +
            "<Setter TargetName=\"knob\" Property=\"HorizontalAlignment\" Value=\"Right\"/></Trigger>" +
            "<Trigger Property=\"IsEnabled\" Value=\"False\"><Setter Property=\"Opacity\" Value=\"0.5\"/></Trigger>" +
            "</ControlTemplate.Triggers></ControlTemplate>";

        private static string Hx(Brush b) { return ((SolidColorBrush)b).Color.ToString(); }
        private ResourceDictionary _chrome;

        /// <summary>
        /// Styles for the window chrome in this theme: flat tab headers with an accent underline
        /// (keys OuiTabControl, OuiTabItem) and thin scrollbars (implicit ScrollBar style).
        /// Constant XAML of this library with theme colours substituted; never model text.
        /// </summary>
        public ResourceDictionary ChromeResources
        {
            get
            {
                if (_chrome != null) return _chrome;
                string thumb = Hx(Dark ? Hex("#5A6172") : Hex("#B4BAC6"));
                string tabs;
                if (Airy)
                {
                    // segmented control: a soft track with a white pill under the selected tab
                    tabs =
                    "<Style x:Key=\"OuiTabItem\" TargetType=\"{x:Type TabItem}\">" +
                    "<Setter Property=\"Foreground\" Value=\"" + Hx(Muted) + "\"/>" +
                    "<Setter Property=\"FontSize\" Value=\"13\"/><Setter Property=\"FontWeight\" Value=\"SemiBold\"/>" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type TabItem}\">" +
                    "<Border x:Name=\"bd\" Background=\"Transparent\" BorderBrush=\"Transparent\" BorderThickness=\"0\" CornerRadius=\"15\" Padding=\"16,6,16,6\" Margin=\"0,0,2,0\">" +
                    "<ContentPresenter ContentSource=\"Header\" RecognizesAccessKey=\"False\" TextElement.Foreground=\"{TemplateBinding Foreground}\"/></Border>" +
                    "<ControlTemplate.Triggers>" +
                    "<Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/></Trigger>" +
                    "<Trigger Property=\"IsSelected\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/>" +
                    "<Setter TargetName=\"bd\" Property=\"Background\" Value=\"" + Hx(Surface) + "\"/></Trigger>" +
                    "</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>" +
                    "<Style x:Key=\"OuiTabControl\" TargetType=\"{x:Type TabControl}\">" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type TabControl}\"><DockPanel>" +
                    "<Border DockPanel.Dock=\"Top\" Background=\"" + Hx(Sunk) + "\" BorderBrush=\"" + Hx(Line) + "\" BorderThickness=\"1\" CornerRadius=\"18\" Padding=\"3\" HorizontalAlignment=\"Left\" Margin=\"0,0,0,14\"><TabPanel IsItemsHost=\"True\" Background=\"Transparent\"/></Border>" +
                    "<Border Background=\"{TemplateBinding Background}\"><ContentPresenter ContentSource=\"SelectedContent\"/></Border>" +
                    "</DockPanel></ControlTemplate></Setter.Value></Setter></Style>";
                }
                else tabs =
                    "<Style x:Key=\"OuiTabItem\" TargetType=\"{x:Type TabItem}\">" +
                    "<Setter Property=\"Foreground\" Value=\"" + Hx(Muted) + "\"/>" +
                    "<Setter Property=\"FontSize\" Value=\"13\"/>" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type TabItem}\">" +
                    "<Border x:Name=\"bd\" Background=\"Transparent\" BorderBrush=\"Transparent\" BorderThickness=\"0,0,0,2\" Padding=\"14,7,14,7\" Margin=\"0,0,2,0\">" +
                    "<ContentPresenter ContentSource=\"Header\" RecognizesAccessKey=\"False\" TextElement.Foreground=\"{TemplateBinding Foreground}\"/></Border>" +
                    "<ControlTemplate.Triggers>" +
                    "<Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/></Trigger>" +
                    "<Trigger Property=\"IsSelected\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/>" +
                    "<Setter TargetName=\"bd\" Property=\"BorderBrush\" Value=\"" + Hx(Accent) + "\"/></Trigger>" +
                    "</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>" +
                    "<Style x:Key=\"OuiTabControl\" TargetType=\"{x:Type TabControl}\">" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type TabControl}\"><DockPanel>" +
                    "<Border DockPanel.Dock=\"Top\" BorderBrush=\"" + Hx(Line) + "\" BorderThickness=\"0,0,0,1\"><TabPanel IsItemsHost=\"True\" Background=\"Transparent\"/></Border>" +
                    "<Border Background=\"{TemplateBinding Background}\"><ContentPresenter ContentSource=\"SelectedContent\"/></Border>" +
                    "</DockPanel></ControlTemplate></Setter.Value></Setter></Style>";
                string x =
                    "<ResourceDictionary " + Ns + ">" + tabs +
                    "<ControlTemplate x:Key=\"OuiThumbT\" TargetType=\"{x:Type Thumb}\"><Border x:Name=\"t\" Background=\"" + thumb + "\" CornerRadius=\"3\" Margin=\"2\"/>" +
                    "<ControlTemplate.Triggers><Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter TargetName=\"t\" Property=\"Background\" Value=\"" + Hx(Muted) + "\"/></Trigger></ControlTemplate.Triggers></ControlTemplate>" +
                    "<ControlTemplate x:Key=\"OuiPageT\" TargetType=\"{x:Type RepeatButton}\"><Border Background=\"Transparent\"/></ControlTemplate>" +
                    "<Style TargetType=\"{x:Type ScrollBar}\"><Setter Property=\"Background\" Value=\"Transparent\"/>" +
                    "<Setter Property=\"Width\" Value=\"10\"/><Setter Property=\"MinWidth\" Value=\"10\"/>" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type ScrollBar}\"><Grid Background=\"Transparent\">" +
                    "<Track x:Name=\"PART_Track\" IsDirectionReversed=\"True\">" +
                    "<Track.DecreaseRepeatButton><RepeatButton Command=\"{x:Static ScrollBar.PageUpCommand}\" Template=\"{StaticResource OuiPageT}\"/></Track.DecreaseRepeatButton>" +
                    "<Track.IncreaseRepeatButton><RepeatButton Command=\"{x:Static ScrollBar.PageDownCommand}\" Template=\"{StaticResource OuiPageT}\"/></Track.IncreaseRepeatButton>" +
                    "<Track.Thumb><Thumb Template=\"{StaticResource OuiThumbT}\"/></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter>" +
                    "<Style.Triggers><Trigger Property=\"Orientation\" Value=\"Horizontal\"><Setter Property=\"Width\" Value=\"Auto\"/><Setter Property=\"MinWidth\" Value=\"0\"/>" +
                    "<Setter Property=\"Height\" Value=\"10\"/><Setter Property=\"MinHeight\" Value=\"10\"/>" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type ScrollBar}\"><Grid Background=\"Transparent\">" +
                    "<Track x:Name=\"PART_Track\" IsDirectionReversed=\"False\">" +
                    "<Track.DecreaseRepeatButton><RepeatButton Command=\"{x:Static ScrollBar.PageLeftCommand}\" Template=\"{StaticResource OuiPageT}\"/></Track.DecreaseRepeatButton>" +
                    "<Track.IncreaseRepeatButton><RepeatButton Command=\"{x:Static ScrollBar.PageRightCommand}\" Template=\"{StaticResource OuiPageT}\"/></Track.IncreaseRepeatButton>" +
                    "<Track.Thumb><Thumb Template=\"{StaticResource OuiThumbT}\"/></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter>" +
                    "</Trigger></Style.Triggers></Style>" +
                    "</ResourceDictionary>";
                _chrome = (ResourceDictionary)XamlReader.Parse(x);
                return _chrome;
            }
        }

        public static Brush Hex(string hex)
        {
            Color c = (Color)ColorConverter.ConvertFromString(hex);
            SolidColorBrush b = new SolidColorBrush(c);
            b.Freeze();
            return b;
        }

        // token order: canvas surface surface-muted border text text-secondary text-tertiary accent accent-strong accent-hover
        // on-accent accent-subtle accent-text success success-subtle warning warning-subtle danger danger-subtle on-danger
        // focus-ring chart-muted chart-strong gridline data-1..data-6
        public static readonly string[] TokenNames = { "canvas", "surface", "surface-muted", "border", "text", "text-secondary", "text-tertiary",
            "accent", "accent-strong", "accent-hover", "on-accent", "accent-subtle", "accent-text", "success", "success-subtle", "warning",
            "warning-subtle", "danger", "danger-subtle", "on-danger", "focus-ring", "chart-muted", "chart-strong", "gridline",
            "data-1", "data-2", "data-3", "data-4", "data-5", "data-6" };
        private static readonly string[] LightHex = { "#F2F4F7", "#FFFFFF", "#F7F8FA", "#E4E7EC", "#101828", "#475467", "#667085",
            "#2F6BFF", "#2A62F0", "#1F52D6", "#FFFFFF", "#EAF0FF", "#1D4ED8", "#067647", "#ECFDF3", "#B54708",
            "#FFFAEB", "#B42318", "#FEF3F2", "#FFFFFF", "#2F6BFF", "#5B86F0", "#1D4ED8", "#EAECF0",
            "#2F6BFF", "#DC6803", "#079455", "#6938EF", "#C11574", "#667085" };
        private static readonly string[] DarkHex = { "#0C0E12", "#15181E", "#1B1F27", "#2A2F3A", "#F2F4F7", "#A6AEBB", "#8891A0",
            "#5B8CFF", "#5B8CFF", "#7AA2FF", "#0C0E12", "#18233F", "#84ADFF", "#47CD89", "#0F2A1F", "#FEC84B",
            "#2E2410", "#F97066", "#32161A", "#0C0E12", "#84ADFF", "#5E82E0", "#A9C4FF", "#262B35",
            "#5B8CFF", "#F79009", "#32D583", "#A48AFB", "#F670C7", "#98A2B3" };

        /// <summary>The hex value of a design token in this theme (null for unknown names). Used by the drift test.</summary>
        public string TokenHex(string name)
        {
            int i = Array.IndexOf(TokenNames, name);
            return i < 0 ? null : (Dark ? DarkHex : LightHex)[i];
        }

        private static Theme Make(bool dark)
        {
            Theme t = new Theme();
            t.Dark = dark;
            string[] h = dark ? DarkHex : LightHex;
            Brush[] b = new Brush[h.Length];
            for (int i = 0; i < h.Length; i++) b[i] = Hex(h[i]);
            t.Window = b[0]; t.Surface = b[1]; t.Sunk = b[2]; t.Line = b[3]; t.Text = b[4]; t.Muted = b[5]; t.TextTertiary = b[6];
            t.Accent = b[7]; t.Primary = b[8]; t.AccentHover = b[9]; t.PrimaryText = b[10]; t.AccentSubtle = b[11]; t.AccentInk = b[12];
            t.Success = b[13]; t.SuccessSubtle = b[14]; t.Warning = b[15]; t.WarningSubtle = b[16]; t.Danger = b[17]; t.DangerSubtle = b[18]; t.DangerText = b[19];
            t.Focus = b[20]; t.ChartMuted = b[21]; t.ChartStrong = b[22]; t.Gridline = b[23];
            t.SeriesHex = new string[] { h[24], h[25], h[26], h[27], h[28], h[29] };
            t.AccentText = t.PrimaryText; t.InputBg = t.Surface; t.Header = t.Sunk; t.Edge = t.Line; t.BarBase = t.ChartMuted; t.BarHigh = t.ChartStrong;
            t.CardRadius = 12; t.ButtonRadius = 6; t.InputRadius = 6;
            t.PickFonts();
            t.Build();
            return t;
        }

        private void PickFonts()
        {
            bool vt = false, vd = false, cm = false;
            try
            {
                foreach (FontFamily f in Fonts.SystemFontFamilies)
                {
                    string n = f.Source;
                    if (n == "Segoe UI Variable Text") vt = true; else if (n == "Segoe UI Variable Display") vd = true; else if (n == "Cascadia Mono") cm = true;
                }
            }
            catch (Exception) { }
            FontText = new FontFamily(vt ? "Segoe UI Variable Text, Segoe UI" : "Segoe UI");
            FontDisplay = new FontFamily(vd ? "Segoe UI Variable Display, Segoe UI" : "Segoe UI");
            MonoFont = cm ? "Cascadia Mono" : "Consolas";
            FontMono = new FontFamily(cm ? "Cascadia Mono, Consolas" : "Consolas");
        }

        public static Theme Light() { return Make(false); }
        public static Theme DarkTheme() { return Make(true); }

        /// <summary>"Light" (default), "Dark", or "Auto" (follows the Windows AppsUseLightTheme setting).</summary>
        public static Theme Create(string name)
        {
            if (string.Equals(name, "Dark", StringComparison.OrdinalIgnoreCase)) return DarkTheme();
            if (string.Equals(name, "Light", StringComparison.OrdinalIgnoreCase)) return Light();
            if (string.Equals(name, "Auto", StringComparison.OrdinalIgnoreCase)) return SystemUsesDark() ? DarkTheme() : Light();
            return Light();
        }

        public static bool SystemUsesDark()
        {
            try
            {
                object v = Microsoft.Win32.Registry.GetValue(
                    "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "AppsUseLightTheme", 1);
                return v is int && (int)v == 0;
            }
            catch (Exception) { return false; }
        }

        private void Build()
        {
            Resources["OuiWindow"] = Window; Resources["OuiSurface"] = Surface; Resources["OuiText"] = Text;
            Resources["OuiMuted"] = Muted; Resources["OuiPrimary"] = Primary; Resources["OuiAccent"] = Accent; Resources["OuiLine"] = Line;
            string acc = Hx(Accent);
            _buttonTemplate = (ControlTemplate)XamlReader.Parse(ButtonXaml.Replace("@R@", ButtonRadius.ToString(System.Globalization.CultureInfo.InvariantCulture)));
            _pillTemplate = (ControlTemplate)XamlReader.Parse(ButtonXaml.Replace("@R@", "18"));
            _inputTemplate = (ControlTemplate)XamlReader.Parse(InputXaml.Replace("@R@", InputRadius.ToString(System.Globalization.CultureInfo.InvariantCulture)).Replace("@ACCENT@", Hx(Focus)));
            _pillInputTemplate = (ControlTemplate)XamlReader.Parse(InputXaml.Replace("@R@", "18").Replace("@ACCENT@", Hx(Focus)));
            _switchTemplate = (ControlTemplate)XamlReader.Parse(SwitchXaml);
            ProgressTemplate = (ControlTemplate)XamlReader.Parse(
                "<ControlTemplate " + Ns + " TargetType=\"{x:Type ProgressBar}\"><Grid>" +
                "<Border x:Name=\"PART_Track\" Background=\"{TemplateBinding Background}\" CornerRadius=\"3\"/>" +
                "<Border x:Name=\"PART_Indicator\" Background=\"{TemplateBinding Foreground}\" CornerRadius=\"3\" HorizontalAlignment=\"Left\"/>" +
                "</Grid></ControlTemplate>");
        }

        // ---- palette helpers ---------------------------------------------------------

        public Brush Tone(string variant)
        {
            switch (variant)
            {
                case "success": return Success;
                case "warning": return Warning;
                case "error":
                case "danger": return Danger;
                case "info": return AccentInk;
                default: return Muted;
            }
        }

        public Brush ToneBg(string variant)
        {
            switch (variant)
            {
                case "success": return SuccessSubtle;
                case "warning": return WarningSubtle;
                case "error":
                case "danger": return DangerSubtle;
                case "info": return AccentSubtle;
                default: return Sunk;
            }
        }

        public Color SeriesColor(int i)
        {
            return (Color)ColorConverter.ConvertFromString(SeriesHex[((i % SeriesHex.Length) + SeriesHex.Length) % SeriesHex.Length]);
        }

        // ---- control styling ---------------------------------------------------------

        public void StyleButton(Button b, string variant, bool destructive) { StyleButton(b, variant, destructive, false); }

        /// <summary>Buttons in the theme; pill = fully rounded (the host's Send / Stop).</summary>
        public void StyleButton(Button b, string variant, bool destructive, bool pill)
        {
            b.Template = pill ? _pillTemplate : _buttonTemplate;
            b.Padding = new Thickness(16, 0, 16, 0); b.MinHeight = 40; b.MinWidth = 72; b.VerticalAlignment = VerticalAlignment.Center;
            b.BorderThickness = new Thickness(1);
            b.Cursor = System.Windows.Input.Cursors.Hand;
            b.FontSize = 14; b.FontFamily = FontText; b.FontWeight = FontWeights.SemiBold;
            b.HorizontalAlignment = HorizontalAlignment.Left;
            if (destructive)
            {
                b.Background = Danger; b.BorderBrush = Danger; b.Foreground = DangerText;
            }
            else if (variant == "secondary")
            {
                b.Background = Surface; b.BorderBrush = Edge; b.Foreground = Text;
            }
            else if (variant == "tertiary")
            {
                b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.Foreground = AccentInk;
            }
            else
            {
                b.Background = Primary; b.BorderBrush = Primary; b.Foreground = PrimaryText;
            }
        }

        public void StyleSwitch(System.Windows.Controls.Primitives.ToggleButton t)
        {
            t.Template = _switchTemplate;
            t.Background = Hex(Dark ? "#4B5160" : "#C5CAD3");
            t.BorderBrush = Accent;
            t.Foreground = Text;
            t.Cursor = System.Windows.Input.Cursors.Hand;
        }

        public void StyleInput(Control c) { StyleInput(c, false); }

        public void StyleInput(Control c, bool pill)
        {
            c.Foreground = Text; c.BorderBrush = Airy ? Edge : Line;
            c.Padding = new Thickness(12, 8, 12, 8); c.FontSize = 14; c.FontFamily = FontText;
            if (!(c is TextBox && ((TextBox)c).AcceptsReturn)) c.MinHeight = 40;
            if (!pill && c is TextBox && !((TextBox)c).AcceptsReturn) { c.MinWidth = 280; c.MaxWidth = 520; c.HorizontalAlignment = HorizontalAlignment.Left; }
            c.BorderThickness = new Thickness(1);
            c.VerticalContentAlignment = VerticalAlignment.Center;
            System.Windows.Controls.Primitives.TextBoxBase tb = c as System.Windows.Controls.Primitives.TextBoxBase;
            if (tb != null && (Airy || pill))
            {
                c.Template = pill ? _pillInputTemplate : _inputTemplate;
                HintTextBox h = c as HintTextBox;
                if (h != null) { h.Fill = InputBg; h.FillRadius = pill ? 18 : InputRadius; c.Background = Brushes.Transparent; }
                else c.Background = InputBg;
                if (pill) c.Padding = new Thickness(18, 9, 18, 9);
            }
            else c.Background = InputBg;
        }

        public void StyleText(Control c) { c.Foreground = Text; }

        public Border Card(string variant)
        {
            Border b = new Border();
            StyleCard(b, variant);
            return b;
        }

        public void StyleCard(Border b, string variant)
        {
            b.Effect = null;
            b.CornerRadius = new CornerRadius(CardRadius);
            b.Padding = new Thickness(24);
            if (variant == "clear") { b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else if (variant == "sunk") { b.Background = Sunk; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else
            {
                b.Background = Surface; b.BorderBrush = Line; b.BorderThickness = new Thickness(1);
                if (Airy)
                {
                    System.Windows.Media.Effects.DropShadowEffect e = new System.Windows.Media.Effects.DropShadowEffect();
                    e.Color = (Color)ColorConverter.ConvertFromString("#101828"); e.Opacity = 0.06; e.BlurRadius = 12; e.ShadowDepth = 1; e.Direction = 270;
                    b.Effect = e;
                }
            }
        }

        public TextBlock Label(string text, double size, bool bold, Brush brush)
        {
            TextBlock t = new TextBlock();
            t.Text = text; t.FontSize = size; t.Foreground = brush ?? Text; t.FontFamily = FontText;
            t.TextWrapping = TextWrapping.Wrap;
            if (bold) t.FontWeight = FontWeights.SemiBold;
            return t;
        }
    }
}
