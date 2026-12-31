#!/usr/bin/env python3
"""Classify a Quint spec into the shape grammar of the `local` sameness method, or reject it.

`local` (formal_layer §1.8) needs a spec whose state is a tuple of finite sets, each action
instance and the invariant of these forms, for components X, Y:

    Guard  ::= ⋀ ∀x∈X. p x  ∧  Ex           Ex ::= ⊤ | ∃x∈X. q x     (one ∃ at most)
    Update ::= X′ = {x∈X | k x} ∪ C          (C a constant set)
    Inv    ::= ⋀ ∀x∈X. ∀y∈Y. ψ(x, y)         (width ≤ 2)

where p, q, k and ψ read no state but their bound elements. An action instance fixes the
nondet choices of `step`; its parameters, `pure val`s and the guard constant are then
constants and fold away, and `def`s and local `val`s are inlined. A var that no guard (of
any instance, in either mode) and not the invariant reads is `unread`: no component's step
depends on it, so a Lean twin may forget it as a ghost, and its update may be any expression
the classifier reads that always yields a value (form `ghost`), so it never disables its
action. The classifier reads forms: it never evaluates a
predicate on a state, and it rejects whatever it does not recognise, which leaves the
obligation to a weaker sameness method. It is trusted (§6.1 risk 2): its tests are
test_shape.py.

The JSON also lists the `alphabet`: each action instance as its action's name and its
arguments, as Quint literals; `formal_vectors quint-local` compares it with Lean's.

With `--method reachable` it reads the spec for the `reachable` method instead (formal layer
F2, D2 and D7), whose family runs every action instance at every state Lean reaches: each
action body, after any `val`s, must be one `all { … }` whose conjuncts are guards and an
assignment to every var, exactly once; any other body is rejected with its reason. The vars
may be of any type and the guards and the invariant of any form the classifier reads. The JSON
then names the method, an instance's form in a mode is its number of guard conjuncts, or
`never`, and the fence counts are `local`'s; `formal_vectors quint-reach` reads it.

Usage: shape.py FILE SPEC [--guard GUARDED] [--invariant obligation] [--step step]
[--method local|reachable] prints the reading as JSON, and each rejection on a line of
stderr; exit 0 if everything classified, 1 if anything was rejected, 2 if the spec could not
be read or the classifier failed. In either reading, the action instances and the invariant
are those of the guarded and the control spec alike: an alphabet or an invariant that
depends on the guard constant is rejected.
"""
import argparse
import json
import re
import sys
from collections import Counter
from itertools import count
from pathlib import Path
from typing import NamedTuple


class QuintError(Exception):
    """The text is not a spec this classifier reads."""


class Reject(Exception):
    """An action instance or invariant outside the grammar."""


# Reading: tokens, then the declarations of one module.

TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|(?P<tok>"[^"\n]*"|\d+|[A-Za-z_]\w*|=>|->|==|!=|<=|>=|::'
                   r"|[-+*/%^<>=(){}\[\],.:'|&])", re.S)
KEYWORDS = {"module", "import", "export", "const", "var", "val", "def", "pure", "action", "temporal",
            "run", "type", "nondet", "all", "any", "and", "or", "implies", "iff", "not", "if", "else", "true",
            "false", "match", "assume"}


class Tok(NamedTuple):
    text: str
    line: int


def tokenize(text, line=1):
    toks, at = [], 0
    while at < len(text):
        m = TOKEN.match(text, at)
        if not m:
            raise QuintError(f"line {line + text.count(chr(10), 0, at)}: unexpected {text[at]!r}")
        if m.group("tok"):
            toks.append(Tok(m.group("tok"), line + text.count("\n", 0, at)))
        at = m.end()
    return toks


def module_text(text, name):
    """(the body of `module name { … }`, the line it starts on), braces matched outside comments
    and strings."""
    code = re.sub(r'//[^\n]*|/\*.*?\*/|"[^"\n]*"', lambda m: re.sub(r"[^\n]", " ", m.group()), text, flags=re.S)
    for m in re.finditer(rf"\bmodule\s+{re.escape(name)}\s*\{{", code):
        depth = 0
        for at in range(m.end() - 1, len(code)):
            depth += {"{": 1, "}": -1}.get(code[at], 0)
            if depth == 0:
                return text[m.end():at], text.count("\n", 0, m.end()) + 1
        raise QuintError(f"module {name} is not closed")
    raise QuintError(f"no module {name}")


class Decl(NamedTuple):
    params: tuple
    body: tuple


