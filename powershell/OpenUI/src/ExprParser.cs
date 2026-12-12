// Pratt expression parser (language.md 1.5, 1.6). Produces Node trees.
using System;
using System.Collections.Generic;

namespace OpenUI.Core
{
    public sealed class ExprParser
    {
        private const int PrecTernary = 1, PrecOr = 2, PrecAnd = 3, PrecEq = 4, PrecCmp = 5,
            PrecAdd = 6, PrecMul = 7, PrecUnary = 8, PrecMember = 9;
        private const int MaxDepth = 256;

        private List<Token> _tokens;
        private int _pos;
        private int _depth;

        public static Node Parse(List<Token> tokens)
        {
            ExprParser p = new ExprParser();
            p._tokens = tokens;
            return p.ParseExpr(0);
        }

        private static readonly Token EofToken = new Token(T.EOF, 0, null);

        private Token Cur() { return _pos < _tokens.Count ? _tokens[_pos] : EofToken; }
        private T PeekT(int offset) { int i = _pos + offset; return i < _tokens.Count ? _tokens[i].Kind : T.EOF; }
        private Token Adv() { Token t = Cur(); _pos++; return t; }
        private void Eat(T kind) { if (Cur().Kind == kind) _pos++; }

        private static bool BinOpInfo(T t, out string op, out int prec)
        {
            switch (t)
            {
                case T.PLUS: op = "+"; prec = PrecAdd; return true;
                case T.MINUS: op = "-"; prec = PrecAdd; return true;
                case T.STAR: op = "*"; prec = PrecMul; return true;
                case T.SLASH: op = "/"; prec = PrecMul; return true;
                case T.PERCENT: op = "%"; prec = PrecMul; return true;
                case T.EQEQ: op = "=="; prec = PrecEq; return true;
                case T.NOTEQ: op = "!="; prec = PrecEq; return true;
                case T.GT: op = ">"; prec = PrecCmp; return true;
                case T.LT: op = "<"; prec = PrecCmp; return true;
                case T.GTE: op = ">="; prec = PrecCmp; return true;
                case T.LTE: op = "<="; prec = PrecCmp; return true;
                case T.AND: op = "&&"; prec = PrecAnd; return true;
                case T.OR: op = "||"; prec = PrecOr; return true;
            }
            op = null; prec = 0;
            return false;
        }

        private static int InfixPrec(T t)
        {
            if (t == T.QUESTION) return PrecTernary;
            string op; int prec;
            if (BinOpInfo(t, out op, out prec)) return prec;
            if (t == T.DOT || t == T.LBRACK) return PrecMember;
            return 0;
        }

        private Node ParseExpr(int minPrec)
        {
            _depth++;
            if (_depth > MaxDepth)
            {
                // Hostile nesting: consume the rest and give up on this branch.
                _pos = _tokens.Count;
                _depth--;
                return Node.Null();
            }
            Node left = ParsePrefix();
            while (InfixPrec(Cur().Kind) > minPrec) left = ParseInfix(left);
            _depth--;
            return left;
        }

        private Node ParsePrefix()
        {
            Token tok = Cur();
            switch (tok.Kind)
            {
                case T.STR: Adv(); return Node.Str((string)tok.V);
                case T.NUM: Adv(); return Node.Num((double)tok.V);
                case T.K_TRUE: Adv(); return Node.Bool(true);
                case T.K_FALSE: Adv(); return Node.Bool(false);
                case T.K_NULL: Adv(); return Node.Null();
                case T.LBRACK: return ParseArr();
                case T.LBRACE: return ParseObj();
                case T.STATEVAR:
                    {
                        Adv();
                        if (Cur().Kind == T.EQUALS)
                        {
                            Adv();
                            Node a = new Node("Assign");
                            a.Target = (string)tok.V;
                            a.Val = ParseExpr(0);
                            return a;
                        }
                        return Node.StateRef((string)tok.V);
                    }
                case T.TYPE:
                    {
                        string name = (string)tok.V;
                        if (PeekT(1) == T.LPAREN && (!Builtins.IsBuiltin(name) || name == "Action")) return ParseComp();
                        Adv();
                        return Node.Ref(name);
                    }
                case T.BUILTIN:
                    {
                        if (PeekT(1) == T.LPAREN)
                        {
                            Node call = ParseComp();
                            if (!Builtins.IsBuiltin(call.Name)) call.Fn = true;
                            return call;
                        }
                        Adv();
                        return Node.Ref((string)tok.V);
                    }
                case T.IDENT: Adv(); return Node.Ref((string)tok.V);
                case T.NOT:
                    {
                        Adv();
                        Node u = new Node("UnaryOp"); u.Op = "!"; u.Operand = ParseExpr(PrecUnary);
                        return u;
                    }
                case T.MINUS:
                    {
                        Adv();
                        Node u = new Node("UnaryOp"); u.Op = "-"; u.Operand = ParseExpr(PrecUnary);
                        return u;
                    }
                case T.LPAREN:
                    {
                        Adv();
                        Node inner = ParseExpr(0);
                        Eat(T.RPAREN);
                        return inner;
                    }
            }
            Adv();
            return Node.Null();
        }

