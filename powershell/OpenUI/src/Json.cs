// Small JSON reader and writer. Numbers are always double. The writer matches
// JavaScript's JSON.stringify (compact, shortest round-trip numbers).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace OpenUI.Core
{
    public static class Json
    {
        public class JsonException : Exception
        {
            public JsonException(string message) : base(message) { }
        }

        // ---- reader ----------------------------------------------------------------

        public static object Parse(string text)
        {
            int i = 0;
            SkipWs(text, ref i);
            object v = ReadValue(text, ref i, 0);
            SkipWs(text, ref i);
            if (i != text.Length) throw new JsonException("Unexpected data at " + i);
            return v;
        }

        public static bool TryParse(string text, out object value)
        {
            try { value = Parse(text); return true; }
            catch (JsonException) { value = null; return false; }
        }

        private static void SkipWs(string s, ref int i)
        {
            while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r')) i++;
        }

        private static object ReadValue(string s, ref int i, int depth)
        {
            if (depth > 512) throw new JsonException("Nesting too deep");
            if (i >= s.Length) throw new JsonException("Unexpected end");
            char c = s[i];
            if (c == '{') return ReadObject(s, ref i, depth);
            if (c == '[') return ReadArray(s, ref i, depth);
            if (c == '"') return ReadString(s, ref i);
            if (Literal(s, ref i, "true")) return true;
            if (Literal(s, ref i, "false")) return false;
            if (Literal(s, ref i, "null")) return null;
            return ReadNumber(s, ref i);
        }

        private static bool Literal(string s, ref int i, string word)
        {
            if (string.CompareOrdinal(s, i, word, 0, word.Length) != 0) return false;
            i += word.Length;
            return true;
        }

        private static object ReadObject(string s, ref int i, int depth)
        {
            OMap o = new OMap();
            i++;
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == '}') { i++; return o; }
            while (true)
            {
                SkipWs(s, ref i);
                if (i >= s.Length || s[i] != '"') throw new JsonException("Expected key at " + i);
                string key = ReadString(s, ref i);
                SkipWs(s, ref i);
                if (i >= s.Length || s[i] != ':') throw new JsonException("Expected ':' at " + i);
                i++;
                SkipWs(s, ref i);
                o.Set(key, ReadValue(s, ref i, depth + 1));
                SkipWs(s, ref i);
                if (i < s.Length && s[i] == ',') { i++; continue; }
                if (i < s.Length && s[i] == '}') { i++; return o; }
                throw new JsonException("Expected ',' or '}' at " + i);
            }
        }

        private static object ReadArray(string s, ref int i, int depth)
        {
            List<object> a = new List<object>();
            i++;
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == ']') { i++; return a; }
            while (true)
            {
                SkipWs(s, ref i);
                a.Add(ReadValue(s, ref i, depth + 1));
                SkipWs(s, ref i);
                if (i < s.Length && s[i] == ',') { i++; continue; }
                if (i < s.Length && s[i] == ']') { i++; return a; }
                throw new JsonException("Expected ',' or ']' at " + i);
            }
        }

        private static string ReadString(string s, ref int i)
        {
            StringBuilder sb = new StringBuilder();
            i++;
            while (true)
            {
                if (i >= s.Length) throw new JsonException("Unterminated string");
                char c = s[i++];
                if (c == '"') return sb.ToString();
                if (c < ' ') throw new JsonException("Control character in string");
                if (c != '\\') { sb.Append(c); continue; }
                if (i >= s.Length) throw new JsonException("Bad escape");
                char e = s[i++];
                switch (e)
                {
                    case '"': sb.Append('"'); break;
                    case '\\': sb.Append('\\'); break;
                    case '/': sb.Append('/'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'n': sb.Append('\n'); break;
                    case 'r': sb.Append('\r'); break;
                    case 't': sb.Append('\t'); break;
                    case 'u':
                        if (i + 4 > s.Length) throw new JsonException("Bad \\u escape");
                        int code = 0;
                        for (int k = 0; k < 4; k++)
                        {
                            int h = HexVal(s[i + k]);
                            if (h < 0) throw new JsonException("Bad \\u escape");
                            code = code * 16 + h;
                        }
                        i += 4;
                        sb.Append((char)code);
                        break;
                    default: throw new JsonException("Bad escape");
                }
            }
        }

        public static int HexVal(char c)
        {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return c - 'a' + 10;
            if (c >= 'A' && c <= 'F') return c - 'A' + 10;
            return -1;
        }

        private static object ReadNumber(string s, ref int i)
        {
            int start = i;
            if (i < s.Length && s[i] == '-') i++;
            if (i >= s.Length) throw new JsonException("Bad number");
            if (s[i] == '0') i++;
            else if (s[i] >= '1' && s[i] <= '9') { while (i < s.Length && char.IsDigit(s[i])) i++; }
            else throw new JsonException("Unexpected character at " + start);
            if (i < s.Length && s[i] == '.')
            {
                i++;
                int f = i;
                while (i < s.Length && s[i] >= '0' && s[i] <= '9') i++;
                if (i == f) throw new JsonException("Bad number");
            }
            if (i < s.Length && (s[i] == 'e' || s[i] == 'E'))
            {
                i++;
                if (i < s.Length && (s[i] == '+' || s[i] == '-')) i++;
                int f = i;
                while (i < s.Length && s[i] >= '0' && s[i] <= '9') i++;
                if (i == f) throw new JsonException("Bad number");
            }
            return Ecma.ParseDecimal(s.Substring(start, i - start));
        }

        // ---- writer ----------------------------------------------------------------

        public static string Stringify(object v)
        {
            StringBuilder sb = new StringBuilder();
            Write(sb, v);
            return sb.ToString();
        }

        /// <summary>JSON string literal (JSON.stringify of a string).</summary>
        public static string Quote(string s)
        {
            StringBuilder sb = new StringBuilder(s.Length + 2);
            WriteString(sb, s);
            return sb.ToString();
        }

        private static void Write(StringBuilder sb, object v)
        {
            if (v == null) { sb.Append("null"); return; }
            if (v is bool) { sb.Append((bool)v ? "true" : "false"); return; }
            if (v is double)
            {
                double d = (double)v;
                sb.Append(double.IsNaN(d) || double.IsInfinity(d) ? "null" : Ecma.NumberToString(d));
                return;
            }
            string str = v as string;
            if (str != null) { WriteString(sb, str); return; }
            List<object> list = v as List<object>;
            if (list != null)
            {
                sb.Append('[');
                for (int i = 0; i < list.Count; i++)
                {
                    if (i > 0) sb.Append(',');
                    Write(sb, list[i]);
                }
                sb.Append(']');
                return;
            }
            OMap map = v as OMap;
            if (map != null)
            {
                sb.Append('{');
                bool first = true;
                foreach (KeyValuePair<string, object> kv in map)
                {
                    if (!first) sb.Append(',');
                    first = false;
                    WriteString(sb, kv.Key);
                    sb.Append(':');
                    Write(sb, kv.Value);
                }
                sb.Append('}');
                return;
            }
            sb.Append("null");
        }

        private static void WriteString(StringBuilder sb, string s)
        {
            sb.Append('"');
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                switch (c)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default:
                        bool lone = false;
                        if (char.IsHighSurrogate(c)) lone = !(i + 1 < s.Length && char.IsLowSurrogate(s[i + 1]));
                        else if (char.IsLowSurrogate(c)) lone = !(i > 0 && char.IsHighSurrogate(s[i - 1]));
                        if (c < ' ' || lone) sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        else sb.Append(c);
                        break;
                }
            }
            sb.Append('"');
        }
    }
}