class Parser:
    """Recursive descent over the Quint the pilot specs use; anything else is an error."""

    def __init__(self, toks, end_line):
        self.toks, self.i, self.end = toks, 0, Tok("<end>", end_line)

    def peek(self, k=0):
        at = self.i + k
        return self.toks[at] if at < len(self.toks) else self.end

    def at(self, *texts):
        return self.peek().text in texts

    def next(self):
        tok = self.peek()
        self.i += 1
        return tok

    def fail(self, what):
        tok = self.peek()
        raise QuintError(f"line {tok.line}: {what}, found {tok.text!r}")

    def expect(self, text):
        if not self.at(text):
            self.fail(f"expected {text!r}")
        return self.next()

    def ident(self):
        tok = self.peek()
        if not re.fullmatch(r"[A-Za-z_]\w*", tok.text) or tok.text in KEYWORDS:
            self.fail("expected a name")
        return self.next().text

    def listed(self, item, close):
        """item (, item)* [,] close — the opening token already read."""
        items = []
        while not self.at(close):
            items.append(item())
            if not self.at(close):
                self.expect(",")
        self.expect(close)
        return items

    # Types: only the text is kept (a var must be a Set).
    def type_(self):
        start = self.i
        self._type()
        return "".join(t.text for t in self.toks[start:self.i])

    def _type(self):
        if self.at("("):
            self.next()
            self.listed(self._type, ")")
            if self.at("=>"):
                self.next()
                self._type()
        elif self.at("{"):
            self.next()
            self.listed(lambda: (self.ident(), self.expect(":"), self._type()), "}")
        else:
            self.ident()
            if self.at("["):
                self.next()
                self.listed(self._type, "]")
        if self.at("->"):
            self.next()
            self._type()

    def sum_type(self):
        while True:
            self.ident()
            if self.at("("):
                self.next()
                self._type()
                self.expect(")")
            if not self.at("|"):
                return
            self.next()

    def param(self):
        name = self.ident()
        if self.at(":"):
            self.next()
            self.type_()
        return name

    def params(self):
        if not self.at("("):
            return ()
        self.next()
        return tuple(self.listed(self.param, ")"))

    def module(self):
        """{kind: {name: …}} of the module's declarations."""
        spec = {"const": {}, "var": {}, "type": {}, "def": {}, "action": {}}
        while self.peek().text != "<end>":
            tok = self.next()
            kind = {"pure": "def", "val": "def", "def": "def"}.get(tok.text, tok.text)
            if kind not in spec:
                raise QuintError(f"line {tok.line}: unsupported declaration {tok.text!r}")
            if tok.text == "pure" and not self.at("val", "def"):
                self.fail("expected val or def")
            if tok.text == "pure":
                self.next()
            name = self.ident()
            if any(name in names for names in spec.values()):
                raise QuintError(f"line {tok.line}: {name} is declared twice")
            if kind in ("const", "var"):
                self.expect(":")
                spec[kind][name] = self.type_()
            elif kind == "type":
                self.expect("=")
                if self.at("|") or self.peek(1).text in ("|", "("):
                    if self.at("|"):
                        self.next()
                    self.sum_type()
                    spec["type"][name] = "<sum>"
                else:
                    spec["type"][name] = self.type_()
            else:
                params = self.params()
                if self.at(":"):
                    self.next()
                    self.type_()
                self.expect("=")
                spec[kind][name] = Decl(params, self.expr())
        return spec

    # Expressions, loosest binding first.
    def expr(self):
        if self.lambda_ahead():
            params = self.lambda_params()
            self.expect("=>")
            return ("lambda", params, self.expr())
        if self.at("val", "nondet", "pure"):
            kind = "nondet" if self.next().text == "nondet" else "val"
            if self.peek(-1).text == "pure":
                self.expect("val")
            name = self.ident()
            if self.at(":"):
                self.next()
                self.type_()
            self.expect("=")
            value = self.expr()
            return ("let", kind, name, value, self.expr())
        left = self.disjunction()
        if self.at("implies", "iff"):
            op = self.next().text
            return ("bin", op, left, self.expr())
        return left

    def lambda_ahead(self):
        if re.fullmatch(r"[A-Za-z_]\w*", self.peek().text) and self.peek(1).text == "=>":
            return True
        if not self.at("("):
            return False
        k = 1
        while re.fullmatch(r"[A-Za-z_]\w*", self.peek(k).text) and self.peek(k + 1).text in (",", ")"):
            if self.peek(k + 1).text == ")":
                return self.peek(k + 2).text == "=>"
            k += 2
        return False

    def lambda_params(self):
        if self.at("("):
            self.next()
            return tuple(self.listed(self.ident_or_blank, ")"))
        return (self.ident_or_blank(),)

    def ident_or_blank(self):
        return self.next().text if self.at("_") else self.ident()

    def infix(self, op, operand):
        items = [operand()]
        while self.at(op):
            self.next()
            items.append(operand())
        return items[0] if len(items) == 1 else (op, items)

    def disjunction(self):
        return self.infix("or", self.conjunction)

    def conjunction(self):
        return self.infix("and", self.comparison)

    def comparison(self):
        left = self.sum()
        if self.at("==", "!=", "<", ">", "<=", ">=", "->"):
            op = self.next().text
            return ("bin", op, left, self.sum())
        if self.at("="):
            if left[0] != "prime":
                self.fail("'=' assigns only a primed variable")
            self.next()
            return ("assign", left[1], self.sum())
        return left

    def binary(self, ops, operand):
        left = operand()
        while self.at(*ops):
            op = self.next().text
            left = ("bin", op, left, operand())
        return left

    def sum(self):
        return self.binary(("+", "-"), self.product)

    def product(self):
        return self.binary(("*", "/", "%"), self.unary)

    def unary(self):
        if self.at("-"):
            self.next()
            return ("bin", "-", ("lit", 0), self.unary())
        return self.binary(("^",), self.postfix)

    def postfix(self):
        e = self.atom()
        while True:
            if self.at("."):
                self.next()
                name = self.ident()
                e = ("dot", e, name, self.args() if self.at("(") else None)
            elif self.at("["):
                self.next()
                e = ("index", e, self.expr())
                self.expect("]")
            elif self.at("'"):
                if e[0] != "name":
                    self.fail("only a variable is primed")
                self.next()
                e = ("prime", e[1])
            else:
                return e

    def args(self):
        self.expect("(")
        return self.listed(self.expr, ")")

    def atom(self):
        tok = self.peek()
        if tok.text.isdigit():
            return ("lit", int(self.next().text))
        if tok.text.startswith('"'):
            return ("lit", self.next().text[1:-1])
        if tok.text in ("true", "false"):
            return ("lit", self.next().text == "true")
        if tok.text == "if":
            self.next()
            self.expect("(")
            cond = self.expr()
            self.expect(")")
            then = self.expr()
            self.expect("else")
            return ("if", cond, then, self.expr())
        if tok.text in ("all", "any", "and", "or") and self.peek(1).text == "{":
            self.next()
            self.next()
            return ({"all": "and", "and": "and"}.get(tok.text, tok.text), self.listed(self.expr, "}"))
        if tok.text == "not":
            self.next()
            self.expect("(")
            inner = self.expr()
            self.expect(")")
            return ("not", inner)
        if tok.text == "(":
            self.next()
            items = [self.expr()]
            while self.at(","):
                self.next()
                if self.at(")"):
                    break
                items.append(self.expr())
            self.expect(")")
            return items[0] if len(items) == 1 and self.peek(-2).text != "," else ("tuple", items)
        if tok.text == "[":
            self.next()
            return ("list", self.listed(self.expr, "]"))
        if tok.text == "{":
            self.next()
            if re.fullmatch(r"[A-Za-z_]\w*", self.peek().text) and self.peek(1).text == ":":
                return ("record", self.listed(lambda: (self.ident(), self.expect(":"), self.expr())[::2], "}"))
            block = self.expr()
            self.expect("}")
            return block
        name = self.ident()
        return ("app", name, self.args()) if self.at("(") else ("name", name)


