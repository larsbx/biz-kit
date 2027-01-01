#!/usr/bin/env python3
"""Derive an obligation's code-mutant candidates from the code its registry surface reaches.

The code is read as Elixir parses and compiles it. derive_ast.exs dumps each lib file's syntax tree
(Code.string_to_quoted/2 with columns, token metadata and every literal wrapped with its position) and
marks each node with what Elixir says of it: whether Macro.operator?/2 holds for it ("op"), whether
Macro.special_form?/2 does ("sf"), the function or macro the compiler resolved for a call there
("to", with aliases, imports, Kernel's auto-imports and a pipe's left counted), the module it is
in ("in"), the operator a target is ("top": the target if Macro.operator?/2 holds for it, else the
operator of Elixir's own modules that Elixir's inlining compiles to the same function, so
:erlang."=<"/2 is Kernel.<=/2's), and the module an alias names ("al"). The tool does not itself decide
whether a node is an operator or a special form, which function a call names or which module an alias
does: it reads those marks and holds them against its own fixed tables.

The lib must be modules of definitions (STOPS' first two rows, checked over every file whatever the
surface): a file holds `defmodule`s; a module's body def and defp clauses, attribute definitions
`@name value` (bar the compile callbacks CALLBACKS), alias, import, require (DIRECTIVES) and nested
`defmodule`s; and nothing refers to Module (COMPILER). Anything else defines code, or changes it as the
module compiles, in ways the tool does not read, and stops it.

The scope is computed from the obligation's `conformance.surface` (`Module.fun/arity`) through the
app's lib: every def or defp clause of a surface function, every clause of one a call in them resolves
to (at an arity a head's defaults cover, every clause of the full arity), transitively, and the
definition each module attribute read sees (however `@` is written: the last one before the read in
its module's file), with what that value reads and calls, transitively. The tool applies one rule table
(RULES) to every node in scope. It fails closed, by a check apart from the rules' visitor (Deriver): a
census (Census) walks every node in scope through its children, with no rule logic, and classifies each
by its own form, its marks and its position. Each node a rule names must carry exactly one site of that
rule (one application, which yields one candidate, or two for rules int and sigil above 0, before the
merge), or match the predicate of an exclusion class EXCLUSIONS names with its reason; a site for a
node the census does not name with that rule stops the tool. So does each kind STOPS lists: an operator
Elixir marks that neither a rule (RULE_OPS) nor the structure table (STRUCT_OPS) names, a node not
written as an operator whose target is one or the same function as one (`Kernel.+(n, 1)`, `&+/2`,
`:erlang."=<"(n, 3)`), any call to :erlang (ERLANG), a special form Elixir marks outside SPECIAL_FORMS,
a call Elixir does not resolve to exactly one target, a call the scope cannot follow, a module of the
lib as a value, an attribute read no definition before it defines, a literal of a kind no rule names,
a guarded `with` clause. Each stop exits 1 with the nodes listed, so a hole in the visitor cannot lose
a node silently.

A candidate is a code mutant without an expectation: `id`, `rule`, `target`, `anchor` (whole lines,
widened upward until they occur once in the file) and `replacement`, and `recorded`, the id of the
obligation's recorded code mutant (formal/mutants/<obligation>.json) that yields the same file, or
null. Two candidates that yield the same file are one, the first in (file, line, column, rule) order.
The output is deterministic.

usage: derive.py [--root DIR] --obligation ID [--ast FILE] [--out FILE]
       derive.py --table
--ast reads the helper's output (`elixir formal/mutants/derive_ast.exs FILE...`, one JSON line per
file, with the file's sha256, which must match the file, and the sha256 of the helper that dumped it,
which must match derive_ast.exs as it is) instead of running it. --table prints the tables
formal/README.md states. Exit 0 with the JSON report ({obligation, surface, scope, rules, exclusions,
candidates}) on --out or stdout; 1 when the tool fails closed; 2 on a usage error (an unknown
obligation, no conformance surface, no elixir, a lib that does not compile, a syntax tree not of its
file's current text or not dumped by the helper as it is). The report counts, per rule, the nodes it
names (one site each), the candidates they yield and those left after the merge (distinct), and, per
exclusion class, its nodes.
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HELPER = Path(__file__).with_name("derive_ast.exs")
FRESH = "mutated"

# The rule table: (rule, the nodes it names, the mutation). formal/README.md states it (--table).
RULES = (
    ("rel", "each comparison `<`, `<=`, `>`, `>=`, `==`, `!=`, `===`, `!==`",
     "flipped at its boundary: `<` with `<=`, `>` with `>=`, `==` with `!=`, `===` with `!==`"),
    ("drop", "each operand of an `and`, `or`, `&&` or `||` chain (same operator, any depth; a parenthesized "
     "operand is a chain of its own)",
     "dropped with the operator that joins it; in a chain written over several lines, made the "
     "operator's unit (`true` for `and` and `&&`, `false` for `or` and `||`), which leaves the lines"),
    ("arith", "each binary `+`, `-` and `*`", "`+` and `-` swapped, `*` made `+`"),
    ("not", "each `not` and `!`", "dropped"),
    ("int", "each integer literal", "moved by one, up and (above 0) down"),
    ("sigil", "each run of digits in a sigil's text", "moved by one, up and (above 0) down"),
    ("str", "each string literal delimited by `\"`", "`x` appended"),
    ("atom", "each atom literal written without quotes, bar `nil`, `true` and `false`",
     "replaced by `:mutated` (a keyword key by `mutated:`)"),
    ("nil", "each `nil`", "replaced by `:mutated`"),
    ("bool", "each `true` and `false`", "negated"),
    ("is_nil", "each call Elixir resolves to `Kernel.is_nil/1`",
     "negated: `not` added, or the `not` or `!` before it dropped"),
    ("filter", "each call Elixir resolves to `Enum.filter/2` or `Enum.reject/2`",
     "the other: its callee written `Enum.reject` or `Enum.filter`"),
    ("last", "each call Elixir resolves to `Kernel.hd/1` or `List.last/1`",
     "the other: its callee written `List.last` or `hd`"),
    ("with", "each `<-` clause of a `with`",
     "made vacuous: its right side replaced by a value its pattern matches (each pin unpinned, each "
     "variable starting with `_` made `nil`)"),
    ("cond", "each `cond` condition", "made `false`"),
    ("refusal", "each refusal atom (the atom of an `{:error, atom}` literal)",
     "replaced by the first, in sorted order, of the other refusal atoms in scope in its file"),
    ("update", "each field of a map update `%{m | k: v}`", "kept: `v` replaced by `m.k`"),
)
# Nodes a rule names that get no candidate: (class, the nodes, the reason).
EXCLUSIONS = (
    ("block key", "the keys `do`, `else`, `after`, `rescue` and `catch` of the keyword list that ends a call's "
     "arguments (rule atom)", "syntax, not a value"),
    ("capture", "the integer arity `n` of a capture `&f/n` (a `/` under `&` at which Elixir resolves no call, "
     "whose `f` it resolves to one function), and the index `N` of `&N` (rule int); any other capture's body is "
     "an expression, classified",
     "they name a function or an argument, not a value"),
    ("binding with", "a `with` clause whose pattern binds a variable: one not pinned, not an attribute and "
     "not starting with `_` (rule with)",
     "the clauses after it read the bound value, which no rule can invent"),
    ("literal cond", "a `cond` condition that is `true` or `false` (rule cond)", "rule bool negates it"),
    ("kept field", "a map update field whose value is already `m.k` (rule update)",
     "it keeps the field already"),
)

REL = {"<": "<=", "<=": "<", ">": ">=", ">=": ">", "==": "!=", "!=": "==", "===": "!==", "!==": "==="}
BOOL = {"and", "or", "&&", "||"}
ARITH = {"+": "-", "-": "+", "*": "+"}
# The operators (name, operand count) the rules name. Whether a node is an operator is Elixir's mark ("op").
RULE_OPS = {**{(f, 2): "rel" for f in REL}, **{(f, 2): "drop" for f in BOOL}, **{(f, 2): "arith" for f in ARITH},
            ("not", 1): "not", ("!", 1): "not"}
# The operators that are structure, with the reason; any other operator in scope stops the tool.
CONCAT_OPS = {("<>", 2), ("++", 2), ("--", 2), ("..", 2), ("in", 2)}
SHAPE_OPS = {("|>", 2), ("=", 2), ("|", 2), ("::", 2), ("when", 2), ("<-", 2), ("\\\\", 2), ("^", 1), ("&", 1),
             ("@", 1)}
STRUCT_OPS = CONCAT_OPS | SHAPE_OPS
# The special forms (Elixir's mark "sf") that are not operators and are structure; any other in scope stops the
# tool (`for`, `try`, `receive`, `quote`, `super`, `import`, `__MODULE__`, ...).
SPECIAL_FORMS = ("__block__", "__aliases__", "{}", "%{}", "%", "<<>>", "fn", "->", "case", "cond", "with")
# The keys class block key names; any other key is an atom (rule atom).
BLOCK_KEYS = ("do", "else", "after", "rescue", "catch")
# The rules' calls: the target Elixir resolves (module, name, arity with a pipe's left counted) -> rule.
CALLS = {("Kernel", "is_nil", 1): "is_nil", ("Enum", "filter", 2): "filter", ("Enum", "reject", 2): "filter",
         ("Kernel", "hd", 1): "last", ("List", "last", 1): "last"}
SWAP = {"filter": "Enum.reject", "reject": "Enum.filter", "hd": "List.last", "last": "hd"}
DEFS = {("Kernel", "def", 1), ("Kernel", "def", 2), ("Kernel", "defp", 1), ("Kernel", "defp", 2)}
# What a module body may hold besides def and defp clauses, attribute definitions and nested modules: these
# special forms (Elixir's mark "sf"); and the attributes a definition may not set, as Elixir calls code they name
# when the module compiles or loads (Module's compile callbacks).
DIRECTIVES = ("alias", "import", "require")
CALLBACKS = ("before_compile", "after_compile", "after_verify", "on_definition", "on_load")
# The module a reference to which anywhere in the lib stops the tool, and the one a call to which in scope does.
COMPILER, ERLANG = "Module", ":erlang"
# Nodes no rule names, visited for the nodes inside them: (what, the reason they are not mutated).
STRUCTURE = (
    ("list and tuple literals as wholes", "their elements are mutated by their own kinds' rules"),
    ("sigil text other than its digits (regexes, word lists)", "no one-step change a rule could name"),
    ("the operators " + ", ".join(f"`{f}`" for f, _ in sorted(CONCAT_OPS)),
     "no one-step change keeps their operands' types"),
    ("the operators " + ", ".join(f"`{f}`" for f, _ in sorted(SHAPE_OPS)) + " (`@` as an attribute read, `&` as "
     "a capture, `<-` outside a `with`'s clauses)", "they shape calls, matches and clauses; the nodes inside "
     "them are classified"),
    ("the special forms " + ", ".join(f"`{f}`" for f in SPECIAL_FORMS) + " (the conditions of `cond` and the "
     "clauses of `with` are named above)", "they shape values and clauses; the nodes inside them are classified"),
    ("variables, a field access `x.name` (no parentheses, at which Elixir resolved no call and into which nothing "
     "is piped), the head of a def or defp clause, captures' targets that are not operators, and each call Elixir "
     "resolves to one function or macro that is neither the rules' nor an operator", "they name or shape; the nodes "
     "inside them are classified"),
)
# What the census stops on: (what, why). formal/README.md states it (--table).
STOPS = (
    ("in the app's lib, wherever the scope is: a statement of a file other than `defmodule`, or of a module's body "
     "other than a def or defp clause, an attribute definition `@name value` (bar " + ", ".join(f"`@{c}`" for c in
     CALLBACKS) + "), " + ", ".join(f"`{d}`" for d in DIRECTIVES) + " or a nested `defmodule` (`use`, `defstruct`, "
     "`defmacro`, `defdelegate`, `defimpl`, `defexception`, a variable or a `for` in a module's body, ...)",
     "the tool reads a module's functions and attributes from those statements only; any other defines code, or "
     "runs code as the module compiles, that it does not read"),
    (f"in the app's lib, wherever the scope is: a reference to `{COMPILER}` (a call, or the module as a value)",
     "it changes modules as they compile (their attributes, their definitions) in ways the tool does not read"),
    ("a node Elixir marks as an operator (`Macro.operator?/2`) that neither a rule nor the structure table names "
     "(`/`, a unary `-` or `+`, `**`, `~~~`, `^^^`, `<|>`, `|||`, ...)", "no rule names it"),
    ("a node not written as an operator whose target Elixir resolves to one (`Macro.operator?/2` of the "
     "target), or to the same function as one by Elixir's inlining: a call `Kernel.+(n, 1)` or "
     "`:erlang.\"=<\"(n, 3)`, a pipe into one `n |> Kernel.+(1)`, a capture `&+/2` or `&Kernel.+/2`, "
     "`Bitwise.band(a, b)`, each also through an attribute holding the module (`&@k.+/2`, `b |> @k.not`)",
     "the rules mutate operators as written only"),
    ("a node Elixir marks as a special form (`Macro.special_form?/2`) that is neither an operator nor in the "
     "structure table (`for`, `try`, `receive`, `quote`, `__MODULE__`, ...)", "no rule names it"),
    ("a call Elixir does not resolve, or resolves to more than one target (through a variable module, piped "
     "into with no parentheses `n |> m.f`, or of an anonymous function `f.(x)`)",
     "the tool cannot tell which function it calls"),
    (f"a call to a function of `{ERLANG}` (`{ERLANG}.hd(xs)`, `{ERLANG}.andalso(a, b)`)",
     "Elixir compiles its operators, guards and inlined functions to it (`:erlang.hd/1` is `Kernel.hd/1`'s, "
     "`:erlang.andalso/2` is `and`'s in a guard): the rules name them as Elixir writes them"),
    ("a call to a function or macro of the app's modules that no def or defp clause of the lib defines, or "
     "a call to `apply/2` or `apply/3`", "the scope cannot follow it"),
    ("a module of the app's lib as a value, not the left of a call or capture (`Function.capture(M, :f, 1)`, "
     "`raise M`, an attribute holding it)", "the code that reaches through it at run time is not followed"),
    ("a read of a module attribute that no definition `@name value` (however `@` is written) before it in its "
     "module's file defines", "it is nil there, or the tool cannot tell its value"),
    ("a float, a quoted atom, a string not delimited by `\"` (a heredoc), an interpolated string, a heredoc or "
     "interpolated sigil, a value no literal wraps", "no rule names it"),
    ("a `with` clause with a guard", "rule with cannot fill it"),
)


class FailClosed(Exception):
    """Nodes in scope that no rule, exclusion or structure covers."""

    def __init__(self, problems):
        self.problems = sorted(set(problems))
        super().__init__("\n".join(self.problems))


class UsageError(Exception):
    pass


class Problem(Exception):
    pass


# --- the dump -----------------------------------------------------------------------------------------
class Node:
    """A node with Elixir's marks: op (Macro.operator?), sf (Macro.special_form?), to (the call's resolved targets,
    (module, name, arity) each), mod (the module a resolved call is in), top (the operator a target is, or is the
    same function as, (module, name, arity)) and al (the module an alias names)."""
    __slots__ = ("form", "meta", "args", "op", "sf", "to", "mod", "top", "al")

    def __init__(self, form, meta, args, op=False, sf=False, to=(), mod=None, top=None, al=None):
        self.form, self.meta, self.args = form, meta, args
        self.op, self.sf, self.to, self.mod, self.top, self.al = op, sf, to, mod, top, al


class Atom:
    __slots__ = ("name",)

    def __init__(self, name):
        self.name = name


class Bin:
    __slots__ = ("text",)

    def __init__(self, text):
        self.text = text


class Float:
    __slots__ = ("text",)

    def __init__(self, text):
        self.text = text


def decode(j):
    if "n" in j:
        form = j["n"] if isinstance(j["n"], str) else decode(j["n"])
        return Node(form, j["m"], None if j["a"] is None else [decode(a) for a in j["a"]], j.get("op", False),
                    j.get("sf", False), tuple(tuple(t) for t in j.get("to", ())), j.get("in"),
                    tuple(j["top"]) if "top" in j else None, j.get("al"))
    [(kind, value)] = j.items()
    if kind == "list":
        return [decode(x) for x in value]
    if kind == "pair":
        return tuple(decode(x) for x in value)
    return {"atom": Atom, "bin": Bin, "int": int, "float": Float}[kind](value)


def helper_dump(paths):
    """The helper's dump of each path, by path (run with elixir)."""
    try:
        out = subprocess.run(["elixir", str(HELPER), *map(str, paths)], capture_output=True, text=True)
    except FileNotFoundError:
        raise UsageError("no elixir on PATH: run derive_ast.exs elsewhere and pass its output with --ast")
    if out.returncode != 0:
        raise UsageError(f"derive_ast.exs failed: {out.stderr.strip()[-2000:]}")
    return {d["file"]: d for d in map(json.loads, out.stdout.splitlines())}


