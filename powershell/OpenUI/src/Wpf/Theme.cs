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
        public readonly ResourceDictionary Resources = new ResourceDictionary();
        private ControlTemplate _buttonTemplate, _switchTemplate;

        private const string Ns = "xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" xmlns:x=\"http://schemas.microsoft.com/winfx/2006/xaml\"";

        private const string ButtonXaml =
            "<ControlTemplate " + Ns + " TargetType=\"{x:Type ButtonBase}\">" +
            "<Border x:Name=\"bd\" Background=\"{TemplateBinding Background}\" BorderBrush=\"{TemplateBinding BorderBrush}\" " +
            "BorderThickness=\"{TemplateBinding BorderThickness}\" CornerRadius=\"6\" Padding=\"{TemplateBinding Padding}\" SnapsToDevicePixels=\"True\">" +
            "<ContentPresenter HorizontalAlignment=\"Center\" VerticalAlignment=\"Center\" RecognizesAccessKey=\"False\"/></Border>" +
            "<ControlTemplate.Triggers>" +
            "<Trigger Property=\"IsMouseOver\" Value=\"True\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.85\"/></Trigger>" +
            "<Trigger Property=\"IsPressed\" Value=\"True\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.65\"/></Trigger>" +
            "<Trigger Property=\"IsEnabled\" Value=\"False\"><Setter TargetName=\"bd\" Property=\"Opacity\" Value=\"0.45\"/></Trigger>" +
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
                string x =
                    "<ResourceDictionary " + Ns + ">" +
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
                    "</DockPanel></ControlTemplate></Setter.Value></Setter></Style>" +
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

        public static Theme Light()
        {
            Theme t = new Theme();
            t.Dark = false;
            t.Window = Hex("#F5F6F8"); t.Surface = Hex("#FFFFFF"); t.Sunk = Hex("#EEF0F3"); t.Line = Hex("#D8DCE2");
            t.Text = Hex("#1B1F24"); t.Muted = Hex("#667085"); t.Accent = Hex("#2563EB"); t.AccentText = Hex("#FFFFFF");
            t.Danger = Hex("#DC2626"); t.DangerText = Hex("#FFFFFF"); t.InputBg = Hex("#FFFFFF"); t.Header = Hex("#F1F3F6");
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
            t.Build();
            return t;
        }

        /// <summary>"Light", "Dark" or "Auto" (Windows AppsUseLightTheme).</summary>
        public static Theme Create(string name)
        {
            if (string.Equals(name, "Dark", StringComparison.OrdinalIgnoreCase)) return DarkTheme();
            if (string.Equals(name, "Light", StringComparison.OrdinalIgnoreCase)) return Light();
            return SystemUsesDark() ? DarkTheme() : Light();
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
            Resources["OuiMuted"] = Muted; Resources["OuiAccent"] = Accent; Resources["OuiLine"] = Line;
            _buttonTemplate = (ControlTemplate)XamlReader.Parse(ButtonXaml);
            _switchTemplate = (ControlTemplate)XamlReader.Parse(SwitchXaml);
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

        private static readonly string[] Series = { "#2563EB", "#F59E0B", "#10B981", "#EF4444", "#8B5CF6", "#06B6D4", "#EC4899", "#84CC16" };
        public Color SeriesColor(int i)
        {
            return (Color)ColorConverter.ConvertFromString(Series[((i % Series.Length) + Series.Length) % Series.Length]);
        }

        // ---- control styling ---------------------------------------------------------

        public void StyleButton(Button b, string variant, bool destructive)
        {
            b.Template = _buttonTemplate;
            b.Padding = new Thickness(14, 6, 14, 6);
            b.BorderThickness = new Thickness(1);
            b.Cursor = System.Windows.Input.Cursors.Hand;
            b.FontSize = 13;
            b.HorizontalAlignment = HorizontalAlignment.Left;
            if (destructive)
            {
                b.Background = Danger; b.BorderBrush = Danger; b.Foreground = DangerText;
            }
            else if (variant == "secondary")
            {
                b.Background = Surface; b.BorderBrush = Line; b.Foreground = Text;
            }
            else if (variant == "tertiary")
            {
                b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.Foreground = Accent;
            }
            else
            {
                b.Background = Accent; b.BorderBrush = Accent; b.Foreground = AccentText;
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

        public void StyleInput(Control c)
        {
            c.Background = InputBg; c.Foreground = Text; c.BorderBrush = Line;
            c.Padding = new Thickness(6, 4, 6, 4);
            c.BorderThickness = new Thickness(1);
            c.VerticalContentAlignment = VerticalAlignment.Center;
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
            b.CornerRadius = new CornerRadius(8);
            b.Padding = new Thickness(16);
            if (variant == "clear") { b.Background = Brushes.Transparent; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else if (variant == "sunk") { b.Background = Sunk; b.BorderBrush = Brushes.Transparent; b.BorderThickness = new Thickness(0); }
            else { b.Background = Surface; b.BorderBrush = Line; b.BorderThickness = new Thickness(1); }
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