def read(text, spec):
    body, line = module_text(text, spec)
    return Parser(tokenize(body, line), line + body.count("\n")).module()


# Values: constants fold to Python values; records are hashable.

class Record(tuple):
    """A Quint record value: its (field, value) pairs, sorted."""

    def field(self, name):
        for key, value in self:
            if key == name:
                return value
        raise Reject(f"a record has no field {name}")


def order(v):
    """A total order on values, for a deterministic enumeration of sets."""
    kinds = ((bool, 0), (int, 1), (str, 2), (Record, 4), (tuple, 3), (frozenset, 5))
    rank = next(r for t, r in kinds if isinstance(v, t))
    if isinstance(v, Record):
        return rank, tuple((k, order(x)) for k, x in v)
    if isinstance(v, tuple):
        return rank, tuple(order(x) for x in v)
    if isinstance(v, frozenset):
        return rank, tuple(sorted(order(x) for x in v))
    return rank, v


def elements(s):
    if not isinstance(s, frozenset):
        raise Reject("a choice or quantifier over a constant that is not a set")
    return sorted(s, key=order)


def project(value, name):
    if isinstance(value, Record):
        return value.field(name)
    if isinstance(value, tuple) and re.fullmatch(r"_[1-9]\d*", name) and int(name[1:]) <= len(value):
        return value[int(name[1:]) - 1]
    raise Reject(f"cannot read .{name} of a constant")


def quotient(a, b):
    """Quint's a / b: truncated toward zero, where Python's // floors. Its a % b is
    a - b * (a / b), with the dividend's sign."""
    if b == 0:
        raise Reject("a division by zero")
    return abs(a) // abs(b) * (1 if (a < 0) == (b < 0) else -1)


def power(a, b):
    """Quint's a ^ b, which it refuses for b < 0 and 0 ^ 0."""
    if b < 0 or a == b == 0:
        raise Reject(f"{a} ^ {b} is undefined")
    return a ** b


BINOPS = {"==": lambda a, b: a == b, "!=": lambda a, b: a != b, "<": lambda a, b: a < b,
          ">": lambda a, b: a > b, "<=": lambda a, b: a <= b, ">=": lambda a, b: a >= b,
          "+": lambda a, b: a + b, "-": lambda a, b: a - b, "*": lambda a, b: a * b,
          "/": quotient, "%": lambda a, b: a - b * quotient(a, b), "^": power,
          "iff": lambda a, b: a == b, "implies": lambda a, b: not a or b}
METHODS = {"contains": lambda s, x: x in s, "in": lambda x, s: x in s, "union": lambda a, b: a | b,
           "intersect": lambda a, b: a & b, "exclude": lambda a, b: a - b, "subseteq": lambda a, b: a <= b,
           "size": len, "to": lambda a, b: frozenset(range(a, b + 1))}