def is_lit(x):
    return isinstance(x, Node) and x.form == "__block__" and x.args is not None and len(x.args) == 1 \
        and not isinstance(x.args[0], Node)


def lit_value(x):
    return x.args[0]


def children(x):
    if isinstance(x, Node):
        return ([x.form] if isinstance(x.form, Node) else []) + list(x.args or [])
    if isinstance(x, (list, tuple)):
        return list(x)
    return []


def is_var(x):
    """A variable: a node without args that Elixir does not mark as a special form (`__MODULE__` is one)."""
    return isinstance(x, Node) and isinstance(x.form, str) and x.args is None and not x.sf


def target(x):
    """The one function or macro Elixir resolved for a call at x, else None."""
    return x.to[0] if isinstance(x, Node) and len(x.to) == 1 else None


def attribute(x):
    """(name, value) of the module attribute at x: a call Elixir resolves to Kernel.@/1 with one argument `name` or
    `name(value)`, however `@` is written (`@name`, `@name value`, `Kernel.@(name(value))`); value is None for a
    read. None for any other node (a capture `&@/1`)."""
    if target(x) != ("Kernel", "@", 1) or not x.args or len(x.args) != 1:
        return None
    a = x.args[0]
    if is_var(a):
        return a.form, None
    if isinstance(a, Node) and isinstance(a.form, str) and a.args and len(a.args) == 1:
        return a.form, a.args[0]
    return None


