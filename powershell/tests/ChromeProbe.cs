// Test helper for Run-Wpf.ps1: reads the host window's chrome on the WPF thread (compiled by the test only).
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using OpenUI.Wpf;

namespace OpenUI.Tests
{
    public static class ChromeProbe
    {
        private static T Find<T>(DependencyObject d) where T : DependencyObject
        {
            if (d is T) return (T)d;
            foreach (object c in LogicalTreeHelper.GetChildren(d))
            {
                DependencyObject cd = c as DependencyObject;
                if (cd == null) continue;
                T r = Find<T>(cd);
                if (r != null) return r;
            }
            return null;
        }

        private static string Col(Brush b) { SolidColorBrush s = b as SolidColorBrush; return s == null ? "-" : s.Color.ToString(); }

        /// <summary>One entry per tab: "Header|border colour|foreground colour|selected|background".</summary>
        public static string[] Tabs(OpenUIWindow w)
        {
            return WpfHost.Invoke<string[]>(delegate
            {
                w.Win.UpdateLayout();
                TabControl tc = Find<TabControl>(w.Win.Content as DependencyObject);
                List<string> l = new List<string>();
                foreach (object o in tc.Items)
                {
                    TabItem ti = (TabItem)o;
                    ti.ApplyTemplate();
                    Border bd = ti.Template.FindName("bd", ti) as Border;
                    l.Add(ti.Header + "|" + (bd == null ? "none" : Col(bd.BorderBrush)) + "|" + Col(ti.Foreground) + "|" + ti.IsSelected + "|" + (bd == null ? "none" : Col(bd.Background)));
                }
                return l.ToArray();
            });
        }

        public static bool HasScrollBarStyle(OpenUIWindow w)
        {
            return WpfHost.Invoke<bool>(delegate { return w.Win.TryFindResource(typeof(System.Windows.Controls.Primitives.ScrollBar)) is Style; });
        }
    }
}