QUANTIFIERS = {"filter", "map", "forall", "exists"}


# Normal form: names resolved, constants folded, definitions inlined.

LIT_TRUE, LIT_FALSE = ("lit", True), ("lit", False)


def conj(items):
    flat = [x for i in items for x in (i[1] if i[0] == "and" else [i]) if x != LIT_TRUE]
    return LIT_FALSE if LIT_FALSE in flat else ("and", flat) if len(flat) > 1 else flat[0] if flat else LIT_TRUE


def disj(items):
    flat = [x for i in items for x in (i[1] if i[0] == "or" else [i]) if x != LIT_FALSE]
    return LIT_TRUE if LIT_TRUE in flat else ("or", flat) if len(flat) > 1 else flat[0] if flat else LIT_FALSE


def negate(e):
    return ("lit", not e[1]) if e[0] == "lit" else e[1] if e[0] == "not" else ("not", e)


def rebuild(e, f):
    """The normal-form node `e` with `f` applied to each of its sub-expressions, in order, and
    lists made tuples. Literal values, names, operators, bound ids and record field names are
    no sub-expressions: they are never traversed, whatever they spell."""
    match e:
        case ("lit" | "var" | "bound" | "param", _):
            return e
        case ("lambda", ids, body):
            return "lambda", ids, f(body)
        case ("record", fields):
            return "record", tuple((name, f(v)) for name, v in fields)
        case ("dot", recv, name, args):
            return "dot", f(recv), name, None if args is None else tuple(map(f, args))
        case ("app", op, args):
            return "app", op, tuple(map(f, args))
        case ("and" | "or" | "tuple" as kind, items):
            return kind, tuple(map(f, items))
        case ("bin", op, a, b):
            return "bin", op, f(a), f(b)
        case ("assign", var, v):
            return "assign", var, f(v)
        case ("not", _) | ("if", _, _, _):
            return e[0], *map(f, e[1:])
    raise AssertionError(f"no normal-form node {e!r}")


def children(e):
    found = []
    rebuild(e, found.append)
    return found


def nodes(e):
    yield e
    for child in children(e):
        yield from nodes(child)


def state_free(e):
    return not any(n[0] == "var" for n in nodes(e))


def canon(e):
    """`e` with bound variables numbered by first appearance: equal up to their names."""
    names = {}

    def go(x):
        match x:
            case ("bound", i):
                return "bound", names.setdefault(i, len(names))
            case ("lambda", ids, body):
                return "lambda", tuple(names.setdefault(i, len(names)) for i in ids), go(body)
        return rebuild(x, go)
    return go(e)