def dot(x):
    """(left, name) of a remote call or field access `left.name`, else None."""
    if isinstance(x, Node) and isinstance(x.form, Node) and x.form.form == "." and x.form.args \
            and len(x.form.args) == 2 and isinstance(x.form.args[1], Atom):
        return x.form.args[0], x.form.args[1].name
    return None


def capture(x):
    """The `/` node of x if x is a capture `&f/n`: a `/` under `&` at which Elixir resolves no call, whose `f` it
    resolves to one function and whose `n` is an integer literal; else None."""
    if isinstance(x, Node) and x.form == "&" and x.args and len(x.args) == 1:
        s = x.args[0]
        if isinstance(s, Node) and s.form == "/" and s.args and len(s.args) == 2 and not s.to:
            f, arity = s.args
            if target(f) and is_lit(arity) and isinstance(lit_value(arity), int):
                return s
    return None


def is_sigil(x):
    return isinstance(x, Node) and isinstance(x.form, str) and x.form.startswith("sigil_")


def is_def(x):
    return target(x) in DEFS


def statements(x):
    """The statements of a block: its args if x is a `__block__` no literal wraps, else x alone."""
    return list(x.args) if isinstance(x, Node) and x.form == "__block__" and not is_lit(x) else [x]


def described(x):
    """A statement's kind, for a problem's text."""
    if target(x):
        return "a call to {}.{}/{}".format(*target(x))
    if isinstance(x, Node) and isinstance(x.form, str):
        return ("the special form " if x.sf else "the operator " if x.op else "") + f"`{x.form}`"
    return "a " + (type(x).__name__ if not isinstance(x, Node) else "call")


# --- one file: its text, positions and extents -------------------------------------------------------
class Source:
    def __init__(self, rel, text, tree, modules=()):
        self.rel, self.text, self.tree, self.modules = rel, text, tree, tuple(modules)
        self.starts = [0] + [m.end() for m in re.finditer("\n", text)]

    def off(self, pos):
        if "line" not in pos or "column" not in pos:
            raise Problem(f"{self.rel}: a node without a position")
        line, col = pos["line"], pos["column"]
        if not 1 <= line <= len(self.starts):
            raise Problem(f"{self.rel}:{line}:{col}: no such line")
        return self.starts[line - 1] + col - 1

    def where(self, x):
        m = x.meta if isinstance(x, Node) else {}
        return f"{self.rel}:{m.get('line', '?')}:{m.get('column', '?')}"

    def expect(self, at, token, x):
        if not self.text.startswith(token, at):
            raise Problem(f"{self.where(x)}: the source does not read {token!r} there "
                          f"(reads {self.text[at:at + len(token) + 8]!r})")

    def start(self, x):
        if isinstance(x, Node):
            if x.meta.get("parens"):
                return self.off(x.meta["parens"][0])
            best = self.off(x.meta) if "line" in x.meta and "column" in x.meta else None
        else:
            best = None
        for c in children(x):
            s = self.start(c)
            if s is not None and (best is None or s < best):
                best = s
        return best

    def end(self, x):
        """The offset just after x's last character."""
        if isinstance(x, Node) and x.meta.get("parens"):
            return self.closing(x.meta["parens"][0]["closing"])
        best = None
        if isinstance(x, Node):
            m = x.meta
            own = []
            if "end" in m:
                own.append(self.off(m["end"]) + 3)
            if "closing" in m:
                own.append(self.closing(m["closing"]))
            if is_lit(x):
                own.append(self.lit_end(x))
            elif is_var(x):
                own.append(self.off(m) + len(x.form))
            elif dot(x) and m.get("no_parens"):
                own.append(self.off(m) + len(dot(x)[1]))
            elif x.form == "__aliases__":
                last = x.args[-1]
                own.append(self.off(m.get("last", m)) + len(last.name if isinstance(last, Atom) else "__MODULE__"))
            elif is_sigil(x):
                own.append(self.sigil(x)[2])
            best = max(own) if own else None
        for c in children(x):
            e = self.end(c)
            if e is not None and (best is None or e > best):
                best = e
        return best

    def closing(self, pos):
        at = self.off(pos)
        for token in ("end", ">>", ")", "]", "}"):
            if self.text.startswith(token, at):
                return at + len(token)
        raise Problem(f"{self.rel}:{pos['line']}:{pos['column']}: no closing token there")

    def lit_end(self, x):
        v, m, at = lit_value(x), x.meta, self.off(x.meta)
        if isinstance(v, (int, Float)):
            self.expect(at, m["token"], x)
            return at + len(m["token"])
        if isinstance(v, Atom):
            if m.get("delimiter"):
                raise Problem(f"{self.where(x)}: atom {v.name!r} is written with quotes")
            if m.get("format") == "keyword":
                self.expect(at, v.name + ":", x)
                return at + len(v.name) + 1
            bare = v.name in {"true", "false", "nil"} or v.name in BLOCK_KEYS and self.text.startswith(v.name, at)
            token = v.name if bare else ":" + v.name
            self.expect(at, token, x)
            return at + len(token)
        if isinstance(v, Bin):
            delim = m.get("delimiter")
            if delim != '"':
                raise Problem(f"{self.where(x)}: a string delimited by {delim!r}")
            self.expect(at, delim, x)
            i = at + 1
            while not self.text.startswith(delim, i):
                if i >= len(self.text):
                    raise Problem(f"{self.where(x)}: unterminated string")
                i += 2 if self.text[i] == "\\" else 1
            return i + 1
        return at  # a list or tuple literal: its closing meta ends it

    def sigil(self, x):
        """(content offset, content, end offset) of a sigil without interpolation, whose one-character delimiter
        closes with one character."""
        at, name, delim = self.off(x.meta), x.form[len("sigil_"):], x.meta.get("delimiter", "")
        self.expect(at, "~" + name + delim, x)
        parts, mods = x.args[0].args, x.args[1]
        if len(delim) != 1 or not all(isinstance(p, Bin) for p in parts):
            raise Problem(f"{self.where(x)}: a heredoc or interpolated sigil")
        content, c0 = "".join(p.text for p in parts), at + 1 + len(name) + 1
        self.expect(c0, content, x)
        return c0, content, c0 + len(content) + 1 + len(mods if isinstance(mods, list) else [])


