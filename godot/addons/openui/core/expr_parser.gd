## Pratt expression parser (language.md §1.5, §1.6). Produces AST dictionaries
## keyed by "k": Comp, Str, Num, Bool, Null, Arr, Obj, Ref, Ph, StateRef,
## RuntimeRef, BinOp, UnaryOp, Ternary, Member, Index, Assign.
class_name OUIExprParser
extends RefCounted

const T := OUILexer.T

const PREC_TERNARY := 1
const PREC_OR := 2
const PREC_AND := 3
const PREC_EQ := 4
const PREC_CMP := 5
const PREC_ADD := 6
const PREC_MUL := 7
const PREC_UNARY := 8
const PREC_MEMBER := 9

const _BINOPS := {
	T.PLUS: ["+", PREC_ADD], T.MINUS: ["-", PREC_ADD],
	T.STAR: ["*", PREC_MUL], T.SLASH: ["/", PREC_MUL], T.PERCENT: ["%", PREC_MUL],
	T.EQEQ: ["==", PREC_EQ], T.NOTEQ: ["!=", PREC_EQ],
	T.GT: [">", PREC_CMP], T.LT: ["<", PREC_CMP], T.GTE: [">=", PREC_CMP], T.LTE: ["<=", PREC_CMP],
	T.AND: ["&&", PREC_AND], T.OR: ["||", PREC_OR],
}

var _tokens: Array
var _pos := 0
var _depth := 0
const MAX_DEPTH := 256


static func parse(tokens: Array) -> Dictionary:
	var p := OUIExprParser.new()
	p._tokens = tokens
	return p._parse_expr(0)


func _cur() -> Dictionary:
	return _tokens[_pos] if _pos < _tokens.size() else {"t": T.EOF, "v": null}


func _peek_t(offset: int) -> int:
	var i := _pos + offset
	return _tokens[i]["t"] if i < _tokens.size() else T.EOF


func _adv() -> Dictionary:
	var tok := _cur()
	_pos += 1
	return tok


func _eat(kind: int) -> void:
	if _cur()["t"] == kind:
		_pos += 1


static func _infix_prec(t: int) -> int:
	if t == T.QUESTION:
		return PREC_TERNARY
	if _BINOPS.has(t):
		return _BINOPS[t][1]
	if t == T.DOT or t == T.LBRACK:
		return PREC_MEMBER
	return 0


func _parse_expr(min_prec: int) -> Dictionary:
	_depth += 1
	if _depth > MAX_DEPTH:
		# Hostile nesting: consume the rest and give up on this branch.
		_pos = _tokens.size()
		_depth -= 1
		return {"k": "Null"}
	var left := _parse_prefix()
	while _infix_prec(_cur()["t"]) > min_prec:
		left = _parse_infix(left)
	_depth -= 1
	return left


func _parse_prefix() -> Dictionary:
	var tok := _cur()
	var t: int = tok["t"]
	match t:
		T.STR:
			_adv()
			return {"k": "Str", "v": tok["v"]}
		T.NUM:
			_adv()
			return {"k": "Num", "v": tok["v"]}
		T.K_TRUE:
			_adv()
			return {"k": "Bool", "v": true}
		T.K_FALSE:
			_adv()
			return {"k": "Bool", "v": false}
		T.K_NULL:
			_adv()
			return {"k": "Null"}
		T.LBRACK:
			return _parse_arr()
		T.LBRACE:
			return _parse_obj()
		T.STATEVAR:
			_adv()
			if _cur()["t"] == T.EQUALS:
				_adv()
				return {"k": "Assign", "target": tok["v"], "value": _parse_expr(0)}
			return {"k": "StateRef", "n": tok["v"]}
		T.TYPE:
			var name: String = tok["v"]
			if _peek_t(1) == T.LPAREN and (not OUIBuiltins.is_builtin(name) or name == "Action"):
				return _parse_comp()
			_adv()
			return {"k": "Ref", "n": name}
		T.BUILTIN:
			if _peek_t(1) == T.LPAREN:
				var call := _parse_comp()
				if not OUIBuiltins.is_builtin(call["name"]):
					call["fn"] = true
				return call
			_adv()
			return {"k": "Ref", "n": tok["v"]}
		T.IDENT:
			_adv()
			return {"k": "Ref", "n": tok["v"]}
		T.NOT:
			_adv()
			return {"k": "UnaryOp", "op": "!", "operand": _parse_expr(PREC_UNARY)}
		T.MINUS:
			_adv()
			return {"k": "UnaryOp", "op": "-", "operand": _parse_expr(PREC_UNARY)}
		T.LPAREN:
			_adv()
			var inner := _parse_expr(0)
			_eat(T.RPAREN)
			return inner
	_adv()
	return {"k": "Null"}


func _parse_infix(left: Dictionary) -> Dictionary:
	var tok := _cur()
	var t: int = tok["t"]
	if _BINOPS.has(t):
		_adv()
		var spec: Array = _BINOPS[t]
		return {"k": "BinOp", "op": spec[0], "left": left, "right": _parse_expr(spec[1])}
	if t == T.QUESTION:
		_adv()
		var then_b := _parse_expr(0)
		_eat(T.COLON)
		var else_b := _parse_expr(0)
		return {"k": "Ternary", "cond": left, "then": then_b, "else": else_b}
	if t == T.DOT:
		_adv()
		var ft := _cur()
		var field := "?"
		match ft["t"]:
			T.IDENT, T.TYPE, T.STR:
				field = String(ft["v"])
			T.NUM:
				field = OUIEcma.number_to_string(ft["v"])
			T.STATEVAR:
				field = String(ft["v"]).substr(1)
		_adv()
		return {"k": "Member", "obj": left, "field": field}
	if t == T.LBRACK:
		_adv()
		var index := _parse_expr(0)
		_eat(T.RBRACK)
		return {"k": "Index", "obj": left, "index": index}
	return left


func _parse_comp() -> Dictionary:
	var name: String = _cur()["v"]
	_adv()
	_eat(T.LPAREN)
	var args: Array = []
	while _cur()["t"] != T.RPAREN and _cur()["t"] != T.EOF:
		args.append(_parse_expr(0))
		if _cur()["t"] == T.COMMA:
			_adv()
	_eat(T.RPAREN)
	return {"k": "Comp", "name": name, "args": args}


func _parse_arr() -> Dictionary:
	_adv()
	var els: Array = []
	while _cur()["t"] != T.RBRACK and _cur()["t"] != T.EOF:
		els.append(_parse_expr(0))
		if _cur()["t"] == T.COMMA:
			_adv()
	_eat(T.RBRACK)
	return {"k": "Arr", "els": els}


func _parse_obj() -> Dictionary:
	_adv()
	var entries: Array = []
	while _cur()["t"] != T.RBRACE and _cur()["t"] != T.EOF:
		var kt := _cur()
		var key := "?"
		match kt["t"]:
			T.IDENT, T.STR, T.TYPE:
				key = String(kt["v"])
			T.NUM:
				key = OUIEcma.number_to_string(kt["v"])
			T.STATEVAR:
				key = String(kt["v"]).substr(1)
		_adv()
		_eat(T.COLON)
		entries.append([key, _parse_expr(0)])
		if _cur()["t"] == T.COMMA:
			_adv()
	_eat(T.RBRACE)
	return {"k": "Obj", "entries": entries}
