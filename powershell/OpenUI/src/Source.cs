// Source preparation (language.md 1.2), implicit closing (4) and the statement splitter (1.4).
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenUI.Core
{
    /// <summary>A raw statement: identifier, its token kind, the expression tokens and source range.</summary>
    public sealed class RawStmt
    {
        public string Id;
        public T IdT;
        public List<Token> Tokens;
        public int Start;
        public int End;
    }

    public sealed class AutoCloseResult
    {
        public string Text;
        public bool Incomplete;
    }

    public static class Source
    {
        private static readonly Regex StmtStartRe = new Regex(@"^\s*\$?[A-Za-z_][A-Za-z0-9_]*\s*=(?!=)");
        private static readonly Regex FenceRe = new Regex(@"^[ \t]*```[ \t]*([A-Za-z0-9_.+-]*)[ \t]*(.*?)[ \t]*\r?$");
        private static readonly Regex TagEqRe = new Regex(@"^=(?!=)");
        private static readonly Regex LeadCommentsRe = new Regex(@"^(\s*(//|#)[^\n]*\n)+");

        public static bool StartsStatement(string line) { return StmtStartRe.IsMatch(line); }

        private static string OpenerCode(string tag, string rest)
        {
            if (StartsStatement(rest)) return rest;
            if (tag != "" && TagEqRe.IsMatch(rest)) return tag + " " + rest;
            return null;
        }

        private sealed class ScanState { public bool Open; public int Depth; }

        private static void ScanCode(string line, ScanState st)
        {
            int i = 0, n = line.Length;
            while (i < n)
            {
                char c = line[i];
                if (st.Open)
                {
                    if (c == '\\') i++;
                    else if (c == '"') st.Open = false;
                }
                else if (c == '"') st.Open = true;
                else if (c == '(' || c == '[' || c == '{') st.Depth++;
                else if ((c == ')' || c == ']' || c == '}') && st.Depth > 0) st.Depth--;
                i++;
            }
        }

        private static bool StartsProgram(string block)
        {
            return StartsStatement(LeadCommentsRe.Replace(block, "", 1));
        }

        /// <summary>Extract the program from markdown code fences, or return the input.</summary>
        public static string StripFences(string input)
        {
            if (input.IndexOf("```", StringComparison.Ordinal) < 0) return input;
            List<string> blocks = new List<string>();
            List<string> outside = new List<string>();
            List<string> body = null;
            bool script = false;
            ScanState scan = new ScanState();
            foreach (string line in input.Split('\n'))
            {
                Match fence = scan.Open ? null : FenceRe.Match(line);
                if (fence == null || !fence.Success)
                {
                    if (script) continue;
                    if (body != null) body.Add(line); else outside.Add(line);
                    if (scan.Open || scan.Depth > 0 || body != null || StartsStatement(line)) ScanCode(line, scan);
                    continue;
                }
                scan.Depth = 0;
                string tag = fence.Groups[1].Value;
                string rest = fence.Groups[2].Value;
                if (body != null)
                {
                    if (!script) blocks.Add(string.Join("\n", body.ToArray()));
                    body = null;
                    script = false;
                    continue;
                }
                if (rest.IndexOf("```", StringComparison.Ordinal) >= 0) continue;
                string code = OpenerCode(tag, rest);
                script = tag.ToLowerInvariant() == "openui-js";
                body = new List<string>();
                if (code != null) body.Add(code);
            }
            if (body != null && !script) blocks.Add(string.Join("\n", body.ToArray()));
            foreach (string b in blocks)
                if (StartsProgram(b)) return string.Join("\n", blocks.ToArray());
            bool unfenced = false;
            foreach (string l in outside)
                if (StartsStatement(l)) { unfenced = true; break; }
            bool allEmpty = true;
            foreach (string b in blocks)
                if (b.Trim() != "") { allEmpty = false; break; }
            return (unfenced || allEmpty) ? string.Join("\n", outside.ToArray()) : string.Join("\n", blocks.ToArray());
        }

        private static readonly char[] LineEnd = new char[] { ' ', '\t', '\r', '\n' };

        /// <summary>Strip // and # comments outside strings (string state carries across lines).</summary>
        public static string StripComments(string input)
        {
            char inStr = '\0';
            List<string> outLines = new List<string>();
            foreach (string line in input.Split('\n'))
            {
                string result = line;
                int i = 0, n = line.Length;
                while (i < n)
                {
                    char c = line[i];
                    if (inStr != '\0')
                    {
                        if (c == '\\' && i + 1 < n) { i += 2; continue; }
                        if (c == inStr) inStr = '\0';
                        i++;
                        continue;
                    }
                    if (c == '"' || c == '\'') { inStr = c; i++; continue; }
                    if (c == '/' && i + 1 < n && line[i + 1] == '/') { result = line.Substring(0, i).TrimEnd(LineEnd); break; }
                    if (c == '#') { result = line.Substring(0, i).TrimEnd(LineEnd); break; }
                    i++;
                }
                outLines.Add(result);
            }
            return string.Join("\n", outLines.ToArray());
        }

        public static string JsTrim(string s) { return Ecma.JsTrim(s); }

        public static string Preprocess(string input)
        {
            return JsTrim(StripComments(StripFences(JsTrim(input))));
        }

        /// <summary>Close unterminated strings and brackets.</summary>
        public static AutoCloseResult AutoClose(string input)
        {
            List<char> stack = new List<char>();
            char inStr = '\0';
            bool esc = false;
            foreach (char c in input)
            {
                if (esc) { esc = false; continue; }
                if (c == '\\' && inStr != '\0') { esc = true; continue; }
                if (inStr != '\0')
                {
                    if (c == inStr) inStr = '\0';
                    continue;
                }
                if (c == '"' || c == '\'') { inStr = c; continue; }
                if (c == '(' || c == '[' || c == '{') stack.Add(c);
                else if (c == ')' && stack.Count > 0 && stack[stack.Count - 1] == '(') stack.RemoveAt(stack.Count - 1);
                else if (c == ']' && stack.Count > 0 && stack[stack.Count - 1] == '[') stack.RemoveAt(stack.Count - 1);
                else if (c == '}' && stack.Count > 0 && stack[stack.Count - 1] == '{') stack.RemoveAt(stack.Count - 1);
            }
            AutoCloseResult r = new AutoCloseResult();
            r.Incomplete = inStr != '\0' || stack.Count > 0;
            if (!r.Incomplete) { r.Text = input; return r; }
            StringBuilder o = new StringBuilder(input);
            if (inStr != '\0')
            {
                if (esc) o.Append('\\');
                o.Append(inStr);
            }
            for (int j = stack.Count - 1; j >= 0; j--)
                o.Append(stack[j] == '(' ? ')' : (stack[j] == '[' ? ']' : '}'));
            r.Text = o.ToString();
            return r;
        }

        /// <summary>Split a token stream into raw statements.</summary>
        public static List<RawStmt> Split(List<Token> tokens)
        {
            List<RawStmt> stmts = new List<RawStmt>();
            int pos = 0, count = tokens.Count;
            while (pos < count)
            {
                while (pos < count && tokens[pos].Kind == T.NEWLINE) pos++;
                if (pos >= count || tokens[pos].Kind == T.EOF) break;
                Token tok = tokens[pos];
                T tt = tok.Kind;
                if (tt != T.IDENT && tt != T.TYPE && tt != T.STATEVAR)
                {
                    while (pos < count && tokens[pos].Kind != T.NEWLINE && tokens[pos].Kind != T.EOF) pos++;
                    continue;
                }
                pos++;
                if (pos >= count || tokens[pos].Kind != T.EQUALS)
                {
                    while (pos < count && tokens[pos].Kind != T.NEWLINE && tokens[pos].Kind != T.EOF) pos++;
                    continue;
                }
                pos++;
                List<Token> expr = new List<Token>();
                int depth = 0, ternary = 0;
                while (pos < count && tokens[pos].Kind != T.EOF)
                {
                    T et = tokens[pos].Kind;
                    if (et == T.NEWLINE && depth <= 0 && ternary <= 0)
                    {
                        int peek = pos + 1;
                        while (peek < count && tokens[peek].Kind == T.NEWLINE) peek++;
                        T nextT = peek < count ? tokens[peek].Kind : T.EOF;
                        if (nextT == T.QUESTION || (nextT == T.COLON && ternary > 0)) { pos++; continue; }
                        break;
                    }
                    if (et == T.NEWLINE) { pos++; continue; }
                    if (et == T.LPAREN || et == T.LBRACK || et == T.LBRACE) depth++;
                    else if ((et == T.RPAREN || et == T.RBRACK || et == T.RBRACE) && depth > 0) depth--;
                    else if (et == T.QUESTION && depth == 0) ternary++;
                    else if (et == T.COLON && depth == 0 && ternary > 0) ternary--;
                    expr.Add(tokens[pos]);
                    pos++;
                }
                if (expr.Count > 0)
                {
                    RawStmt r = new RawStmt();
                    r.Id = (string)tok.V;
                    r.IdT = tt;
                    r.Tokens = expr;
                    r.Start = tok.Start;
                    r.End = pos < count ? tokens[pos].Start : -1;
                    stmts.Add(r);
                }
            }
            return stmts;
        }
    }
}
