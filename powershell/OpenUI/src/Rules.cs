// Input validation rules (language.md 5.4).
using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    public sealed class Rule
    {
        public string Type;
        public object Arg;
    }

    public static class Rules
    {
        private static readonly Regex EmailRe = new Regex(@"^[^\s@]+@[^\s@]+\.[^\s@]+$");
        private static readonly Regex SchemeRe = new Regex(@"^([A-Za-z][A-Za-z0-9+.\-]*):(.*)$", RegexOptions.Singleline);
        private static readonly string[] SpecialSchemes = new string[] { "http", "https", "ftp", "ws", "wss" };

        /// <summary>{required: true, minLength: 3} -> [{Type, Arg}].</summary>
        public static List<Rule> ParseStructured(object rules)
        {
            List<Rule> o = new List<Rule>();
            OMap m = rules as OMap;
            if (m == null) return o;
            foreach (KeyValuePair<string, object> kv in m)
            {
                object v = kv.Value;
                if (v == null || (v is bool && !(bool)v)) continue;
                Rule r = new Rule();
                r.Type = kv.Key;
                if (!(v is bool && (bool)v)) r.Arg = v;
                o.Add(r);
            }
            return o;
        }

        public static bool IsEmptyValue(object v)
        {
            if (v == null) return true;
            string s = v as string;
            if (s != null) return s.Length == 0;
            List<object> l = v as List<object>;
            if (l != null) return l.Count == 0;
            OMap m = v as OMap;
            if (m != null)
            {
                if (m.Has("value")) return IsEmptyValue(m.Get("value"));
                return m.Count == 0;
            }
            return false;
        }

        private static bool IsUrl(string s)
        {
            Match m = SchemeRe.Match(Ecma.JsTrim(s));
            if (!m.Success) return false;
            string scheme = m.Groups[1].Value.ToLowerInvariant();
            string rest = m.Groups[2].Value;
            if (Array.IndexOf(SpecialSchemes, scheme) >= 0)
            {
                string r = rest.TrimStart('/', '\\');
                string host = r;
                foreach (char sep in new char[] { '/', '?', '#', '\\' })
                {
                    int at = host.IndexOf(sep);
                    if (at >= 0) host = host.Substring(0, at);
                }
                int atSign = host.LastIndexOf('@');
                if (atSign >= 0) host = host.Substring(atSign + 1);
                return host != "" && host.IndexOf(' ') < 0;
            }
            return true;
        }

        /// <summary>Returns an error message, or "" when the value passes every rule.</summary>
        public static string Validate(object value, List<Rule> rules)
        {
            foreach (Rule rule in rules)
            {
                string err = Check(rule.Type, value, rule.Arg);
                if (err != "") return err;
            }
            return "";
        }

        private static string Check(string type, object value, object arg)
        {
            switch (type)
            {
                case "required":
                    {
                        if (IsEmptyValue(value)) return "This field is required";
                        OMap m = value as OMap;
                        if (m != null && m.Count > 0)
                        {
                            bool allBool = true, anyTrue = false;
                            foreach (object v in m.Values())
                            {
                                if (!(v is bool)) allBool = false;
                                else if ((bool)v) anyTrue = true;
                            }
                            if (allBool && !anyTrue) return "At least one option is required";
                        }
                        return "";
                    }
                case "email":
                    if (IsEmptyValue(value)) return "";
                    if (!(value is string) || !EmailRe.IsMatch((string)value)) return "Please enter a valid email";
                    return "";
                case "url":
                    if (IsEmptyValue(value)) return "";
                    if (!(value is string) || !IsUrl((string)value)) return "Please enter a valid URL";
                    return "";
                case "numeric":
                    if (IsEmptyValue(value)) return "";
                    if (value is double && !double.IsNaN((double)value)) return "";
                    if (value is string && !double.IsNaN(Ecma.ParseFloat((string)value)) && ((string)value).Trim() != "") return "";
                    return "Must be a number";
                case "min":
                case "max":
                    {
                        if (IsEmptyValue(value)) return "";
                        double n = value is double ? (double)value : Ecma.ParseFloat(Ecma.ToJsString(value));
                        if (double.IsNaN(n)) return "";
                        double lim = Ecma.JsNumber(arg);
                        if (type == "min") return n >= lim ? "" : "Must be at least " + Ecma.NumberToString(lim);
                        return n <= lim ? "" : "Must be no more than " + Ecma.NumberToString(lim);
                    }
                case "minLength":
                case "maxLength":
                    {
                        if (IsEmptyValue(value) || !(value is string)) return "";
                        double lim = Ecma.JsNumber(arg);
                        int len = ((string)value).Length;
                        if (type == "minLength") return len >= lim ? "" : "Must be at least " + Ecma.NumberToString(lim) + " characters";
                        return len <= lim ? "" : "Must be no more than " + Ecma.NumberToString(lim) + " characters";
                    }
                case "pattern":
                    {
                        if (IsEmptyValue(value) || !(value is string) || !(arg is string)) return "";
                        Regex re;
                        try { re = new Regex((string)arg); }
                        catch (ArgumentException) { return ""; }
                        return re.IsMatch((string)value) ? "" : "Invalid format";
                    }
            }
            return "";
        }
    }
}