class Spec:
    def __init__(self, decls, guard):
        self.vars, self.defs, self.actions = decls["var"], decls["def"], decls["action"]
        self.consts, self.guard, self.fresh, self.memo = decls["const"], guard, count(), {}

    def norm(self, e, env, guard):
        match e:
            case ("lit", _):
                return e
            case ("name", n) if n in env:
                return env[n]
            case ("name", n) if n in self.vars:
                return ("var", n)
            case ("name", n) if n == self.guard and n in self.consts:
                return ("lit", guard)
            case ("name", n) if n in self.consts:
                raise Reject(f"constant {n} has no value at the instance")
            case ("name", "Bool"):
                return ("lit", frozenset({False, True}))
            case ("name", "Int" | "Nat"):
                raise Reject("a choice or quantifier over an infinite set")
            case ("name", n) if n in self.defs and not self.defs[n].params:
                key = (n, guard)
                if key not in self.memo:
                    self.memo[key] = self.norm(self.defs[n].body, {}, guard)
                return self.memo[key]
            case ("name", n) | ("app", n, _) if n in self.actions:
                raise Reject(f"action {n} is used inside an action")
            case ("name", n):
                raise Reject(f"unknown name {n}")
            case ("app", "Set", args):
                items = [self.norm(a, env, guard) for a in args]
                return ("lit", frozenset(i[1] for i in items)) if all(i[0] == "lit" for i in items) else \
                    ("app", "Set", items)
            case ("app", f, args) if f in self.defs and len(args) == len(self.defs[f].params):
                bound = {p: self.norm(a, env, guard) for p, a in zip(self.defs[f].params, args)}
                return self.norm(self.defs[f].body, bound, guard)
            case ("app", f, _):
                raise Reject(f"unknown operator {f}")
            case ("dot", recv, name, None):
                r = self.norm(recv, env, guard)
                return ("lit", project(r[1], name)) if r[0] == "lit" else ("dot", r, name, None)
            case ("dot", recv, name, [("lambda", (p,), body) as lam]) if name in QUANTIFIERS:
                r = self.norm(recv, env, guard)
                if r[0] == "lit":
                    values = [(x, self.norm(body, {**env, p: ("lit", x)}, guard)) for x in elements(r[1])]
                    if all(v[0] == "lit" for _, v in values):
                        return ("lit", {"filter": lambda: frozenset(x for x, v in values if v[1]),
                                        "map": lambda: frozenset(v[1] for _, v in values),
                                        "forall": lambda: all(v[1] for _, v in values),
                                        "exists": lambda: any(v[1] for _, v in values)}[name]())
                return ("dot", r, name, [self.norm(lam, env, guard)])
            case ("dot", recv, name, args):
                r, items = self.norm(recv, env, guard), [self.norm(a, env, guard) for a in args]
                if name in METHODS and all(x[0] == "lit" for x in (r, *items)):
                    return ("lit", METHODS[name](r[1], *(i[1] for i in items)))
                return ("dot", r, name, items)
            case ("lambda", params, body):
                ids = tuple(next(self.fresh) for _ in params)
                inner = {**env, **{p: ("bound", i) for p, i in zip(params, ids)}}
                return ("lambda", ids, self.norm(body, inner, guard))
            case ("let", "val", name, value, body):
                return self.norm(body, {**env, name: self.norm(value, env, guard)}, guard)
            case ("let", "nondet", *_):
                raise Reject("a nondet choice inside an action")
            case ("not", inner):
                return negate(self.norm(inner, env, guard))
            case ("and", items):
                return conj([self.norm(i, env, guard) for i in items])
            case ("or", items):
                return disj([self.norm(i, env, guard) for i in items])
            case ("any", _):
                raise Reject("any { … } outside step")
            case ("if", cond, then, other):
                c = self.norm(cond, env, guard)
                if c[0] == "lit":
                    return self.norm(then if c[1] else other, env, guard)
                return ("if", c, self.norm(then, env, guard), self.norm(other, env, guard))
            case ("bin", op, left, right):
                a, b = self.norm(left, env, guard), self.norm(right, env, guard)
                if a[0] == "lit" and b[0] == "lit":
                    return ("lit", BINOPS[op](a[1], b[1]))
                if op == "implies":
                    return b if a == LIT_TRUE else LIT_TRUE if LIT_FALSE == a or b == LIT_TRUE else \
                        negate(a) if b == LIT_FALSE else ("bin", op, a, b)
                return ("bin", op, a, b)
            case ("tuple", items):
                parts = [self.norm(i, env, guard) for i in items]
                return ("lit", tuple(p[1] for p in parts)) if all(p[0] == "lit" for p in parts) else \
                    ("tuple", parts)
            case ("record", fields):
                parts = [(f, self.norm(v, env, guard)) for f, v in fields]
                return ("lit", Record(sorted((f, p[1]) for f, p in parts))) if all(
                    p[0] == "lit" for _, p in parts) else ("record", parts)
            case ("assign", var, value):
                return ("assign", var, self.norm(value, env, guard))
            case ("prime", var):
                raise Reject(f"{var}' outside an assignment")
        raise Reject(f"unsupported expression {e[0]}")


# Forms.

def component(e):
    """X for `X` or `X.filter(k)`, k free of state."""
    match e:
        case ("var", x):
            return x
        case ("dot", ("var", x), "filter", [("lambda", (_,), keep)]) if state_free(keep):
            return x
    return None


def quantifier(e):
    """(kind, X) for ∀ or ∃ over a component with a state-free body, ¬∃ read as ∀."""
    match e:
        case ("dot", base, ("forall" | "exists") as kind, [("lambda", (_,), body)]):
            x = component(base)
            if x is None:
                raise Reject("a guard quantifies over a set that is not a component")
            if not state_free(body):
                raise Reject("a guard conjunct reads another component inside its quantifier")
            return kind, x
        case ("not", ("dot", _, "exists", _) as inner):
            return "forall", quantifier(inner)[1]
        case ("or", _):
            raise Reject("a disjunction is not a guard conjunct")
        case ("not", ("dot", _, "forall", _)):
            raise Reject("¬∀ is not a guard conjunct (the grammar spells it ∃¬)")
    raise Reject("a guard conjunct is not ∀ or ∃ over a component")


def update(var, e):
    keep = "keep" if e == ("var", var) else "filter" if component(e) == var else None
    match e:
        case _ if keep:
            return keep
        case ("lit", frozenset()):
            return "replace"
        case ("dot", base, "union", [("lit", frozenset())]) | ("dot", ("lit", frozenset()), "union", [base]):
            kept = update(var, base) if base[0] != "lit" else None
            if kept in ("keep", "filter"):
                return "add" if kept == "keep" else "filter+add"
    raise Reject(f"{var}' is not {{x ∈ {var} | keep x}} ∪ constants")


def normal_form(spec, decl, args, guard):
    """An action instance's normal form, or Reject."""
    return spec.norm(decl.body, {p: ("lit", a) for p, a in zip(decl.params, args)}, guard)


def parts(body):
    """A normal form's conjuncts: its guards and assignments."""
    return body[1] if body[0] == "and" else [body]


def reads(e):
    return {n[1] for n in nodes(e) if n[0] == "var"}


def guard_reads(body):
    return set().union(*(reads(i) for i in parts(body) if i[0] != "assign"))