# --- scope --------------------------------------------------------------------------------------------
class App:
    """The app's lib as Elixir compiled it: each def or defp clause by the module the compiler put it in, each
    module attribute definition in source order, and the modules the lib defines. A file holds `defmodule`s only
    and a module's body def and defp clauses, attribute definitions, directives and nested modules only; any other
    statement, and any reference to Module anywhere, is a problem (`problems`)."""

    def __init__(self, sources):
        self.sources = sources  # rel -> Source
        self.clauses = {}  # (module, name) -> [(rel, node, lo, hi)]
        self.attrs = {}  # (module, name) -> [(rel, offset, value node)], in source order
        self.modules = set()
        self.problems = []
        for rel in sorted(sources):
            self.modules |= set(sources[rel].modules)
            self._file(sources[rel])
            stack = [sources[rel].tree]
            while stack:
                x = stack.pop()
                stack.extend(reversed(children(x)))
                if isinstance(x, Node) and (x.al == COMPILER or any(t[0] == COMPILER for t in x.to)):
                    self.problems.append(f"{sources[rel].where(x)}: a reference to {COMPILER}, which changes modules "
                                         "as they compile in ways the tool does not read")

    def _file(self, src):
        todo = [(x, None) for x in statements(src.tree)]
        while todo:
            x, module = todo.pop(0)
            a = attribute(x) if module else None
            if isinstance(x, Node) and x.form == "defmodule" and x.args and len(x.args) == 2 \
                    and (target(x) == ("Kernel", "defmodule", 2) or not (module or x.to)):
                todo[:0] = [(y, x) for y in statements(self._body(src, x))]
            elif module is None:
                self.problems.append(f"{src.where(x)}: {described(x)} outside a module, where the tool reads "
                                     "`defmodule` only")
            elif is_def(x):
                self._clause(src, x)
            elif a and a[1] is not None and a[0] not in CALLBACKS:
                self.attrs.setdefault((x.mod, a[0]), []).append((src.rel, src.start(x), a[1]))
            elif not (isinstance(x, Node) and x.sf and x.form in DIRECTIVES):
                what = f"the attribute @{a[0]}, which has Elixir call code," if a else described(x)
                self.problems.append(f"{src.where(x)}: {what} in a module's body, where the tool reads def and "
                                     "defp clauses, attribute definitions, " + ", ".join(DIRECTIVES)
                                     + " and `defmodule` only")

    def _body(self, src, x):
        block = x.args[1]
        if isinstance(block, list) and len(block) == 1 and isinstance(block[0], tuple) and is_lit(block[0][0]) \
                and isinstance(lit_value(block[0][0]), Atom) and lit_value(block[0][0]).name == "do":
            return block[0][1]
        self.problems.append(f"{src.where(x)}: a `defmodule` whose body the tool cannot read")
        return []

    def _clause(self, src, x):
        head = x.args[0]
        if isinstance(head, Node) and head.form == "when":
            head = head.args[0]
        if not isinstance(head, Node) or not isinstance(head.form, str):
            self.problems.append(f"{src.where(x)}: a def head the tool cannot read")
            return
        args = head.args or []
        defaults = sum(1 for a in args if isinstance(a, Node) and a.form == "\\\\")
        self.clauses.setdefault((x.mod, head.form), []).append((src.rel, x, len(args) - defaults, len(args)))

    def defined(self, module, name, arity):
        return any(lo <= arity <= hi for _, _, lo, hi in self.clauses.get((module, name), ()))

    def calls(self, rel, x):
        """The (module, name, arity) of each app function a call in x resolves to, and (rel, node) of each
        attribute read in x."""
        out, reads = set(), []
        stack = [x]
        while stack:
            y = stack.pop()
            stack.extend(children(y))
            if not isinstance(y, Node):
                continue
            for module, name, arity in y.to:
                if (module, name, arity) == ("Kernel", "@", 1):
                    a = attribute(y)
                    if a and a[1] is None:
                        reads.append((rel, y))
                elif name == "apply" and module in ("Kernel", ERLANG) and arity in (2, 3):
                    raise Problem(f"{self.sources[rel].where(y)}: a call through {module}.apply/{arity}, which the "
                                  "tool cannot follow")
                elif self.defined(module, name, arity):
                    out.add((module, name, arity))
                elif module in self.modules:
                    raise Problem(f"{self.sources[rel].where(y)}: a call to {module}.{name}/{arity}, which no def "
                                  "or defp clause of the lib defines")
        return out, reads

    def scope(self, surface):
        """The clauses surface reaches, by file, and the attribute definitions they read, transitively. A call at an
        arity a clause's defaults cover reaches every clause of its full arity, which Elixir's generated function
        calls."""
        todo, seen = [], set()
        for entry in surface:
            m = re.fullmatch(r"((?:[A-Z]\w*\.)*[A-Z]\w*)\.([a-z_]\w*[?!]?)/(\d+)", entry)
            if not m or not self.defined(m.group(1), m.group(2), int(m.group(3))):
                raise UsageError(f"surface {entry}: no such function in the app's lib")
            todo.append((m.group(1), m.group(2), int(m.group(3))))
        clauses, attrs, read = [], [], set()
        while todo:
            key = todo.pop()
            if key in seen:
                continue
            seen.add(key)
            module, name, arity = key
            for rel, node, lo, hi in self.clauses[(module, name)]:
                if lo <= arity <= hi:
                    todo.append((module, name, hi))
                    if (rel, id(node)) not in {(r, id(n)) for r, n, _ in clauses}:
                        clauses.append((rel, node, f"{module}.{name}/{lo if lo == hi else f'{lo}..{hi}'}"))
                        out, reads = self.calls(rel, node)
                        todo.extend(sorted(out - seen))
                        self.read(reads, read, attrs, todo, seen)
        return clauses, attrs

    def read(self, reads, read, attrs, todo, seen):
        """The definition each read sees, the last before it in its module's file, and what its value reads and
        calls, transitively. A read no definition precedes stops the tool."""
        for rel, x in reads:
            name = attribute(x)[0]
            at = self.sources[rel].start(x)
            before = [(o, v) for r, o, v in self.attrs.get((x.mod, name), ()) if r == rel and o < at]
            if not before:
                raise Problem(f"{self.sources[rel].where(x)}: @{name} is read, but no definition of it in {x.mod} "
                              "comes before the read (there it is nil)")
            offset, value = before[-1]
            if (rel, offset) in read:
                continue
            read.add((rel, offset))
            attrs.append((rel, value, f"{x.mod} @{name}"))
            out, more = self.calls(rel, value)
            todo.extend(sorted(out - seen))
            self.read(more, read, attrs, todo, seen)


