"""Pratt expression parser (language.md 1.5, 1.6). Produces AST dicts keyed by
"k": Comp, Str, Num, Bool, Null, Arr, Obj, Ref, Ph, StateRef, RuntimeRef,
BinOp, UnaryOp, Ternary, Member, Index, Assign."""
from __future__ import annotations

from . import builtins, ecma
from .lexer import T

PREC_TERNARY = 1
PREC_OR = 2
PREC_AND = 3
PREC_EQ = 4
PREC_CMP = 5
PREC_ADD = 6
PREC_MUL = 7
PREC_UNARY = 8
PREC_MEMBER = 9
MAX_DEPTH = 256

_BINOPS = {
    T.PLUS: ("+", PREC_ADD), T.MINUS: ("-", PREC_ADD),
    T.STAR: ("*", PREC_MUL), T.SLASH: ("/", PREC_MUL), T.PERCENT: ("%", PREC_MUL),
    T.EQEQ: ("==", PREC_EQ), T.NOTEQ: ("!=", PREC_EQ),
    T.GT: (">", PREC_CMP), T.LT: ("<", PREC_CMP), T.GTE: (">=", PREC_CMP), T.LTE: ("<=", PREC_CMP),
    T.AND: ("&&", PREC_AND), T.OR: ("||", PREC_OR),
}
_EOF_TOK = {"t": T.EOF, "v": None}


def parse(tokens: list) -> dict:
    return _ExprParser(tokens)._parse_expr(0)


def _infix_prec(t: int) -> int:
    if t == T.QUESTION:
        return PREC_TERNARY
    if t in _BINOPS:
        return _BINOPS[t][1]
    if t == T.DOT or t == T.LBRACK:
        return PREC_MEMBER
    return 0


class _ExprParser:
    def __init__(self, tokens: list) -> None:
        self._tokens = tokens
        self._pos = 0
        self._depth = 0

    def _cur(self) -> dict:
        return self._tokens[self._pos] if self._pos < len(self._tokens) else _EOF_TOK

    def _peek_t(self, offset: int) -> int:
        i = self._pos + offset
        return self._tokens[i]["t"] if i < len(self._tokens) else T.EOF

    def _adv(self) -> dict:
        tok = self._cur()
        self._pos += 1
        return tok

    def _eat(self, kind: int) -> None:
        if self._cur()["t"] == kind:
            self._pos += 1

    def _parse_expr(self, min_prec: int) -> dict:
        self._depth += 1
        if self._depth > MAX_DEPTH:
            self._pos = len(self._tokens)
            self._depth -= 1
            return {"k": "Null"}
        left = self._parse_prefix()
        while _infix_prec(self._cur()["t"]) > min_prec:
            left = self._parse_infix(left)
        self._depth -= 1
        return left

    def _parse_prefix(self) -> dict:
        tok = self._cur()
        t = tok["t"]
        if t == T.STR:
            self._adv()
            return {"k": "Str", "v": tok["v"]}
        if t == T.NUM:
            self._adv()
            return {"k": "Num", "v": tok["v"]}
        if t == T.K_TRUE:
            self._adv()
            return {"k": "Bool", "v": True}
        if t == T.K_FALSE:
            self._adv()
            return {"k": "Bool", "v": False}
        if t == T.K_NULL:
            self._adv()
            return {"k": "Null"}
        if t == T.LBRACK:
            return self._parse_arr()
        if t == T.LBRACE:
            return self._parse_obj()
        if t == T.STATEVAR:
            self._adv()
            if self._cur()["t"] == T.EQUALS:
                self._adv()
                return {"k": "Assign", "target": tok["v"], "value": self._parse_expr(0)}
            return {"k": "StateRef", "n": tok["v"]}
        if t == T.TYPE:
            name = tok["v"]
            if self._peek_t(1) == T.LPAREN and (not builtins.is_builtin(name) or name == "Action"):
                return self._parse_comp()
            self._adv()
            return {"k": "Ref", "n": name}
        if t == T.BUILTIN:
            if self._peek_t(1) == T.LPAREN:
                call = self._parse_comp()
                if not builtins.is_builtin(call["name"]):
                    call["fn"] = True
                return call
            self._adv()
            return {"k": "Ref", "n": tok["v"]}
        if t == T.IDENT:
            self._adv()
            return {"k": "Ref", "n": tok["v"]}
        if t == T.NOT:
            self._adv()
            return {"k": "UnaryOp", "op": "!", "operand": self._parse_expr(PREC_UNARY)}
        if t == T.MINUS:
            self._adv()
            return {"k": "UnaryOp", "op": "-", "operand": self._parse_expr(PREC_UNARY)}
        if t == T.LPAREN:
            self._adv()
            inner = self._parse_expr(0)
            self._eat(T.RPAREN)
            return inner
        self._adv()
        return {"k": "Null"}

    def _parse_infix(self, left: dict) -> dict:
        tok = self._cur()
        t = tok["t"]
        if t in _BINOPS:
            self._adv()
            op, prec = _BINOPS[t]
            return {"k": "BinOp", "op": op, "left": left, "right": self._parse_expr(prec)}
        if t == T.QUESTION:
            self._adv()
            then_b = self._parse_expr(0)
            self._eat(T.COLON)
            else_b = self._parse_expr(0)
            return {"k": "Ternary", "cond": left, "then": then_b, "else": else_b}
        if t == T.DOT:
            self._adv()
            ft = self._cur()
            field = "?"
            ftt = ft["t"]
            if ftt in (T.IDENT, T.TYPE, T.STR):
                field = str(ft["v"])
            elif ftt == T.NUM:
                field = ecma.number_to_string(ft["v"])
            elif ftt == T.STATEVAR:
                field = str(ft["v"])[1:]
            self._adv()
            return {"k": "Member", "obj": left, "field": field}
        if t == T.LBRACK:
            self._adv()
            index = self._parse_expr(0)
            self._eat(T.RBRACK)
            return {"k": "Index", "obj": left, "index": index}
        return left

    def _parse_comp(self) -> dict:
        name = self._cur()["v"]
        self._adv()
        self._eat(T.LPAREN)
        args: list = []
        while self._cur()["t"] != T.RPAREN and self._cur()["t"] != T.EOF:
            args.append(self._parse_expr(0))
            if self._cur()["t"] == T.COMMA:
                self._adv()
        self._eat(T.RPAREN)
        return {"k": "Comp", "name": name, "args": args}

    def _parse_arr(self) -> dict:
        self._adv()
        els: list = []
        while self._cur()["t"] != T.RBRACK and self._cur()["t"] != T.EOF:
            els.append(self._parse_expr(0))
            if self._cur()["t"] == T.COMMA:
                self._adv()
        self._eat(T.RBRACK)
        return {"k": "Arr", "els": els}

    def _parse_obj(self) -> dict:
        self._adv()
        entries: list = []
        while self._cur()["t"] != T.RBRACE and self._cur()["t"] != T.EOF:
            kt = self._cur()
            key = "?"
            ktt = kt["t"]
            if ktt in (T.IDENT, T.STR, T.TYPE):
                key = str(kt["v"])
            elif ktt == T.NUM:
                key = ecma.number_to_string(kt["v"])
            elif ktt == T.STATEVAR:
                key = str(kt["v"])[1:]
            self._adv()
            self._eat(T.COLON)
            entries.append([key, self._parse_expr(0)])
            if self._cur()["t"] == T.COMMA:
                self._adv()
        self._eat(T.RBRACE)
        return {"k": "Obj", "entries": entries}