def assignments(spec, items):
    """Reject unless the conjuncts `items` assign every var exactly once, and nothing else."""
    assigned = Counter(i[1] for i in items if i[0] == "assign")
    for var in spec.vars:
        if assigned[var] != 1:
            raise Reject(f"{var} is {'not assigned' if not assigned[var] else 'assigned twice'}")
    if set(assigned) - set(spec.vars):
        raise Reject(f"{sorted(set(assigned) - set(spec.vars))[0]} is assigned but is not a var")


def form(spec, body, unread):
    """The form of one action instance's normal form, or Reject; an unread var's update outside
    the grammar is a `ghost`."""
    if body == LIT_FALSE:
        return {"never": True}
    items = parts(body)
    assignments(spec, items)
    kinds = [quantifier(g) for g in items if g[0] != "assign"]
    exists = [x for kind, x in kinds if kind == "exists"]
    if len(exists) > 1:
        raise Reject("a guard has at most one ∃ conjunct")
    updates = {i[1]: ghost(i[1], i[2]) if i[1] in unread else update(i[1], i[2]) for i in items if i[0] == "assign"}
    return {"forall": sorted({x for kind, x in kinds if kind == "forall"}), "exists": exists[0] if exists else None,
            "updates": {var: updates[var] for var in spec.vars}}


TOTAL = set(METHODS) | QUANTIFIERS


def total(n):
    """A node yields a value whenever its operands do: no method but TOTAL's, `/` and `%` only
    by a nonzero constant, `^` only to a positive constant (Quint refuses 0^0 and i^j, j < 0)."""
    match n:
        case ("dot", _, name, args) if args is not None:
            return name in TOTAL
        case ("bin", "/" | "%", _, ("lit", int() as divisor)):
            return divisor != 0
        case ("bin", "^", _, ("lit", int() as power)):
            return power > 0
        case ("bin", "/" | "%" | "^", _, _):
            return False
    return True


def ghost(var, e):
    """An unread var's update: its grammar form, else `ghost` if it always yields a value."""
    try:
        return update(var, e)
    except Reject:
        if not all(map(total, nodes(e))):
            raise Reject(f"{var}' is not {{x ∈ {var} | keep x}} ∪ constants, and a ghost's update uses only "
                         "operators that always yield a value") from None
        return "ghost"


def literal(v):
    """A constant as Quint writes it."""
    match v:
        case bool():
            return "true" if v else "false"
        case int():
            return str(v)
        case str():
            return f'"{v}"'
        case Record():
            return "{ " + ", ".join(f"{k}: {literal(x)}" for k, x in v) + " }"
        case tuple():
            return "(" + ", ".join(map(literal, v)) + ")"
        case frozenset():
            return "Set(" + ", ".join(map(literal, elements(v))) + ")"
    raise AssertionError(f"no Quint literal for {v!r}")


def instances(spec, step, guard):
    """[(action, args, decl)] of every assignment of step's nondet choices, each once, in order,
    with the guard constant `guard`. An inline branch is an action of its own: step, or step[i]
    for the i-th branch of an `any`."""
    if step not in spec.actions:
        raise QuintError(f"no action {step}")
    choices, body = [], spec.actions[step].body
    while body[0] == "let" and body[1] == "nondet":
        _, _, name, value, body = body
        if value[0] != "dot" or value[2] != "oneOf" or value[3]:
            raise QuintError(f"nondet {name} is not a choice X.oneOf()")
        choices.append((name, value[1]))
    branches = list(enumerate(body[1])) if body[0] == "any" else [(None, body)]
    found = {}

    def choose(k, env):
        if k == len(choices):
            for i, branch in branches:
                if branch[0] in ("app", "name") and branch[1] in spec.actions:
                    name, args = branch[1], branch[2] if branch[0] == "app" else []
                    values = [spec.norm(a, env, guard) for a in args]
                    if any(v[0] != "lit" for v in values):
                        raise QuintError(f"step passes {name} an argument that is not a constant")
                    if len(values) != len(spec.actions[name].params):
                        raise QuintError(f"step passes {name} {len(values)} arguments for "
                                         f"{len(spec.actions[name].params)} parameters")
                    found.setdefault((name, tuple(v[1] for v in values)), None)
                else:
                    label = step if i is None else f"{step}[{i}]"
                    found.setdefault((label, tuple(env[n][1] for n, _ in choices)), branch)
            return
        name, domain = choices[k]
        for x in elements(spec.norm(domain, env, guard)[1]):
            choose(k + 1, {**env, name: ("lit", x)})
    choose(0, {})
    return [(name, args, Decl(tuple(n for n, _ in choices), branch) if branch else spec.actions[name])
            for (name, args), branch in found.items()]


def both_modes(spec, step):
    """(step's action instances, []) where they are alike in both modes, else ([], the reason):
    Lean's control step ranges over the guarded spec's instances (§1.1: δ° is the same structure
    under the guard constant false). Both readings read instances through it."""
    try:
        found, control = instances(spec, step, True), instances(spec, step, False)
        if [i[:2] for i in found] != [i[:2] for i in control]:
            raise Reject(f"its action instances differ with {spec.guard}: {len(found)} guarded, "
                         f"{len(control)} control")
    except (QuintError, Reject) as why:
        return [], [f"{step}: {why}"]
    return found, []


