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
        public Brush Window, Surface, Sunk, Line, Text, Muted, Accent, AccentText, Danger, DangerText;
        public Brush InputBg, Header;
        /// <summary>Button fill for primary buttons and the confirm button (near-black in the light theme, the accent in the dark one).</summary>
        public Brush Primary, PrimaryText, Edge, BarBase, BarHigh;
        public double CardRadius = 8, ButtonRadius = 6, InputRadius = 4, GapScale = 1.0;
        /// <summary>The airy light look: big radii, hairline cards, segmented tabs, segment progress bars, rounded neutral bars.</summary>
        public bool Airy;
        public string MonoFont = "Consolas";
        public string[] SeriesHex = { "#2563EB", "#F59E0B", "#10B981", "#EF4444", "#8B5CF6", "#06B6D4", "#EC4899", "#84CC16" };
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
                    "<Border x:Name=\"bd\" Background=\"Transparent\" BorderBrush=\"Transparent\" BorderThickness=\"0\" CornerRadius=\"9\" Padding=\"16,6,16,6\" Margin=\"0,0,2,0\">" +
                    "<ContentPresenter ContentSource=\"Header\" RecognizesAccessKey=\"False\" TextElement.Foreground=\"{TemplateBinding Foreground}\"/></Border>" +
                    "<ControlTemplate.Triggers>" +
                    "<Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/></Trigger>" +
                    "<Trigger Property=\"IsSelected\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"" + Hx(Text) + "\"/>" +
                    "<Setter TargetName=\"bd\" Property=\"Background\" Value=\"" + Hx(Surface) + "\"/></Trigger>" +
                    "</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>" +
                    "<Style x:Key=\"OuiTabControl\" TargetType=\"{x:Type TabControl}\">" +
                    "<Setter Property=\"Template\"><Setter.Value><ControlTemplate TargetType=\"{x:Type TabControl}\"><DockPanel>" +
                    "<Border DockPanel.Dock=\"Top\" Background=\"#FFDFE2E7\" CornerRadius=\"12\" Padding=\"3\" HorizontalAlignment=\"Left\" Margin=\"0,0,0,14\"><TabPanel IsItemsHost=\"True\" Background=\"Transparent\"/></Border>" +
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

        /// <summary>The default: airy light dashboard look (soft grey canvas, white 16 px cards, one blue accent, near-black numbers).</summary>
        public static Theme Light()
        {
            Theme t = new Theme();
            t.Dark = false; t.Airy = true;
            t.Window = Hex("#EBEDF0"); t.Surface = Hex("#FFFFFF"); t.Sunk = Hex("#F3F4F6"); t.Line = Hex("#E7E9ED");
            t.Text = Hex("#1D2125"); t.Muted = Hex("#8A9099"); t.Accent = Hex("#2F6BFF"); t.AccentText = Hex("#FFFFFF");
            t.Danger = Hex("#E5484D"); t.DangerText = Hex("#FFFFFF"); t.InputBg = Hex("#FFFFFF"); t.Header = Hex("#F3F4F6");
            t.Primary = Hex("#1D2125"); t.PrimaryText = Hex("#FFFFFF"); t.Edge = Hex("#D9DCE1");
            t.BarBase = Hex("#D9DCE1"); t.BarHigh = Hex("#1D2125");
            t.CardRadius = 16; t.ButtonRadius = 10; t.InputRadius = 10; t.GapScale = 1.5;
            t.SeriesHex = new string[] { "#2F6BFF", "#1D2125", "#9AA1AB", "#8FB1FF", "#C7CBD1", "#5B6470", "#B5CBFF", "#3A3F47" };
            t.Build();
            return t;
        }

        public static Theme DarkTheme()
        {
            Theme t = new Theme();
            t.Dark = true;
            t.Window = Hex("#16181D"); t.Surface = Hex("#1F2229"); t.Sunk = Hex("#2A2E37"); t.Line = Hex("#3A3F4B");
            t.Text = Hex("#E8EAED"); t.Muted = Hex("#9AA3B2"); t.Accent = Hex("#3B82F6"); t.AccentText = Hex("#FFFFFF");
            t.Danger = Hex("#EF4444"); t.DangerText = Hex("#FFFFFF"); t.InputBg = Hex("#262A32"); t.Header = Hex("#272B33");
            t.Primary = t.Accent; t.PrimaryText = t.AccentText; t.Edge = t.Line;
            t.CardRadius = 8; t.ButtonRadius = 6; t.InputRadius = 4; t.GapScale = 1.0;
            t.Build();
            return t;
        }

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
            _inputTemplate = (ControlTemplate)XamlReader.Parse(InputXaml.Replace("@R@", InputRadius.ToString(System.Globalization.CultureInfo.InvariantCulture)).Replace("@ACCENT@", acc));
            _pillInputTemplate = (ControlTemplate)XamlReader.Parse(InputXaml.Replace("@R@", "18").Replace("@ACCENT@", acc));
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
                case "success": return Hex(Dark ? "#34D399" : "#15803D");
                case "warning": return Hex(Dark ? "#FBBF24" : "#B45309");
                case "error":
                case "danger": return Hex(Dark ? "#F87171" : "#B91C1C");
                case "info": return Hex(Dark ? "#60A5FA" : "#1D4ED8");
                default: return Muted;
            }
        }

        public Brush ToneBg(string variant)
        {
            switch (variant)
            {
                case "success": return Hex(Dark ? "#12301F" : "#E7F6EC");
                case "warning": return Hex(Dark ? "#3A2E10" : "#FEF3C7");
                case "error":
                case "danger": return Hex(Dark ? "#3B1717" : "#FDE8E8");
                case "info": return Hex(Dark ? "#14263F" : "#E6EFFD");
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
            b.Padding = Airy ? new Thickness(18, 8, 18, 8) : new Thickness(14, 6, 14, 6);
            b.BorderThickness = new Thickness(1);
            b.Cursor = System.Windows.Input.Cursors.Hand;
            b.FontSize = 13;
            if (Airy) b.FontWeight = FontWeights.SemiBold;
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
                b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.Foreground = Airy ? Text : Accent;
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
            c.Padding = Airy ? new Thickness(10, 6, 10, 6) : new Thickness(6, 4, 6, 4);
            c.BorderThickness = new Thickness(1);
            c.VerticalContentAlignment = VerticalAlignment.Center;
            System.Windows.Controls.Primitives.TextBoxBase tb = c as System.Windows.Controls.Primitives.TextBoxBase;
            if (tb != null && (Airy || pill))
            {
                c.Template = pill ? _pillInputTemplate : _inputTemplate;
                HintTextBox h = c as HintTextBox;
                if (h != null) { h.Fill = InputBg; h.FillRadius = pill ? 18 : InputRadius; c.Background = Brushes.Transparent; }
                else c.Background = InputBg;
                if (pill) c.Padding = new Thickness(16, 7, 16, 7);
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
            b.Padding = Airy ? new Thickness(20) : new Thickness(16);
            if (variant == "clear") { b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else if (variant == "sunk") { b.Background = Sunk; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else
            {
                b.Background = Surface; b.BorderBrush = Line; b.BorderThickness = new Thickness(1);
                if (Airy)
                {
                    System.Windows.Media.Effects.DropShadowEffect e = new System.Windows.Media.Effects.DropShadowEffect();
                    e.Color = Colors.Black; e.Opacity = 0.05; e.BlurRadius = 18; e.ShadowDepth = 2; e.Direction = 270;
                    b.Effect = e;
                }
            }
        }

        public TextBlock Label(string text, double size, bool bold, Brush brush)
        {
            TextBlock t = new TextBlock();
            t.Text = text; t.FontSize = size; t.Foreground = brush ?? Text;
            t.TextWrapping = TextWrapping.Wrap;
            if (bold) t.FontWeight = FontWeights.SemiBold;
            return t;
        }
    }
}