        private Node ParseInfix(Node left)
        {
            Token tok = Cur();
            T t = tok.Kind;
            string op; int prec;
            if (BinOpInfo(t, out op, out prec))
            {
                Adv();
                Node b = new Node("BinOp");
                b.Op = op; b.Left = left; b.Right = ParseExpr(prec);
                return b;
            }
            if (t == T.QUESTION)
            {
                Adv();
                Node thenB = ParseExpr(0);
                Eat(T.COLON);
                Node elseB = ParseExpr(0);
                Node q = new Node("Ternary");
                q.Cond = left; q.Then = thenB; q.Else = elseB;
                return q;
            }
            if (t == T.DOT)
            {
                Adv();
                Token ft = Cur();
                string field = "?";
                switch (ft.Kind)
                {
                    case T.IDENT: case T.TYPE: case T.STR: field = (string)ft.V; break;
                    case T.NUM: field = Ecma.NumberToString((double)ft.V); break;
                    case T.STATEVAR: field = ((string)ft.V).Substring(1); break;
                }
                Adv();
                Node m = new Node("Member");
                m.Obj = left; m.Field = field;
                return m;
            }
            if (t == T.LBRACK)
            {
                Adv();
                Node index = ParseExpr(0);
                Eat(T.RBRACK);
                Node ix = new Node("Index");
                ix.Obj = left; ix.Idx = index;
                return ix;
            }
            return left;
        }

        private Node ParseComp()
        {
            string name = (string)Cur().V;
            Adv();
            Eat(T.LPAREN);
            List<Node> args = new List<Node>();
            while (Cur().Kind != T.RPAREN && Cur().Kind != T.EOF)
            {
                args.Add(ParseExpr(0));
                if (Cur().Kind == T.COMMA) Adv();
            }
            Eat(T.RPAREN);
            return Node.Comp(name, args);
        }

        private Node ParseArr()
        {
            Adv();
            Node arr = new Node("Arr");
            arr.Els = new List<Node>();
            while (Cur().Kind != T.RBRACK && Cur().Kind != T.EOF)
            {
                arr.Els.Add(ParseExpr(0));
                if (Cur().Kind == T.COMMA) Adv();
            }
            Eat(T.RBRACK);
            return arr;
        }

        private Node ParseObj()
        {
            Adv();
            Node obj = new Node("Obj");
            obj.Entries = new List<KeyValuePair<string, Node>>();
            while (Cur().Kind != T.RBRACE && Cur().Kind != T.EOF)
            {
                Token kt = Cur();
                string key = "?";
                switch (kt.Kind)
                {
                    case T.IDENT: case T.STR: case T.TYPE: key = (string)kt.V; break;
                    case T.NUM: key = Ecma.NumberToString((double)kt.V); break;
                    case T.STATEVAR: key = ((string)kt.V).Substring(1); break;
                }
                Adv();
                Eat(T.COLON);
                obj.Entries.Add(new KeyValuePair<string, Node>(key, ParseExpr(0)));
                if (Cur().Kind == T.COMMA) Adv();
            }
            Eat(T.RBRACE);
            return obj;
        }
    }
}