def fence_conjuncts(spec, decl):
    """The guard conjuncts present only when the guard constant is true (A9's count)."""
    def conjuncts(guard):
        body = spec.norm(decl.body, {p: ("param", p) for p in decl.params}, guard)
        return Counter(canon(i) for i in parts(body) if i[0] != "assign")
    try:
        return sum((conjuncts(True) - conjuncts(False)).values())
    except Reject:
        return None


def clauses(e, prefix=()):
    """The quantifier prefixes of a conjunction of ∀ clauses with state-free matrices."""
    if e == LIT_TRUE:
        return []
    if e[0] == "and":
        return [c for i in e[1] for c in clauses(i, prefix)]
    match e:
        case ("dot", base, "forall", [("lambda", (_,), body)]) if component(base):
            return clauses(body, prefix + (component(base),))
        case ("not", ("dot", base, "exists", [("lambda", (_,), body)])) if component(base):
            return clauses(negate(body), prefix + (component(base),))
        case ("bin", "implies", antecedent, consequent) if state_free(antecedent):
            return clauses(consequent, prefix)
    if state_free(e):
        return [list(prefix)]
    raise Reject("not a clause")


def invariant_form(spec, name):
    """(The invariant's normal form, None), or (None, why it has none): it must be a `val`, alike in
    both modes, so not reading the guard constant: the control checks it under the other value, and
    (E3) compares one invariant with Lean's. A Reject from reading it is the caller's. Both readings
    read the invariant through it."""
    if name not in spec.defs or spec.defs[name].params:
        return None, f"no val {name}"
    guarded, control = (canon(spec.norm(spec.defs[name].body, {}, mode)) for mode in (True, False))
    if guarded != control:
        return None, f"the invariant {name} reads {spec.guard}: the control would check another invariant"
    return guarded, None


def invariant(spec, name):
    """The invariant's clauses, and the vars it reads (all of them where it cannot be read)."""
    rejected = {"name": name, "rejected": f"the invariant {name} is not a conjunction of ∀∀ clauses of width ≤ 2"}
    try:
        guarded, why = invariant_form(spec, name)
        if why:
            return {"name": name, "rejected": why}, set(spec.vars)
        found = clauses(guarded)
    except Reject:
        return rejected, set(spec.vars)
    if any(len(c) > 2 for c in found):
        return rejected, set(spec.vars)
    unique = [c for i, c in enumerate(found) if c not in found[:i]]
    return {"name": name, "width": max((len(c) for c in found), default=0), "clauses": unique}, reads(guarded)


def classify(text, spec_name, guard="GUARDED", invariant_name="obligation", step="step"):
    decls = read(text, spec_name)
    spec = Spec(decls, guard)
    problems = [f"var {v}: {t} is not a Set" for v, t in decls["var"].items()
                if not re.fullmatch(r"Set\[.*\]", decls["type"].get(t, t))]
    found, refused = both_modes(spec, step)
    problems += refused
    modes = (("guarded", True), ("control", False))
    bodies, rejected = {}, Counter()
    for name, args, decl in found:
        for mode, value in modes:
            try:
                bodies[(name, args, mode)] = normal_form(spec, decl, args, value)
            except Reject as why:
                rejected[(name, mode, str(why))] += 1
    inv, readers = invariant(spec, invariant_name)
    readers = readers.union(*map(guard_reads, bodies.values()))
    unread = [v for v in spec.vars if v not in readers]
    actions = {}
    for name, args, decl in found:
        entry = actions.setdefault(name, {"instances": 0, "fence_conjuncts": fence_conjuncts(spec, decl),
                                          "guarded": [], "control": []})
        entry["instances"] += 1
        for mode, _ in modes:
            if (name, args, mode) not in bodies:
                continue
            try:
                shape = form(spec, bodies[(name, args, mode)], unread)
            except Reject as why:
                rejected[(name, mode, str(why))] += 1
                continue
            if shape not in entry[mode]:
                entry[mode].append(shape)
    return {"spec": spec_name, "guard": guard, "vars": list(decls["var"]), "unread": unread, "problems": problems,
            "instances": len(found), "actions": actions, "invariant": inv,
            "alphabet": [[name, *map(literal, args)] for name, args, _ in found],
            "rejected": [{"action": a, "mode": m, "instances": n, "reason": r}
                         for (a, m, r), n in rejected.items()]}


PLACES = {"or": "or { … }", "if": "if … else", "and": "a nested all { … }", "let": "a val"}


def parsed_children(e):
    """The sub-expressions of the parsed (not normalized) node `e`, by its kind, as `rebuild` gives
    a normal form's: literal values, names, operator names, lambda ids, a `val`'s name and record
    field names are none, whatever they spell."""
    match e:
        case ("lit" | "name" | "prime", _):
            return []
        case ("lambda", _, body):
            return [body]
        case ("let", _, _, value, body):
            return [value, body]
        case ("record", fields):
            return [v for _, v in fields]
        case ("dot", recv, _, args):
            return [recv, *(args or [])]
        case ("app", _, args):
            return list(args)
        case ("and" | "or" | "any" | "tuple" | "list", items):
            return list(items)
        case ("bin", _, a, b) | ("index", a, b):
            return [a, b]
        case ("assign", _, value) | ("not", value):
            return [value]
        case ("if", cond, then, other):
            return [cond, then, other]
    raise AssertionError(f"no parsed node {e!r}")


