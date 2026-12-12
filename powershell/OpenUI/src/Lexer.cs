// Tokenizer for OpenUI Lang (language.md 1.3). Lexing never fails.
using System;
using System.Collections.Generic;
using System.Text;

namespace OpenUI.Core
{
    public enum T
    {
        NEWLINE, LPAREN, RPAREN, LBRACK, RBRACK, LBRACE, RBRACE, COMMA, COLON, EQUALS,
        K_TRUE, K_FALSE, K_NULL, EOF, STR, NUM, IDENT, TYPE, STATEVAR, DOT,
        PLUS, MINUS, STAR, SLASH, PERCENT, EQEQ, NOTEQ, GT, LT, GTE, LTE,
        AND, OR, NOT, QUESTION, BUILTIN
    }

    public sealed class Token
    {
        public T Kind;
        public object V;      // string for IDENT/TYPE/STATEVAR/BUILTIN/STR, double for NUM
        public int Start;
        public Token(T kind, int start, object v) { Kind = kind; Start = start; V = v; }
    }

    public static class Lexer
    {
        private static bool IsDigit(int c) { return c >= 48 && c <= 57; }
        private static bool IsAlpha(int c) { return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95; }
        private static bool IsAlnum(int c) { return IsAlpha(c) || IsDigit(c); }

        private static void Add(List<Token> toks, T t, int start) { toks.Add(new Token(t, start, null)); }

        public static List<Token> Tokenize(string src)
        {
            List<Token> tokens = new List<Token>();
            int i = 0, n = src.Length;
            while (i < n)
            {
                while (i < n)
                {
                    char w = src[i];
                    if (w == ' ' || w == '\t' || w == '\r') i++; else break;
                }
                if (i >= n) break;
                int c = src[i];
                int nx = i + 1 < n ? src[i + 1] : -1;
                int s = i;
                switch (c)
                {
                    case 10: Add(tokens, T.NEWLINE, s); i++; continue;
                    case 40: Add(tokens, T.LPAREN, s); i++; continue;
                    case 41: Add(tokens, T.RPAREN, s); i++; continue;
                    case 91: Add(tokens, T.LBRACK, s); i++; continue;
                    case 93: Add(tokens, T.RBRACK, s); i++; continue;
                    case 123: Add(tokens, T.LBRACE, s); i++; continue;
                    case 125: Add(tokens, T.RBRACE, s); i++; continue;
                    case 44: Add(tokens, T.COMMA, s); i++; continue;
                    case 58: Add(tokens, T.COLON, s); i++; continue;
                    case 61:
                        if (nx == 61) { Add(tokens, T.EQEQ, s); i += 2; } else { Add(tokens, T.EQUALS, s); i++; }
                        continue;
                    case 33:
                        if (nx == 61) { Add(tokens, T.NOTEQ, s); i += 2; } else { Add(tokens, T.NOT, s); i++; }
                        continue;
                    case 62:
                        if (nx == 61) { Add(tokens, T.GTE, s); i += 2; } else { Add(tokens, T.GT, s); i++; }
                        continue;
                    case 60:
                        if (nx == 61) { Add(tokens, T.LTE, s); i += 2; } else { Add(tokens, T.LT, s); i++; }
                        continue;
                    case 38: Add(tokens, T.AND, s); i += nx == 38 ? 2 : 1; continue;
                    case 124: Add(tokens, T.OR, s); i += nx == 124 ? 2 : 1; continue;
                    case 46: Add(tokens, T.DOT, s); i++; continue;
                    case 63: Add(tokens, T.QUESTION, s); i++; continue;
                    case 43: Add(tokens, T.PLUS, s); i++; continue;
                    case 42: Add(tokens, T.STAR, s); i++; continue;
                    case 35:
                        while (i < n && src[i] != '\n') i++;
                        continue;
                    case 47:
                        if (nx == 47) { while (i < n && src[i] != '\n') i++; }
                        else { Add(tokens, T.SLASH, s); i++; }
                        continue;
                    case 37: Add(tokens, T.PERCENT, s); i++; continue;
                    case 34: i = LexDoubleString(src, i, tokens); continue;
                    case 39: i = LexSingleString(src, i, tokens); continue;
                }
                if (c == 45)
                {
                    bool afterValue = false;
                    if (tokens.Count > 0)
                    {
                        switch (tokens[tokens.Count - 1].Kind)
                        {
                            case T.NUM: case T.STR: case T.IDENT: case T.TYPE: case T.RPAREN: case T.RBRACK:
                            case T.K_TRUE: case T.K_FALSE: case T.K_NULL: case T.STATEVAR: case T.BUILTIN:
                                afterValue = true; break;
                        }
                    }
                    if (afterValue || !IsDigit(nx)) { Add(tokens, T.MINUS, s); i++; continue; }
                }
                if (IsDigit(c) || (c == 45 && IsDigit(nx)))
                {
                    if (c == 45) i++;
                    while (i < n && IsDigit(src[i])) i++;
                    if (i < n && src[i] == '.' && i + 1 < n && IsDigit(src[i + 1]))
                    {
                        i++;
                        while (i < n && IsDigit(src[i])) i++;
                    }
                    if (i < n && (src[i] == 'e' || src[i] == 'E'))
                    {
                        i++;
                        if (i < n && (src[i] == '+' || src[i] == '-')) i++;
                        while (i < n && IsDigit(src[i])) i++;
                    }
                    tokens.Add(new Token(T.NUM, s, Ecma.StringToNumber(src.Substring(s, i - s))));
                    continue;
                }
                if (c == 36 && IsAlpha(nx))
                {
                    i++;
                    while (i < n && IsAlnum(src[i])) i++;
                    tokens.Add(new Token(T.STATEVAR, s, src.Substring(s, i - s)));
                    continue;
                }
                if (IsAlpha(c))
                {
                    while (i < n && IsAlnum(src[i])) i++;
                    string word = src.Substring(s, i - s);
                    if (word == "true") Add(tokens, T.K_TRUE, s);
                    else if (word == "false") Add(tokens, T.K_FALSE, s);
                    else if (word == "null") Add(tokens, T.K_NULL, s);
                    else tokens.Add(new Token(c >= 65 && c <= 90 ? T.TYPE : T.IDENT, s, word));
                    continue;
                }
                if (c == 64 && IsAlpha(nx))
                {
                    i++;
                    int ns = i;
                    while (i < n && IsAlnum(src[i])) i++;
                    tokens.Add(new Token(T.BUILTIN, s, src.Substring(ns, i - ns)));
                    continue;
                }
                i++; // skip any other character
            }
            Add(tokens, T.EOF, n);
            return tokens;
        }