# --- rules --------------------------------------------------------------------------------------------
class Deriver:
    """The rules' visitor: it records a site per node a rule names (the nodes of an exclusion class get none);
    Census checks it."""

    def __init__(self):
        self.sites = []  # (rel, offset, rule, node, data)
        self.problems = []
        self.bools = []  # (source, node) of each and, or, && and ||

    def site(self, src, rule, x, data=None, at=None):
        self.sites.append((src.rel, (src.start(x) or 0) if at is None else at, rule, x, data))

    def visit_root(self, src, x):
        try:
            self.visit(src, x, None, None)
        except Problem as p:
            self.problems.append(str(p))

    def visit(self, src, x, parent, role):
        if isinstance(x, list):
            for c in x:
                self.visit(src, c, parent, "block" if role == "block" else "elem")
            return
        if isinstance(x, tuple):
            self.visit(src, x[0], x, "block key" if role == "block" else "key")
            self.visit(src, x[1], x, "value")
            return
        if not isinstance(x, Node):
            at = src.where(parent) if isinstance(parent, Node) else src.rel
            raise Problem(f"{at}: a bare {type(x).__name__} where the tool expects a node")
        try:
            self.node(src, x, parent, role)
        except Problem as p:
            self.problems.append(str(p))

    def visit_args(self, src, x, role):
        """x's arguments; a keyword list that ends them holds block keys (`do:`, `else:`, ...)."""
        for i, c in enumerate(x.args or []):
            self.visit(src, c, x, "block" if i == len(x.args) - 1 and isinstance(c, list) else role)

    def node(self, src, x, parent, role):
        f = x.form
        if is_lit(x):
            return self.literal(src, x, role)
        if is_var(x):
            return
        if role == "head":  # a def head: its name is no call; a guard's first operand is the head
            if f == "when" and x.op:
                self.visit(src, x.args[0], x, "head")
                return self.visit_args_from(src, x, 1)
            return self.visit_args(src, x, "arg")
        rule = CALLS.get(target(x)) if role != "capture" else None
        if isinstance(f, Node):  # a remote call, a field access or an anonymous call
            d = dot(x)
            if d:
                left, name = d
                if rule:
                    self.call(src, x, parent, role, rule)
                if isinstance(left, Node) and left.form != "__aliases__":
                    self.visit(src, left, x, "left")
            else:
                self.visit(src, f.args, x, "fun")
            return self.visit_args(src, x, "arg")
        if is_sigil(x):
            c0, content, _ = src.sigil(x)
            for m in re.finditer(r"\d+", content):
                self.site(src, "sigil", x, (m.start(), m.group()), at=c0 + m.start())
            return
        if f == "__aliases__":
            return
        if x.op:
            return self.operator(src, x)
        if is_def(x):
            self.visit(src, x.args[0], x, "head")
            return self.visit_args_from(src, x, 1)
        if f == "cond":
            [(_, clauses)] = x.args[0]
            for clause in clauses:
                [condition] = clause.args[0]
                if not (is_lit(condition) and isinstance(lit_value(condition), Atom)
                        and lit_value(condition).name in ("true", "false")):  # else class literal cond
                    self.site(src, "cond", condition)
            return self.visit_args(src, x, "arg")
        if f == "%{}" and len(x.args) == 1 and isinstance(x.args[0], Node) and x.args[0].form == "|":
            self.update(src, x.args[0])
        if rule:
            self.call(src, x, parent, role, rule)
        if f == "with":
            for clause in x.args[:-1]:
                if isinstance(clause, Node) and clause.form == "<-":
                    self.with_clause(src, clause)
        self.visit_args(src, x, "with-clause" if f == "with" else "arg")

    def visit_args_from(self, src, x, i):
        for k, c in enumerate(x.args[i:], i):
            self.visit(src, c, x, "block" if k == len(x.args) - 1 and isinstance(c, list) else "arg")

    def literal(self, src, x, role):
        v = lit_value(x)
        if isinstance(v, Atom):
            if v.name in ("true", "false"):
                self.site(src, "bool", x, v.name)
            elif v.name == "nil":
                self.site(src, "nil", x)
            elif role == "block key" and v.name in BLOCK_KEYS:
                return  # class block key
            else:
                src.lit_end(x)
                self.site(src, "atom", x, v.name)
        elif isinstance(v, int):
            self.site(src, "int", x, v)
        elif isinstance(v, Bin):
            src.lit_end(x)
            self.site(src, "str", x)
        elif isinstance(v, list):
            self.visit(src, v, x, "elem")
        elif isinstance(v, tuple):
            a, b = v
            if is_lit(a) and isinstance(lit_value(a), Atom) and lit_value(a).name == "error" \
                    and is_lit(b) and isinstance(lit_value(b), Atom) \
                    and lit_value(b).name not in ("true", "false", "nil"):
                self.site(src, "refusal", b, lit_value(b).name)
            self.visit(src, a, x, "elem")
            self.visit(src, b, x, "elem")
        else:
            raise Problem(f"{src.where(x)}: a {type(v).__name__} literal, which no rule names")

    def operator(self, src, x):
        f, args = x.form, x.args
        key = (f, len(args))
        rule = RULE_OPS.get(key)
        if rule in ("rel", "arith", "not"):
            self.site(src, rule, x, f, at=src.off(x.meta))
        elif rule == "drop":
            self.bools.append((src, x))
        elif f == "&" and capture(x) is not None:
            # `&f/n`: the arity n is class capture; f is visited (a module that is a literal is mutated)
            return self.visit(src, args[0].args[0], args[0], "capture")
        elif f == "&" and len(args) == 1 and isinstance(args[0], int):
            return  # `&N`: the index N is class capture
        elif f == "@" and len(args) == 1 and is_var(args[0]):
            return  # an attribute read: its definition is in scope
        elif key == ("|>", 2):
            self.visit(src, args[0], x, "arg")
            self.visit(src, args[1], x, "piped")
            return
        for c in args:  # structure, or an operator the census stops on: the operands are visited
            self.visit(src, c, x, "arg")

    def call(self, src, x, parent, role, rule):
        """A site of rule is_nil, filter or last for a call Elixir resolved to one of their functions."""
        if rule == "is_nil":
            if role == "piped":
                raise Problem(f"{src.where(x)}: a piped is_nil/1, which rule is_nil cannot negate")
            return self.site(src, "is_nil", x, parent if isinstance(parent, Node) and parent.form in ("not", "!")
                             and parent.op else None)
        name = target(x)[1]
        at = src.off(x.meta)
        src.expect(at, dot(x)[1] if dot(x) else x.form, x)
        a, b = (src.start(dot(x)[0]) if dot(x) else at), at + len(name)
        old, new = src.text[a:b], SWAP[name]
        k = 0
        while k < min(len(old), len(new)) and old[k] == new[k]:
            k += 1
        k = old.rfind(".", 0, k) + 1  # the module part kept where it is written the same
        self.site(src, rule, x, (a + k, b, new[k:]), at=a + k)

    def update(self, src, bar):
        m, fields = bar.args
        if not is_var(m) or not isinstance(fields, list):
            raise Problem(f"{src.where(bar)}: a map update of something other than a variable")
        for key, value in fields:
            if not (is_lit(key) and isinstance(lit_value(key), Atom) and key.meta.get("format") == "keyword"):
                raise Problem(f"{src.where(bar)}: a map update key that is not a keyword key")
            k = lit_value(key).name
            d = dot(value)
            if not (d and value.meta.get("no_parens") and is_var(d[0]) and d[0].form == m.form
                    and d[1] == k):  # else class kept field
                self.site(src, "update", value, f"{m.form}.{k}")

    def with_clause(self, src, clause):
        pattern, right = clause.args
        binds, edits = [], []

        def walk(p, pinned=False):
            if isinstance(p, (list, tuple)):
                for c in p:
                    walk(c, pinned)
                return
            if not isinstance(p, Node):
                return
            if p.form == "when":
                raise Problem(f"{src.where(p)}: a `with` clause with a guard, which rule with cannot fill")
            if p.form == "^":
                edits.append((src.off(p.meta), src.off(p.meta) + 1, ""))
                return
            if p.form == "@":
                return  # an attribute: a fixed value, as written
            if is_var(p):
                if p.form.startswith("_"):
                    edits.append((src.start(p), src.end(p), "nil"))
                else:
                    binds.append(p.form)
                return
            for c in children(p):
                walk(c)

        walk(pattern)
        if binds:
            return  # class binding with
        a, b = src.start(pattern), src.end(pattern)
        value, last = [], a
        for s, e, new in sorted(edits):
            value += [src.text[last:s], new]
            last = e
        value.append(src.text[last:b])
        self.site(src, "with", right, "".join(value))

    # --- candidates -----------------------------------------------------------------------------------
    def chains(self):
        """Each and/or/&&/|| chain: (source, root, operands), flattened through unparenthesized left operands."""
        inner = set()
        for src, x in self.bools:
            left = x.args[0]
            if isinstance(left, Node) and left.form == x.form and not left.meta.get("parens"):
                inner.add(id(left))
        out = []
        for src, x in self.bools:
            if id(x) in inner:
                continue
            operands, y = [x.args[1]], x
            while True:
                left = y.args[0]
                if isinstance(left, Node) and left.form == x.form and not left.meta.get("parens"):
                    operands.insert(0, left.args[1])
                    y = left
                else:
                    operands.insert(0, left)
                    break
            out.append((src, x, operands))
        return out