def raw_nodes(e):
    """The parsed expression `e` and its sub-expressions, through `parsed_children` alone."""
    yield e
    for child in parsed_children(e):
        yield from raw_nodes(child)


def conjunction(spec, body):
    """The reachable reading's one form (D7): after any `val`s, the parsed body is one `all { … }`
    whose conjuncts are guards and an assignment to every var, exactly once. Reject otherwise."""
    while body[0] == "let" and body[1] == "val":
        _, _, _, value, body = body
        for n in raw_nodes(value):
            if n[0] == "assign":
                raise Reject(f"{n[1]}' is assigned under a val")
    if body[0] != "and":
        raise Reject("the body is not one all { … }")
    for item in body[1]:
        inner = item[2] if item[0] == "assign" else item
        for n in raw_nodes(inner):
            if n[0] == "assign":
                place = "an assignment" if item[0] == "assign" else PLACES.get(item[0], "a guard conjunct")
                raise Reject(f"{n[1]}' is assigned under {place}")
    assignments(spec, body[1])


def read_invariant(spec, name):
    """The invariant's reading for `reachable`, any form `invariant_form` reads; and the vars it
    reads (all of them where it is not read)."""
    try:
        guarded, why = invariant_form(spec, name)
    except Reject as error:
        guarded, why = None, f"the invariant {name} is not read: {error}"
    if why:
        return {"name": name, "rejected": why}, set(spec.vars)
    return {"name": name}, reads(guarded)


def reachable(text, spec_name, guard="GUARDED", invariant_name="obligation", step="step"):
    """The reading of method `reachable` (D2, D7): `classify`'s instances, alphabet, unread vars
    and fence counts, each instance's form in each mode `{"guards": n}` (its guard conjuncts) or
    `{"never": true}`, and none of `local`'s grammar: vars of any type, guards and invariant of
    any form shape.py reads."""
    decls = read(text, spec_name)
    spec = Spec(decls, guard)
    found, problems = both_modes(spec, step)
    modes = (("guarded", True), ("control", False))
    bodies, forms, rejected = {}, {}, Counter()
    for name, args, decl in found:
        for mode, value in modes:
            try:
                bodies[(name, args, mode)] = body = normal_form(spec, decl, args, value)
                conjunction(spec, decl.body)
            except Reject as why:
                rejected[(name, mode, str(why))] += 1
                continue
            forms[(name, args, mode)] = {"never": True} if body == LIT_FALSE else \
                {"guards": sum(1 for i in parts(body) if i[0] != "assign")}
    inv, readers = read_invariant(spec, invariant_name)
    readers = readers.union(*map(guard_reads, bodies.values()))
    actions = {}
    for name, args, decl in found:
        entry = actions.setdefault(name, {"instances": 0, "fence_conjuncts": fence_conjuncts(spec, decl),
                                          "guarded": [], "control": []})
        entry["instances"] += 1
        for mode, _ in modes:
            shape = forms.get((name, args, mode))
            if shape is not None and shape not in entry[mode]:
                entry[mode].append(shape)
    return {"spec": spec_name, "guard": guard, "method": "reachable", "vars": list(decls["var"]),
            "unread": [v for v in spec.vars if v not in readers], "problems": problems, "instances": len(found),
            "actions": actions, "invariant": inv, "alphabet": [[name, *map(literal, args)] for name, args, _ in found],
            "rejected": [{"action": a, "mode": m, "instances": n, "reason": r} for (a, m, r), n in rejected.items()]}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("file", type=Path)
    parser.add_argument("spec")
    parser.add_argument("--guard", default="GUARDED")
    parser.add_argument("--invariant", default="obligation")
    parser.add_argument("--step", default="step")
    parser.add_argument("--method", choices=("local", "reachable"), default="local")
    args = parser.parse_args()
    try:
        reading = reachable if args.method == "reachable" else classify
        result = reading(args.file.read_text(encoding="utf-8"), args.spec, args.guard, args.invariant, args.step)
    except (OSError, QuintError, Reject) as error:
        print(f"{args.file}: {error}", file=sys.stderr)
        return 2
    except Exception as error:  # a classifier bug is a tool error, never a rejection (exit 1)
        print(f"{args.file}: shape.py failed: {type(error).__name__}: {error}", file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2, ensure_ascii=False))
    reasons = result["problems"] + [f"{r['action']} ({r['mode']}, {r['instances']} instances): {r['reason']}"
                                     for r in result["rejected"]] + [result["invariant"].get("rejected")]
    for reason in filter(None, reasons):
        print(reason, file=sys.stderr)
    return 1 if any(reasons) else 0


if __name__ == "__main__":
    sys.exit(main())
