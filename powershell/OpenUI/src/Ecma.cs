// ECMAScript value semantics required by OpenUI Lang (language.md 3.1): coercion,
// loose equality and number formatting follow ECMA-262, so every number-to-string,
// comparison and truthiness check in the core goes through this file.
// Values are: null, bool, double, string, List<object> (array), OMap (object).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    public static class Ecma
    {
        private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
        private static readonly Regex DecimalRe = new Regex(@"^[+-]?(?:[0-9]+\.?[0-9]*(?:[eE][+-]?[0-9]+)?|\.[0-9]+(?:[eE][+-]?[0-9]+)?)$");
        private static readonly Regex HexRe = new Regex(@"^0[xX][0-9a-fA-F]+$");
        private static readonly Regex BinRe = new Regex(@"^0[bB][01]+$");
        private static readonly Regex OctRe = new Regex(@"^0[oO][0-7]+$");
        private static readonly Regex ParseFloatRe = new Regex(@"^[+-]?(?:Infinity|[0-9]+\.?[0-9]*(?:[eE][+-]?[0-9]+)?|\.[0-9]+(?:[eE][+-]?[0-9]+)?)");

        public static bool IsNumber(object v) { return v is double; }
        public static bool IsString(object v) { return v is string; }

        private static bool IsJsSpace(char c)
        {
            return c == '\uFEFF' || (c != '\u0085' && char.IsWhiteSpace(c));
        }

        public static string JsTrim(string s)
        {
            int a = 0, b = s.Length;
            while (a < b && IsJsSpace(s[a])) a++;
            while (b > a && IsJsSpace(s[b - 1])) b--;
            return s.Substring(a, b - a);
        }

        /// <summary>Parse a decimal literal that already matched the numeric grammar.</summary>
        public static double ParseDecimal(string t)
        {
            try
            {
                return double.Parse(t, NumberStyles.Float, Inv);
            }
            catch (OverflowException)
            {
                return t.StartsWith("-") ? double.NegativeInfinity : double.PositiveInfinity;
            }
        }

        private static double ParseRadix(string digits, int radix)
        {
            double n = 0;
            for (int i = 0; i < digits.Length; i++) n = n * radix + Json.HexVal(digits[i]);
            return n;
        }

        /// <summary>ECMA-262 StringToNumber. Returns NaN when the text is not numeric.</summary>
        public static double StringToNumber(string s)
        {
            string t = JsTrim(s);
            if (t == "") return 0.0;
            if (t == "Infinity" || t == "+Infinity") return double.PositiveInfinity;
            if (t == "-Infinity") return double.NegativeInfinity;
            if (DecimalRe.IsMatch(t)) return ParseDecimal(t);
            if (HexRe.IsMatch(t)) return ParseRadix(t.Substring(2), 16);
            if (BinRe.IsMatch(t)) return ParseRadix(t.Substring(2), 2);
            if (OctRe.IsMatch(t)) return ParseRadix(t.Substring(2), 8);
            return double.NaN;
        }

        /// <summary>Number(v), NaN kept.</summary>
        public static double JsNumber(object v)
        {
            if (v == null) return 0.0;
            if (v is double) return (double)v;
            if (v is bool) return (bool)v ? 1.0 : 0.0;
            if (v is string) return StringToNumber((string)v);
            if (v is List<object>) return StringToNumber(ToJsString(v));
            return double.NaN;
        }

        /// <summary>OpenUI toNumber: number, numeric string or 0, true is 1, else 0. Never NaN.</summary>
        public static double ToNumber(object v)
        {
            if (v is double) return (double)v;
            if (v is string)
            {
                double n = StringToNumber((string)v);
                return double.IsNaN(n) ? 0.0 : n;
            }
            if (v is bool) return (bool)v ? 1.0 : 0.0;
            return 0.0;
        }

        /// <summary>JavaScript parseFloat: the longest numeric prefix, else NaN.</summary>
        public static double ParseFloat(string s)
        {
            string t = JsTrim(s);
            Match m = ParseFloatRe.Match(t);
            if (!m.Success) return double.NaN;
            string txt = m.Value;
            if (txt.EndsWith("Infinity")) return txt.StartsWith("-") ? double.NegativeInfinity : double.PositiveInfinity;
            return ParseDecimal(txt);
        }

        /// <summary>JavaScript ToBoolean.</summary>
        public static bool Truthy(object v)
        {
            if (v == null) return false;
            if (v is bool) return (bool)v;
            if (v is double) { double f = (double)v; return !(f == 0.0 || double.IsNaN(f)); }
            if (v is string) return ((string)v).Length != 0;
            return true;
        }

        /// <summary>ECMA-262 Number::toString(10): shortest round-trip digits, JS exponent rules.</summary>
        public static string NumberToString(double x)
        {
            if (double.IsNaN(x)) return "NaN";
            if (x == 0.0) return "0";
            if (double.IsInfinity(x)) return x > 0 ? "Infinity" : "-Infinity";
            bool neg = x < 0;
            double ax = Math.Abs(x);
            string sci = null;
            for (int p = 0; p < 17; p++)
            {
                sci = ax.ToString("E" + p, Inv);
                if (double.Parse(sci, NumberStyles.Float, Inv) == ax) break;
            }
            // sci looks like d.dddE+xxx
            int epos = sci.IndexOf('E');
            string mant = sci.Substring(0, epos);
            int exp10 = int.Parse(sci.Substring(epos + 1), NumberStyles.AllowLeadingSign, Inv);
            string digits = mant.Replace(".", "");
            digits = digits.TrimEnd('0');
            if (digits.Length == 0) digits = "0";
            int k = digits.Length;
            int n = exp10 + 1;
            string o;
            if (k <= n && n <= 21) o = digits + new string('0', n - k);
            else if (0 < n && n <= 21) o = digits.Substring(0, n) + "." + digits.Substring(n);
            else if (-6 < n && n <= 0) o = "0." + new string('0', -n) + digits;
            else
            {
                int e = n - 1;
                string es = (e >= 0 ? "+" : "-") + Math.Abs(e).ToString(Inv);
                o = k == 1 ? digits + "e" + es : digits.Substring(0, 1) + "." + digits.Substring(1) + "e" + es;
            }
            return neg ? "-" + o : o;
        }

        /// <summary>String(v) for OpenUI values.</summary>
        public static string ToJsString(object v)
        {
            if (v == null) return "null";
            if (v is bool) return (bool)v ? "true" : "false";
            if (v is double) return NumberToString((double)v);
            if (v is string) return (string)v;
            List<object> list = v as List<object>;
            if (list != null)
            {
                StringBuilder sb = new StringBuilder();
                for (int i = 0; i < list.Count; i++)
                {
                    if (i > 0) sb.Append(',');
                    if (list[i] != null) sb.Append(ToJsString(list[i]));
                }
                return sb.ToString();
            }
            return "[object Object]";
        }

        /// <summary>String(v) with null and undefined shown as the empty string.</summary>
        public static string ToJsStringOrEmpty(object v)
        {
            return v == null ? "" : ToJsString(v);
        }

        /// <summary>JavaScript strict equality (===): identity for containers.</summary>
        public static bool StrictEquals(object a, object b)
        {
            if (a == null || b == null) return a == null && b == null;
            if (a is double && b is double) return (double)a == (double)b;
            if (a is string && b is string) return (string)a == (string)b;
            if (a is bool && b is bool) return (bool)a == (bool)b;
            return ReferenceEquals(a, b);
        }

        private static int Category(object v)
        {
            if (v == null) return 0;
            if (v is bool) return 1;
            if (v is double) return 2;
            if (v is string) return 3;
            if (v is List<object>) return 4;
            if (v is OMap) return 5;
            return 6;
        }

        private static bool ObjectLike(object v) { return v is List<object> || v is OMap; }

        /// <summary>ECMA-262 IsLooselyEqual for OpenUI values (no undefined).</summary>
        public static bool LooseEquals(object a, object b)
        {
            int ta = Category(a), tb = Category(b);
            if (ta == tb) return StrictEquals(a, b);
            if (ta == 0 || tb == 0) return false;
            if (ta == 2 && tb == 3) return (double)a == StringToNumber((string)b);
            if (ta == 3 && tb == 2) return StringToNumber((string)a) == (double)b;
            if (ta == 1) return LooseEquals((bool)a ? 1.0 : 0.0, b);
            if (tb == 1) return LooseEquals(a, (bool)b ? 1.0 : 0.0);
            if ((ta == 2 || ta == 3) && ObjectLike(b)) return LooseEquals(a, ToJsString(b));
            if (ObjectLike(a) && (tb == 2 || tb == 3)) return LooseEquals(ToJsString(a), b);
            return false;
        }

        /// <summary>JavaScript Math.round: halves round towards +Infinity.</summary>
        public static double MathRound(double x)
        {
            if (double.IsNaN(x) || double.IsInfinity(x)) return x;
            double r = Math.Floor(x);
            if (x - r >= 0.5) r += 1.0;
            return r;
        }

        // ---- stable sort ---------------------------------------------------------

        /// <summary>Stable merge sort (List.Sort is unstable and throws on inconsistent comparers).</summary>
        public static void StableSort<T>(List<T> items, Comparison<T> cmp)
        {
            if (items.Count < 2) return;
            T[] a = items.ToArray();
            T[] tmp = new T[a.Length];
            MergeSort(a, tmp, 0, a.Length, cmp);
            for (int i = 0; i < a.Length; i++) items[i] = a[i];
        }

        private static void MergeSort<T>(T[] a, T[] tmp, int lo, int hi, Comparison<T> cmp)
        {
            if (hi - lo < 2) return;
            int mid = (lo + hi) / 2;
            MergeSort(a, tmp, lo, mid, cmp);
            MergeSort(a, tmp, mid, hi, cmp);
            int i = lo, j = mid, k = lo;
            while (i < mid && j < hi) tmp[k++] = cmp(a[j], a[i]) < 0 ? a[j++] : a[i++];
            while (i < mid) tmp[k++] = a[i++];
            while (j < hi) tmp[k++] = a[j++];
            for (k = lo; k < hi; k++) a[k] = tmp[k];
        }

        // ---- collation (approximation of ICU root locale, as localeCompare uses) -----

        private const string FoldFrom = "\u00E0\u00E1\u00E2\u00E3\u00E4\u00E5\u0101\u0103\u0105\u00E7\u0107\u0109\u010B\u010D\u010F\u0111\u00E8\u00E9\u00EA\u00EB\u0113\u0115\u0117\u0119\u011B\u011D\u011F\u0121\u0123\u0125\u0127\u00EC\u00ED\u00EE\u00EF\u0129\u012B\u012D\u012F\u0131\u0135\u0137\u013A\u013C\u013E\u0140\u0142\u00F1\u0144\u0146\u0148\u00F2\u00F3\u00F4\u00F5\u00F6\u00F8\u014D\u014F\u0151\u0155\u0157\u0159\u015B\u015D\u015F\u0161\u0163\u0165\u0167\u00F9\u00FA\u00FB\u00FC\u0169\u016B\u016D\u016F\u0171\u0173\u0175\u00FD\u00FF\u0177\u017A\u017C\u017E\u00C0\u00C1\u00C2\u00C3\u00C4\u00C5\u0100\u0102\u0104\u00C7\u0106\u0108\u010A\u010C\u010E\u0110\u00C8\u00C9\u00CA\u00CB\u0112\u0114\u0116\u0118\u011A\u011C\u011E\u0120\u0122\u0124\u0126\u00CC\u00CD\u00CE\u00CF\u0128\u012A\u012C\u012E\u0130\u0134\u0136\u0139\u013B\u013D\u013F\u0141\u00D1\u0143\u0145\u0147\u00D2\u00D3\u00D4\u00D5\u00D6\u00D8\u014C\u014E\u0150\u0154\u0156\u0158\u015A\u015C\u015E\u0160\u0162\u0164\u0166\u00D9\u00DA\u00DB\u00DC\u0168\u016A\u016C\u016E\u0170\u0172\u0174\u00DD\u0178\u0176\u0179\u017B\u017D";
        private const string FoldTo = "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnooooooooorrrsssstttuuuuuuuuuuwyyyzzzAAAAAAAAACCCCCDDEEEEEEEEEGGGGHHIIIIIIIIIJKLLLLLNNNNOOOOOOOOORRRSSSSTTTUUUUUUUUUUWYYYZZZ";
        private static Dictionary<char, char> _fold;

        private static char Fold(char c)
        {
            if (_fold == null)
            {
                Dictionary<char, char> m = new Dictionary<char, char>();
                for (int i = 0; i < FoldFrom.Length && i < FoldTo.Length; i++) m[FoldFrom[i]] = FoldTo[i];
                _fold = m;
            }
            char r;
            return _fold.TryGetValue(c, out r) ? r : c;
        }

        private static void PrimaryWeight(char c, out int cls, out char bas)
        {
            bas = char.ToLowerInvariant(Fold(c));
            cls = 0;
            if (bas >= '0' && bas <= '9') cls = 1;
            else if ((bas >= 'a' && bas <= 'z') || bas > 127) cls = 2;
        }

        /// <summary>Approximates String.prototype.localeCompare with no arguments (ICU root).</summary>
        public static int LocaleCompare(string a, string b)
        {
            int n = Math.Min(a.Length, b.Length);
            for (int i = 0; i < n; i++)
            {
                int ca, cb; char ba, bb;
                PrimaryWeight(a[i], out ca, out ba);
                PrimaryWeight(b[i], out cb, out bb);
                if (ca != cb) return ca < cb ? -1 : 1;
                if (ba != bb) return ba < bb ? -1 : 1;
            }
            if (a.Length != b.Length) return a.Length < b.Length ? -1 : 1;
            for (int i = 0; i < n; i++)
            {
                bool fa = Fold(a[i]) == a[i];
                bool fb = Fold(b[i]) == b[i];
                if (fa != fb) return fa ? -1 : 1;
            }
            for (int i = 0; i < n; i++)
            {
                bool la = a[i] == char.ToLowerInvariant(a[i]);
                bool lb = b[i] == char.ToLowerInvariant(b[i]);
                if (la != lb) return la ? -1 : 1;
            }
            if (a == b) return 0;
            return string.CompareOrdinal(a, b) < 0 ? -1 : 1;
        }
    }
}