# --- the census: every node in scope, apart from the rules' visitor ----------------------------------
def binds(p):
    """Whether pattern p binds a variable: one not pinned (`^v`), not an attribute (`@a`), not `_`-led."""
    if isinstance(p, Node):
        if p.form in ("^", "@"):
            return False
        if is_var(p):
            return not p.form.startswith("_")
    return any(binds(c) for c in children(p))


class Census:
    """Every node of the roots in scope, found by a walk through children() that holds no rule logic, each
    classified by its own form, Elixir's marks and its position: `named` holds a key (rule, node id, sub) per node
    a rule names, `excluded` a (class, source, node) per node of an exclusion class, and `problems` each node the
    tables do not cover. account() then holds the visitor's sites against it."""

    def __init__(self, modules):
        self.modules = modules  # the modules of the app's lib
        self.named = {}  # (rule, id(node), sub) -> (source, node, what)
        self.excluded = []  # (class, source, node)
        self.problems = []
        self.up = {}  # id of a node, list or tuple -> its parent

    def walk(self, src, root):
        stack = [(root, None)]
        while stack:
            x, parent = stack.pop()
            if isinstance(x, (Node, list, tuple)):
                self.up[id(x)] = parent
                stack.extend((c, x) for c in reversed(children(x)))
            try:
                self.classify(src, x, parent)
            except Problem as p:
                self.problems.append(str(p))

    def name(self, rule, src, x, what, sub=None):
        self.named[(rule, id(x), sub)] = (src, x, what)

    def exclude(self, cls, src, x):
        self.excluded.append((cls, src, x))

    def classify(self, src, x, parent):
        if isinstance(x, (list, tuple)):
            return  # a keyword list, a clause list, a pair: its elements are classified
        if not isinstance(x, Node):
            return self.bare(src, x, parent)
        if is_lit(x):
            return self.literal(src, x)
        if is_var(x):
            return self.written(src, x)
        f = x.form
        if isinstance(f, Node):
            return self.call(src, x, parent)
        if f == ".":
            if not (isinstance(parent, Node) and parent.form is x):
                raise Problem(f"{src.where(x)}: a `.` that is no call's")
            return
        if is_sigil(x):
            return self.sigil(src, x)
        if self.head(x, parent):
            return  # the head of a def or defp clause: a name and its patterns, classified
        if x.op:
            return self.operator(src, x, parent)
        if x.sf:
            return self.special(src, x)
        self.resolved(src, x, parent, f"{f}/{len(x.args)}")

    def head(self, x, parent):
        if is_def(parent) and parent.args[0] is x:
            return True
        return isinstance(parent, Node) and parent.form == "when" and parent.op and parent.args[0] is x \
            and is_def(self.up.get(id(parent))) and self.up[id(parent)].args[0] is parent

    def resolved(self, src, x, parent, what):
        """A call: Elixir must have resolved it to one target; the rules' calls are named."""
        if len(x.to) != 1:
            raise Problem(f"{src.where(x)}: a call {what} that Elixir "
                          + ("does not resolve" if not x.to else f"resolves to {len(x.to)} targets"))
        self.written(src, x)
        if x.to[0][0] == ERLANG:
            raise Problem("{}: a call to {}.{}/{}, the module Elixir compiles its operators, guards and inlined "
                          "functions to".format(src.where(x), *x.to[0]))
        rule = CALLS.get(x.to[0])
        if rule and not self.captured(x, parent):
            module, name, arity = x.to[0]
            self.name(rule, src, x, f"the call {module}.{name}/{arity}")

    def written(self, src, x):
        """A node not written as an operator (a variable's shape, a call) whose target Elixir marks as one, or as
        the same function as one."""
        if x.top:
            via = "" if x.top == x.to[0] else ", as {}.{}/{}".format(*x.to[0])
            raise Problem("{}: the operator {}.{}/{} not written as an operator{}".format(src.where(x), *x.top, via))

    def captured(self, x, parent):
        """Whether x is the `f` of a capture `&f/n`."""
        return isinstance(parent, Node) and capture(self.up.get(id(parent))) is parent and parent.args[0] is x

    def bare(self, src, v, parent):
        """A value no literal wraps: a module or function name, `&N`'s index or a sigil's text, else a problem."""
        if isinstance(parent, Node) and is_lit(parent):
            return  # the literal's own value
        grand = self.up.get(id(parent))
        if isinstance(v, Atom) and isinstance(parent, Node) and (
                parent.form == "__aliases__" or parent.form == "." and len(parent.args) == 2
                and parent.args[1] is v):
            return
        if isinstance(v, int) and isinstance(parent, Node) and parent.form == "&" and parent.args[0] is v:
            return self.exclude("capture", src, parent)
        if isinstance(v, Bin) and isinstance(parent, Node) and parent.form == "<<>>" and is_sigil(grand) \
                and grand.args[0] is parent:
            return
        if isinstance(v, int) and isinstance(parent, list) and is_sigil(grand) and grand.args[1] is parent:
            return  # a sigil's modifiers
        at = src.where(parent) if isinstance(parent, Node) else src.rel
        raise Problem(f"{at}: a bare {type(v).__name__} where the tool expects a node")

    def literal(self, src, x):
        v = lit_value(x)
        if isinstance(v, Atom):
            if x.meta.get("delimiter"):
                raise Problem(f"{src.where(x)}: atom {v.name!r} is written with quotes")
            if v.name in ("true", "false"):
                self.name("bool", src, x, f"`{v.name}`")
            elif v.name == "nil":
                self.name("nil", src, x, "`nil`")
            elif v.name in BLOCK_KEYS and self.block_key(x):
                self.exclude("block key", src, x)
            else:
                self.name("atom", src, x, f"the atom :{v.name}")
        elif isinstance(v, int):
            s = self.up.get(id(x))
            if isinstance(s, Node) and capture(self.up.get(id(s))) is s and s.args[1] is x:
                self.exclude("capture", src, x)
            else:
                self.name("int", src, x, f"the integer {v}")
        elif isinstance(v, Bin):
            if x.meta.get("delimiter") != '"':
                raise Problem(f"{src.where(x)}: a string delimited by {x.meta.get('delimiter')!r}")
            self.name("str", src, x, "a string")
        elif isinstance(v, tuple):
            a, b = v
            if is_lit(a) and isinstance(lit_value(a), Atom) and lit_value(a).name == "error" and is_lit(b) \
                    and isinstance(lit_value(b), Atom) and lit_value(b).name not in ("true", "false", "nil"):
                self.name("refusal", src, b, f"the refusal atom :{lit_value(b).name}")
        elif not isinstance(v, list):
            raise Problem(f"{src.where(x)}: a {type(v).__name__} literal, which no rule names")

    def block_key(self, x):
        """Whether x is a key of the keyword list that ends a call's arguments."""
        pair = self.up.get(id(x))
        keywords = self.up.get(id(pair)) if isinstance(pair, tuple) else None
        call = self.up.get(id(keywords)) if isinstance(keywords, list) else None
        return isinstance(call, Node) and not is_lit(call) \
            and pair[0] is x and bool(call.args) and call.args[-1] is keywords

    def call(self, src, x, parent):
        if not dot(x):
            raise Problem(f"{src.where(x)}: a call of an anonymous function, which Elixir does not resolve")
        left, name = dot(x)
        piped = isinstance(parent, Node) and parent.form == "|>" and parent.op and parent.args[1] is x
        if x.meta.get("no_parens") and not x.to and not piped \
                and not (isinstance(left, Node) and (left.form == "__aliases__" or is_lit(left))):
            return  # a field access `left.name`: Elixir resolved no call there, and nothing is piped into it
        what = (f"{left.form}." if is_var(left) else "") + f"{name}/{len(x.args) + piped}"
        self.resolved(src, x, parent, what)

    def sigil(self, src, x):
        text = x.args[0] if x.args else None
        if len(x.meta.get("delimiter", "")) != 1 or not (isinstance(text, Node) and text.form == "<<>>"
                                                         and all(isinstance(p, Bin) for p in text.args)):
            raise Problem(f"{src.where(x)}: a heredoc or interpolated sigil")
        for m in re.finditer(r"\d+", "".join(p.text for p in text.args)):
            self.name("sigil", src, x, f"the digits {m.group()} of a sigil", sub=m.start())

    def operator(self, src, x, parent):
        f, args = x.form, x.args
        n = len(args)
        rule = RULE_OPS.get((f, n))
        if rule == "drop":
            self.name("drop", src, args[1], f"an operand of {f}")
            left = args[0]
            if not (isinstance(left, Node) and left.form == f and not left.meta.get("parens")):
                self.name("drop", src, left, f"an operand of {f}")
        elif rule:
            self.name(rule, src, x, f"the operator {f}")
        elif f == "<-" and n == 2 and isinstance(parent, Node) and parent.form == "with" \
                and any(c is x for c in parent.args[:-1]):
            pattern, right = args
            if isinstance(pattern, Node) and pattern.form == "when":
                self.name("with", src, right, "a guarded `<-` clause of a `with`")
            elif binds(pattern):
                self.exclude("binding with", src, right)
            else:
                self.name("with", src, right, "a `<-` clause of a `with`")
        elif f == "/" and capture(parent) is x:
            pass  # `f/n` of a capture: its arity is classified where it is
        elif (f, n) in STRUCT_OPS:
            pass  # structure: the nodes inside are classified
        else:
            raise Problem(f"{src.where(x)}: operator {f} with {n} operand(s), which the table does not name")

    def special(self, src, x):
        f = x.form
        if f not in SPECIAL_FORMS:
            raise Problem(f"{src.where(x)}: the special form {f}, which the table does not name")
        parent = self.up.get(id(x))
        if f == "__aliases__" and x.al in self.modules \
                and not (isinstance(parent, Node) and parent.form == "." and parent.args[0] is x):
            raise Problem(f"{src.where(x)}: the module {x.al} of the app's lib as a value, through which code runs "
                          "that the scope does not follow")
        if f == "cond":
            self.cond(src, x)
        elif f == "%{}" and len(x.args) == 1 and isinstance(x.args[0], Node) and x.args[0].form == "|":
            self.update(src, x.args[0])

    def cond(self, src, x):
        try:
            [(_, clauses)] = x.args[0]
            conditions = []
            for clause in clauses:
                [condition] = clause.args[0]
                conditions.append(condition)
        except (TypeError, ValueError, AttributeError):
            raise Problem(f"{src.where(x)}: a `cond` whose clauses the tool cannot read")
        for condition in conditions:
            if is_lit(condition) and isinstance(lit_value(condition), Atom) \
                    and lit_value(condition).name in ("true", "false"):
                self.exclude("literal cond", src, condition)
            else:
                self.name("cond", src, condition, "a `cond` condition")

    def update(self, src, bar):
        m, fields = bar.args
        if not isinstance(fields, list) or not all(isinstance(p, tuple) for p in fields):
            raise Problem(f"{src.where(bar)}: a map update whose fields the tool cannot read")
        for key, value in fields:
            k = lit_value(key).name if is_lit(key) and isinstance(lit_value(key), Atom) else None
            d = dot(value)
            if d and value.meta.get("no_parens") and not value.args and is_var(m) and is_var(d[0]) \
                    and d[0].form == m.form and d[1] == k:
                self.exclude("kept field", src, value)
            else:
                self.name("update", src, value, f"the map update field {k}")