        private static int LexDoubleString(string src, int i, List<Token> tokens)
        {
            int start = i;
            int n = src.Length;
            i++;
            bool closed = false;
            while (i < n)
            {
                char c = src[i];
                if (c == '\\') i += 2;
                else if (c == '"') { i++; closed = true; break; }
                else i++;
            }
            if (i > n) i = n;
            string raw = src.Substring(start, i - start);
            string candidate = closed ? raw : raw + "\"";
            string decoded = JsonStringDecode(candidate);
            if (decoded == null)
            {
                // Same fallback as the reference: strip a leading and a trailing quote.
                string stripped = raw;
                if (stripped.StartsWith("\"")) stripped = stripped.Substring(1);
                if (stripped.EndsWith("\"")) stripped = stripped.Substring(0, stripped.Length - 1);
                decoded = stripped;
            }
            tokens.Add(new Token(T.STR, start, decoded));
            return i;
        }

        private static int LexSingleString(string src, int i, List<Token> tokens)
        {
            int start = i;
            int n = src.Length;
            i++;
            StringBuilder sb = new StringBuilder();
            while (i < n)
            {
                char ch = src[i];
                if (ch == '\\')
                {
                    i++;
                    if (i < n)
                    {
                        char esc = src[i];
                        switch (esc)
                        {
                            case 'n': sb.Append('\n'); break;
                            case 't': sb.Append('\t'); break;
                            default: sb.Append(esc); break;
                        }
                        i++;
                    }
                }
                else if (ch == '\'') { i++; break; }
                else { sb.Append(ch); i++; }
            }
            tokens.Add(new Token(T.STR, start, sb.ToString()));
            return i;
        }

        /// <summary>Strict JSON string literal decoding (like JSON.parse on a quoted string). Null when invalid.</summary>
        public static string JsonStringDecode(string lit)
        {
            int n = lit.Length;
            if (n < 2 || lit[0] != '"' || lit[n - 1] != '"') return null;
            StringBuilder sb = new StringBuilder();
            int i = 1;
            while (i < n - 1)
            {
                char c = lit[i];
                if (c == '"') return null;
                if (c < 32) return null;
                if (c != '\\') { sb.Append(c); i++; continue; }
                if (i + 1 >= n - 1) return null;
                char e = lit[i + 1];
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
                        if (i + 6 > n - 1) return null;
                        int code = 0;
                        for (int k = 0; k < 4; k++)
                        {
                            int h = Json.HexVal(lit[i + 2 + k]);
                            if (h < 0) return null;
                            code = code * 16 + h;
                        }
                        sb.Append((char)code);
                        i += 6;
                        continue;
                    default:
                        return null;
                }
                i += 2;
            }
            return sb.ToString();
        }
    }
}