def account(census, sites):
    """Problems: a node the census names without a site of its rule, a site for a node the census does not name
    with that rule, a node with more than one site of a rule. sites: key -> [(source, node)]."""
    excluded = {id(x): cls for cls, _, x in census.excluded}
    problems = []
    for key, (src, x, what) in census.named.items():
        if key not in sites:
            problems.append(f"{src.where(x)}: {what} (rule {key[0]}) gets no candidate and falls in no "
                            "exclusion class")
    for key, hits in sites.items():
        src, x = hits[0]
        if key not in census.named:
            cls = excluded.get(key[1])
            problems.append(f"{src.where(x)}: a rule {key[0]} candidate for "
                            + (f"a node excluded as {cls}" if cls else "a node the table does not name there"))
        elif len(hits) > 1:
            problems.append(f"{src.where(x)}: rule {key[0]} applied {len(hits)} times to one node")
    return problems


def edit(src, a, b, new):
    """A candidate's (anchor, replacement): whole lines around text[a:b] replaced by new, widened upward until
    the anchor occurs once in the file."""
    text = src.text
    lo = text.rfind("\n", 0, a) + 1
    hi = text.find("\n", b)
    hi = len(text) if hi < 0 else hi
    while True:
        anchor = text[lo:hi]
        if anchor and text.count(anchor) == 1:
            break
        if lo == 0:
            raise Problem(f"{src.rel}: no unique anchor around offset {a}")
        lo = text.rfind("\n", 0, lo - 1) + 1
    replacement = text[lo:a] + new + text[b:hi]
    return anchor, replacement, text[:a] + new + text[b:]


def mutations(src, rule, x, data, refusals):
    """[(a, b, new)] for one site: text[a:b] replaced by new."""
    at = src.off(x.meta) if isinstance(x, Node) and "line" in x.meta else None
    if rule in ("rel", "arith"):
        src.expect(at, data, x)
        return [(at, at + len(data), (REL if rule == "rel" else ARITH)[data])]
    if rule == "not":
        token = "not" if data == "not" else "!"
        src.expect(at, token, x)
        e = at + len(token)
        while src.text[e] == " ":
            e += 1
        return [(at, e, "")]
    if rule == "int":
        src.expect(at, x.meta["token"], x)
        return [(at, at + len(x.meta["token"]), str(k)) for k in (data + 1, data - 1) if k >= 0]
    if rule == "sigil":
        c0, _, _ = src.sigil(x)
        i, digits = data
        n = int(digits)
        return [(c0 + i, c0 + i + len(digits), str(k)) for k in (n + 1, n - 1) if k >= 0]
    if rule == "str":
        e = src.lit_end(x)
        return [(e - 1, e - 1, "x")]
    if rule == "atom":
        if x.meta.get("format") == "keyword":
            src.expect(at, data + ":", x)
            return [(at, at + len(data), FRESH)]
        src.expect(at, ":" + data, x)
        return [(at, at + 1 + len(data), ":" + FRESH)]
    if rule == "nil":
        src.expect(at, "nil", x)
        return [(at, at + 3, ":" + FRESH)]
    if rule == "bool":
        src.expect(at, data, x)
        return [(at, at + len(data), "false" if data == "true" else "true")]
    if rule == "is_nil":
        if data is not None:  # `not is_nil(x)` or `!is_nil(x)`: the operator dropped
            return mutations(src, "not", data, data.form, refusals)
        return [(src.start(x), src.start(x), "not ")]
    if rule in ("filter", "last"):  # the callee, from its first character that differs
        return [data]
    if rule == "with":
        return [(src.start(x), src.end(x), data)]
    if rule == "cond":
        return [(src.start(x), src.end(x), "false")]
    if rule == "refusal":
        src.expect(at, ":" + data, x)
        others = sorted(refusals - {data})
        if not others:
            raise Problem(f"{src.where(x)}: refusal atom :{data} is the only one in scope in its file")
        return [(at, at + 1 + len(data), ":" + others[0])]
    if rule == "update":
        return [(src.start(x), src.end(x), data)]
    raise Problem(f"no rule {rule}")


def derive(sources, surface):
    """(report, candidates) for surface over sources ({rel: Source}); raises FailClosed."""
    try:
        app = App(sources)
        if app.problems:
            raise FailClosed(app.problems)
        clauses, attrs = app.scope(surface)
    except Problem as p:
        raise FailClosed([str(p)])
    census, d = Census(app.modules), Deriver()
    for rel, root, _ in clauses + attrs:
        census.walk(sources[rel], root)
        d.visit_root(sources[rel], root)
    chains = d.chains()  # each boolean node is a chain's root or one of its left operands
    sites = {}  # (rule, node id, sub) -> [(source, node)]: what the visitor found, held against the census
    for rel, _, rule, x, data in d.sites:
        sites.setdefault((rule, id(x), data[0] if rule == "sigil" else None), []).append((sources[rel], x))
    for src, _, operands in chains:
        for o in operands:
            sites.setdefault(("drop", id(o), None), []).append((src, o))
    d.problems += census.problems + account(census, sites)
    refusals = {}  # file -> the refusal atoms in scope there
    for rel, _, rule, _, data in d.sites:
        if rule == "refusal":
            refusals.setdefault(rel, set()).add(data)
    raw = []  # (rel, offset, rule, [(a, b, new)])
    for rel, offset, rule, x, data in d.sites:
        src = sources[rel]
        try:
            raw.append((rel, offset, rule, mutations(src, rule, x, data, refusals.get(rel, set()))))
        except Problem as p:
            d.problems.append(str(p))
    for src, x, operands in chains:
        try:
            spans = [(src.start(o), src.end(o)) for o in operands]
            if "\n" in src.text[src.start(x):src.end(x)]:  # over several lines: each operand made the unit
                unit = "true" if x.form in ("and", "&&") else "false"
                edits = [(a, b, unit) for a, b in spans]
            else:
                edits = [(spans[0][0], spans[1][0], "")] + [(spans[i - 1][1], spans[i][1], "")
                                                            for i in range(1, len(spans))]
            raw.append((src.rel, src.start(x), "drop", edits))
        except Problem as p:
            d.problems.append(str(p))
    if d.problems:
        raise FailClosed(d.problems)
    counts = {rule: {"nodes": 0, "candidates": 0, "distinct": 0} for rule, _, _ in RULES}
    for rule, _, _ in census.named:
        counts[rule]["nodes"] += 1
    seen, candidates, index = {}, [], {}
    for rel, offset, rule, edits in sorted(raw, key=lambda r: (r[0], r[1], r[2])):
        src = sources[rel]
        for a, b, new in edits:
            try:
                anchor, replacement, mutated = edit(src, a, b, new)
            except Problem as p:
                raise FailClosed([str(p)])
            if mutated == src.text:
                raise FailClosed([f"{rel}: rule {rule} at offset {a} changes nothing"])
            counts[rule]["candidates"] += 1
            if (rel, mutated) in seen:
                continue
            counts[rule]["distinct"] += 1
            line = src.text.count("\n", 0, a) + 1
            column = a - src.starts[line - 1] + 1
            key = (rule, Path(rel).stem, line, column)
            index[key] = index.get(key, -1) + 1
            cid = f"{rule}-{Path(rel).stem}-{line}-{column}-{index[key]}"
            seen[(rel, mutated)] = cid
            candidates.append({"id": cid, "rule": rule, "target": rel, "anchor": anchor,
                               "replacement": replacement})
    scope = {}
    for rel, _, name in clauses:
        scope.setdefault(rel, {"functions": [], "attributes": []})
        if name not in scope[rel]["functions"]:
            scope[rel]["functions"].append(name)
    for rel, _, name in attrs:
        scope.setdefault(rel, {"functions": [], "attributes": []})
        if name not in scope[rel]["attributes"]:
            scope[rel]["attributes"].append(name)
    for v in scope.values():
        v["functions"].sort()
        v["attributes"].sort()
    report = {"scope": dict(sorted(scope.items())), "rules": counts,
              "exclusions": {cls: sum(c == cls for c, _, _ in census.excluded) for cls, _, _ in EXCLUSIONS}}
    return report, candidates


def load_sources(root, app, dumps=None):
    lib = Path(root) / "apps" / app / "lib"
    rels = sorted(str(p.relative_to(root)) for p in lib.rglob("*.ex"))
    if not rels:
        raise UsageError(f"no .ex file under {lib}")
    if dumps is None:
        by_path = helper_dump([Path(root) / r for r in rels])
        dumps = {str(Path(k).resolve().relative_to(Path(root).resolve())): v for k, v in by_path.items()}
    missing = [r for r in rels if r not in dumps]
    if missing:
        raise UsageError(f"no syntax tree for {', '.join(missing)}")
    helper = hashlib.sha256(HELPER.read_bytes()).hexdigest()
    sources = {}
    for r in rels:
        data = (Path(root) / r).read_bytes()
        if dumps[r].get("sha256") != hashlib.sha256(data).hexdigest():
            raise UsageError(f"the syntax tree given for {r} is not of its current text")
        if dumps[r].get("helper") != helper:
            raise UsageError(f"the syntax tree given for {r} was not dumped by {HELPER.name} as it is: dump it again")
        sources[r] = Source(r, data.decode("utf-8"), decode(dumps[r]["ast"]), dumps[r]["modules"])
    return sources


def mark_recorded(root, obligation, sources, candidates):
    path = Path(root) / "formal/mutants" / f"{obligation}.json"
    if not path.exists():
        for c in candidates:
            c["recorded"] = None
        return
    files = {}
    for m in json.loads(path.read_text(encoding="utf-8"))["mutants"]:
        if m["kind"] == "code" and m["target"] in sources:
            text = sources[m["target"]].text
            if text.count(m["anchor"]) == 1:
                files.setdefault((m["target"], text.replace(m["anchor"], m["replacement"], 1)), m["id"])
    for c in candidates:
        text = sources[c["target"]].text
        c["recorded"] = files.get((c["target"], text.replace(c["anchor"], c["replacement"], 1)))


def table():
    """RULES, EXCLUSIONS, STRUCTURE and STOPS as Markdown tables (a `|` in a cell escaped)."""
    def row(*cells):
        return "| " + " | ".join(c.replace("|", "\\|") for c in cells) + " |"
    rows = [row("rule", "nodes", "mutation"), "|---|---|---|"]
    rows += [row(f"`{r}`", nodes, what) for r, nodes, what in RULES]
    rows += ["", row("excluded", "nodes", "why"), "|---|---|---|"]
    rows += [row(c, nodes, why) for c, nodes, why in EXCLUSIONS]
    rows += ["", row("not mutated", "why"), "|---|---|"]
    rows += [row(what, why) for what, why in STRUCTURE]
    rows += ["", row("stops the tool", "why"), "|---|---|"]
    rows += [row(what, why) for what, why in STOPS]
    return "\n".join(rows) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=str(ROOT))
    parser.add_argument("--obligation")
    parser.add_argument("--ast", help="the helper's output, one JSON line per file")
    parser.add_argument("--out")
    parser.add_argument("--table", action="store_true")
    args = parser.parse_args(argv)
    if args.table:
        sys.stdout.write(table())
        return 0
    try:
        if not args.obligation:
            raise UsageError("--obligation is required")
        registry = json.loads((Path(args.root) / "formal/registry.json").read_text(encoding="utf-8"))
        o = registry["obligations"].get(args.obligation)
        if not o or not (o.get("conformance") or {}).get("surface"):
            raise UsageError(f"{args.obligation}: no such obligation with a conformance surface")
        dumps = None
        if args.ast:
            dumps = {}
            for line in Path(args.ast).read_text(encoding="utf-8").splitlines():
                d = json.loads(line)
                p = Path(d["file"])
                dumps[str(p.resolve().relative_to(Path(args.root).resolve()) if p.is_absolute() else p)] = d
        sources = load_sources(args.root, o["app"], dumps)
        report, candidates = derive(sources, o["conformance"]["surface"])
    except UsageError as e:
        print(f"derive.py: {e}", file=sys.stderr)
        return 2
    except FailClosed as e:
        print("derive.py: FAIL CLOSED: nodes in scope that no rule, exclusion or structure covers:",
              *e.problems, sep="\n  ", file=sys.stderr)
        return 1
    mark_recorded(args.root, args.obligation, sources, candidates)
    out = json.dumps({"obligation": args.obligation, "surface": o["conformance"]["surface"], **report,
                      "candidates": candidates}, indent=1, ensure_ascii=False) + "\n"
    if args.out:
        Path(args.out).write_text(out, encoding="utf-8")
    else:
        sys.stdout.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
