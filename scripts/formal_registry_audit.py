#!/usr/bin/env python3
"""Formal registry v2 audit and ratchet.

Every Proof Bank catalog app has at least one obligation in
formal/registry.json or is listed uncovered. Each obligation names its Quint,
Lean, sameness and conformance evidence; its stated level must equal the level
that evidence supports (formal_registry.level), and against a base ref no
evidence quantity may shrink. The audit is static: the CI jobs run the
artifacts it checks are wired. It never claims that the Elixir implementation
refines a model.
"""
import argparse
import hashlib
import json
import posixpath
import re
import runpy
import subprocess
import sys
from functools import cache, partial, total_ordering
from importlib.util import module_from_spec, spec_from_file_location
from itertools import takewhile
from pathlib import Path
from typing import NamedTuple

# `python3 -I` puts no script directory on sys.path: load the v1 converter by path,
# and with it the library.
def load(name, path):
    spec = spec_from_file_location(name, path)
    loaded = module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


migrate = load("formal_registry_migrate", Path(__file__).with_name("formal_registry_migrate.py"))
lib = migrate.lib


@cache
def shape():
    """The sameness classifier, loaded once a mutant file's guards are counted."""
    return load("shape", Path(__file__).resolve().parents[1] / "formal/sameness/shape.py")


@cache
def runner():
    """The mutation runner, loaded once a plan flags its shards' toolchains."""
    return load("run", Path(__file__).resolve().parents[1] / "formal/mutants/run.py")


class Snapshot(NamedTuple):
    """A registry and its parsed mutant files, {obligation id: file}."""
    registry: dict
    mutants: dict
    migrated: bool = False


class Report(NamedTuple):
    problems: list
    warnings: list
    restated: list
    levels: dict
    covered: frozenset


def text_of(path):
    return path.read_text(encoding="utf-8") if path.is_file() else ""


# A5: Quint names, scoped to their module.

_NOISE = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\\n]|\\.)*"', re.S)


def blank(text):
    return re.sub(r"\S", " ", text)


def quint_spans(code):
    """{name: (start, end)} of the body of each top-level `module name { … }` block of code whose
    comments and strings are blanked."""
    spans, depth, name, start = {}, 0, None, 0
    for m in re.finditer(r"\bmodule\s+(\w+)\s*\{|[{}]", code):
        if m.group() == "}":
            depth -= 1
            if depth == 0 and name:
                spans[name] = (start, m.start())
        else:
            if depth == 0:
                name, start = m.group(1), m.end()
            depth += 1
    return spans


def quint_modules(source):
    """{name: body} of the top-level `module name { … }` blocks, braces matched
    with comments and strings blanked."""
    code = _NOISE.sub(lambda m: blank(m.group()), source)
    return {name: code[start:end] for name, (start, end) in quint_spans(code).items()}


def declares_val(body, name):
    """`val name` among a module body's top-level declarations: outside every `{ … }` block,
    and indented no deeper than the body's least indented line, so the local `val` of a
    brace-less def body is not one."""
    nested = re.compile(r"\{[^{}]*\}")
    while nested.search(body):
        body = nested.sub(" ", body)
    lines = [(len(line) - len(line.lstrip()), line.lstrip()) for line in body.splitlines() if line.strip()]
    top = min((indent for indent, _ in lines), default=0)
    declaration = re.compile(rf"(?:private\s+)?val\s+{re.escape(name)}\b")
    return any(indent == top and declaration.match(code) for indent, code in lines)


def imports(body, spec, guard, flag):
    return re.search(rf"\bimport\s+{re.escape(spec)}\s*\(\s*{re.escape(guard)}\s*=\s*{flag}\s*\)\s*\.\s*\*",
                     body) is not None


def quint_problems(root, ob, q):
    file = q["file"]
    if not (root / file).is_file():
        return []
    modules, guard = quint_modules(text_of(root / file)), q.get("guard_const", lib.DEFAULT_GUARD)
    names = dict.fromkeys([q["spec"], q["main"], *([q["control"]] if "control" in q else [])])
    instances = ([(q["main"], "true")] if q["main"] != q["spec"] else []) + (
        [(q["control"], "false")] if "control" in q else [])
    spec = modules.get(q["spec"])
    return ([f"{ob}: module {n} not declared in {file}" for n in names if n not in modules]
            + [f"{ob}: module {n} does not import {q['spec']}({guard} = {flag}).*"
               for n, flag in instances if n in modules and not imports(modules[n], q["spec"], guard, flag)]
            + [f"{ob}: val {v} not declared in module {q['spec']} of {file}"
               for v in (q["invariant"], *q["witnesses"]) if spec is not None and not declares_val(spec, v)]
            + ([f"{ob}: an obligation model needs a negative control module"]
               if file.startswith(lib.OBLIGATIONS) and "control" not in q else []))


# A7: sameness quotes, tripwires that force re-review when either side changes. Never evidence.

_QUINT_DECLARATION = re.compile(r"(?:pure\s+)?(?:val|def|action|run|temporal|const|var|type|import|export|assume)\b"
                                r"(?:\s+(\w+))?")


def quint_declarations(source, module):
    """{name: text} of a Quint module's top-level declarations, each from its keyword to the next
    one, comments dropped and whitespace collapsed; None if there is no such module. A
    declaration starts a line outside every `{ … }`, indented as the body's least indented line."""
    code = _NOISE.sub(lambda m: blank(m.group()), source)
    text = _NOISE.sub(lambda m: m.group() if m.group().startswith('"') else blank(m.group()), source)
    if module not in (spans := quint_spans(code)):
        return None
    start, end = spans[module]
    lines, at, depth = [], start, 0
    for line in code[start:end].splitlines(keepends=True):
        if line.strip():
            lines.append((at, depth, len(line) - len(line.lstrip())))
        depth += line.count("{") - line.count("}")
        at += len(line)
    top = min((indent for _, _, indent in lines), default=0)
    starts = [(at, m.group(1)) for at, depth, indent in lines if depth == 0 and indent == top
              if (m := _QUINT_DECLARATION.match(code, at + indent))]
    bounds = [at for at, _ in starts[1:]] + [end]
    return {name: " ".join(text[at:stop].split()) for (at, name), stop in zip(starts, bounds) if name}


_LEAN_DECLARATION = re.compile(r"\s*(?:@\[[^\]]*\]\s*)*"
                               r"(?:(?:private|protected|noncomputable|partial|nonrec|unsafe)\s+)*"
                               r"(?:theorem|lemma|def|abbrev|instance|opaque|structure|inductive|class)\s+([\w.'!?]+)")
_LEAN_SCOPE = re.compile(r"^[ \t]*(namespace|(?:noncomputable\s+)?section|end)\b[ \t]*([\w.']*)", re.M)


# As Lean.Parser.whitespace reads them: a block comment opens with `/-` and nests.
_LEAN_NESTING = re.compile(r"/-|-/")


def _comment_end(source, start):
    """The end of the block comment whose body starts at start, or None if it is unterminated."""
    depth = 1
    for mark in _LEAN_NESTING.finditer(source, start):
        depth += 1 if mark.group() == "/-" else -1
        if depth == 0:
            return mark.end()
    return None


def lean_code(source):
    """(source with comments and strings blanked, the spans of its doc comments)."""
    chars, docs, i = list(source), [], 0
    while i < len(source):
        if source.startswith("--", i):
            j = source.find("\n", i)
            j = len(source) if j < 0 else j
        elif source.startswith("/-", i):
            j = _comment_end(source, i + 2) or len(source)
            if source.startswith("/--", i):
                docs.append((i, j))
        elif source[i] == '"':
            j = (m.end() if (m := re.compile(r'"(?:[^"\\]|\\.)*"').match(source, i)) else len(source))
        else:
            i += 1
            continue
        chars[i:j] = [c if c == "\n" else " " for c in source[i:j]]
        i = j
    return "".join(chars), docs


def lean_doc_comments(source):
    """{full name: doc comment} of a Lean file's declarations that have one, each named by the
    namespaces open around it."""
    code, docs = lean_code(source)
    scopes, found, stack = list(_LEAN_SCOPE.finditer(code)), {}, []
    events = iter(scopes)
    event = next(events, None)
    for start, end in docs:
        while event and event.start() < end:
            kind, name = event.group(1), event.group(2)
            if kind == "namespace":
                stack.append(name.split("."))
            elif kind.endswith("section"):
                stack.append([])
            elif stack:
                stack.pop()
            event = next(events, None)
        if m := _LEAN_DECLARATION.match(code, end):
            found[".".join([part for parts in stack for part in parts] + [m.group(1)])] = source[start:end]
    return found


def quote_problems(root, ob, o):
    """Each sameness quote pairs a ```quint block of a Lean declaration's doc comment with the
    Quint declaration it transliterates: equal but for whitespace and Quint comments."""
    q, lean = o.get("quint"), o.get("lean")
    paths = [f"{LEAN_DIR}/{m}.lean" for m in lean["modules"] if (root / LEAN_DIR / f"{m}.lean").is_file()]
    if not (paths and (root / q["file"]).is_file()):
        return []  # A5 and A6 report the missing files
    docs = {name: doc for path in paths for name, doc in lean_doc_comments(text_of(root / path)).items()}
    quint = quint_declarations(text_of(root / q["file"]), q["spec"]) or {}
    problems = []
    for pair in o["sameness"]["quotes"]:
        name, defined = pair["lean"], pair["quint"]
        blocks = [" ".join(b.split()) for b in re.findall(r"```quint\n(.*?)```", docs.get(name, ""), re.S)]
        why = (f"no declaration {name} with a doc comment in {', '.join(paths)}" if name not in docs else
               f"the doc comment of {name} holds no ```quint block" if not blocks else
               f"module {q['spec']} of {q['file']} declares no {defined}" if defined not in quint else
               None if quint[defined] in blocks else
               f"no ```quint block in the doc comment of {name} is {q['spec']}'s {defined}, whitespace aside")
        problems += [f"{ob}: quote {name} ↔ {defined}: {why}"] if why else []
    return problems


# A6: Lean, static. RegistryPins is the authoritative name and statement check.

LEAN_DIR = "formal/lean"
PROOF_CI = Path(__file__).resolve().parents[1] / LEAN_DIR / "proof_ci.py"


@cache
def proof_ci():
    """The globals of formal/lean/proof_ci.py, the CI shards' runner, read without writing bytecode."""
    return runpy.run_path(str(PROOF_CI))


def lean_inventory(root):
    """(The Lean proof inventory: the default targets each CI shard builds, replays with leanchecker
    --fresh and axiom-audits, with receipts the coverage job verifies; the problem when proof_ci
    rejects the project.) Planned coverage, not its execution."""
    try:
        return proof_ci()["inventory"](root / LEAN_DIR), None
    except (OSError, ValueError, KeyError, TypeError) as error:
        return [], f"invalid Lean proof inventory: {error}"


def lean_declares(source, name):
    short = re.escape(name.rsplit(".", 1)[-1])
    return re.search(r"^\s*(?:@\[[^\]]*\]\s*)?(?:(?:private|protected|noncomputable|partial|nonrec)\s+)*"
                     r"(?:theorem|lemma|def|abbrev|instance|opaque|structure|inductive|class)\s+"
                     rf"(?:[\w.']+\.)?{short}(?![\w'.])", source, re.M) is not None


def lean_names(lean):
    """Every name the lean block registers, each once."""
    names = [lean["model_theorem"]["name"], lean.get("bridge_theorem", {}).get("name"), *lean.get("also", []),
             *lean["witnesses"].values(), lean.get("control"), *lean.get("locality", {}).values(),
             lean.get("strengthens", {}).get("bridge")]
    return dict.fromkeys(n for n in names if n)


def lean_problems(root, ob, lean):
    """A registered module is in the Lean proof inventory, and declares every registered name."""
    inventory, invalid = lean_inventory(root)
    problems, sources = [f"{ob}: {invalid}"] if invalid else [], {}
    for module in lean["modules"]:
        path = root / LEAN_DIR / f"{module}.lean"
        if not path.is_file():
            problems.append(f"{ob}: missing Lean module {module}")
            continue
        sources[f"{LEAN_DIR}/{module}.lean"] = text_of(path)
        if not invalid and module not in inventory:
            problems.append(f"{ob}: module {module} is not in the Lean proof inventory")
    return problems + [f"{ob}: Lean name {n} not declared in {', '.join(sources)}" for n in lean_names(lean)
                       if sources and not any(lean_declares(s, n) for s in sources.values())]


# A8: conformance links, structural. The vectors job regenerates and kernel-checks a vector file;
# the audit reads what the file says of itself.

def vector_spec(root, ob, c):
    """(the Lean VectorSpec the committed file's first line names as its fourth word,
    `spec=<name>`, or None; the problem if it names none)."""
    words = text_of(root / c["vectors"]).partition("\n")[0].split()
    spec = words[3].removeprefix("spec=") if len(words) == 4 and words[3].startswith("spec=") else ""
    return (spec, []) if not lib.qualname(spec, "") else (
        None, [f"{ob}: the first line of {c['vectors']} names no `spec=<Lean name>`"])


def vector_problems(root, ob, c, budgets):
    """The committed file names the obligation, its spec and its generator, keeps within the
    budgets, and takes every minimum verdict class on a fenced step: a `step` line of a guarded
    vector."""
    path, lines = c["vectors"], text_of(root / c["vectors"]).splitlines()
    if not (root / path).is_file():
        return []  # a missing file is reported as such
    fenced, guarded, vectors, probes = set(), False, 0, 0
    for line in lines:
        words = line.split()
        if words[:1] == ["vector"]:
            vectors, guarded = vectors + 1, words[2:3] == ["guarded"]
        probes += words[:1] == ["probe"]
        if guarded and words[:1] == ["step"] and "=>" in words:
            fenced.add(" ".join(words[words.index("=>") + 1:]))
    limit = c.get("budget_override", {}).get("max_vectors", budgets["max_vectors"])
    generator = "# generator=" + " ".join(c["generator"])
    return [message for broken, message in [
        ((lines[0].split() if lines else [])[:3] != ["#", "biz-kit.vectors.v2", f"obligation={ob}"],
         f"{ob}: {path} does not start with `# biz-kit.vectors.v2 obligation={ob}`"),
        (lines[1:2] != [generator], f"{ob}: the second line of {path} is not `{generator}`"),
        (vectors > limit, f"{ob}: {path} holds {vectors} vectors, over the budget of {limit}"),
        (probes > budgets["max_probe_states"],
         f"{ob}: {path} probes {probes} states, over the budget of {budgets['max_probe_states']}")] if broken] + [
        f"{ob}: verdict class {v} occurs on no fenced step of {path}"
        for v in c["min"]["verdict_classes"] if v not in fenced] + vector_spec(root, ob, c)[1]


CONFORMANCE_ROOT = "BizKitConformance"
READER = "formal/vectors/formal_vectors.ex"
# As Lean.Parser.whitespace reads them: `--` runs to the end of the line, and a block
# comment opens with `/-` and the character after it, unless that makes a doc comment
# (`/--`, `/-!`), which is a token. Block comments nest.
_LEAN_LEXEME = re.compile(r"\s+|--[^\n]*|/-.?|[\w.'!?]+|\S", re.S)


def _lean_tokens(source):
    """A Lean file's tokens, comments skipped, up to its first doc comment or an
    unterminated block comment."""
    pos = 0
    while pos is not None and (lexeme := _LEAN_LEXEME.match(source, pos)):
        text, pos = lexeme.group(), lexeme.end()
        if text in ("/--", "/-!"):
            return
        if text.startswith("/-"):
            pos = _comment_end(source, pos)
        elif not (text.isspace() or text.startswith("--")):
            yield text


def lean_imports(source):
    """What a Lean file's header imports: the token after each leading `import`. Any other
    command ends the header, as it does for Lean, so a commented-out import is none. A form the
    conformance root does not use fails closed: `prelude` or `public import` ends the header, and
    `import all` or an escaped name is read as written, which names no module."""
    tokens = _lean_tokens(source)
    commands = zip(tokens, tokens)  # one stream, two tokens at a time: (keyword, name)
    return {name for _, name in takewhile(lambda command: command[0] == "import", commands)}


def replayed_vector_libraries():
    """The vector libraries of formal/lean/proof_ci.py that the conformance root imports."""
    return sorted(proof_ci()["VECTOR_LIBS"] - {CONFORMANCE_ROOT})


def kernel_problems(ob, c):
    """The kernel check is a vector library of formal/lean/proof_ci.py, so no default target: the vectors
    job builds it and checks its theorem's axioms, and `check.sh --replay` replays it through
    BizKitConformance (conformance_root_problems)."""
    module = c["kernel_check"]["module"]
    return [] if module in replayed_vector_libraries() else [
        f"{ob}: kernel check module {module} is not a vector library of {LEAN_DIR}/proof_ci.py other than "
        f"{CONFORMANCE_ROOT}"]


def conformance_root_problems(root):
    """A project rule: `check.sh --replay` replays BizKitConformance fresh, which imports exactly the
    other vector libraries, so that none goes unreplayed."""
    others, path = replayed_vector_libraries(), f"{LEAN_DIR}/{CONFORMANCE_ROOT}.lean"
    return [] if lean_imports(text_of(root / path)) == set(others) else [
        f"{path} does not import exactly the other vector libraries {others}"]


def arities(body, fun):
    """The arities each `def <fun>` clause of an Elixir module body takes; default arguments
    (`\\\\`) widen the range."""
    for clause in re.finditer(rf"^\s*def\s+{re.escape(fun)}(?![\w?!])", body, re.M):
        rest = body[clause.end():]
        if not rest.startswith("("):
            yield range(0, 1)
            continue
        args, depth = [""], 0
        for char in rest[1:]:
            depth += (char in "([{") - (char in ")]}")
            if depth < 0:
                break
            if char == "," and depth == 0:
                args.append("")
            else:
                args[-1] += char
        args = [a for a in args if a.strip()]
        yield range(len(args) - sum("\\\\" in a for a in args), len(args) + 1)


def module_bodies(source, module):
    """Each `defmodule <module> do` block of an Elixir source, up to the next top-level defmodule."""
    tops = [m.start() for m in re.finditer(r"^defmodule\s", source, re.M)]
    for m in re.finditer(rf"^\s*defmodule\s+{re.escape(module)}\s+do\b", source, re.M):
        yield source[m.end():next((t for t in tops if t > m.start()), len(source))]


def surface_problems(root, ob, surface):
    """Each `<Module>.<fun>/<arity>` is a public def of that arity in a `defmodule <Module>` under
    apps/*/lib."""
    sources = [text_of(path) for path in sorted(root.glob("apps/*/lib/**/*.ex"))]
    problems = []
    for entry in surface:
        name, arity = entry.rsplit("/", 1)
        module, fun = name.rsplit(".", 1)
        if not any(int(arity) in r for source in sources for body in module_bodies(source, module)
                   for r in arities(body, fun)):
            problems.append(f"{ob}: surface {entry} is no def of its defmodule under apps/*/lib")
    return problems


def reader_problems(root, ob, app):
    """The app's link reads the canonical vector reader's bytes (formal/vectors/sync_reader.sh)."""
    copy = root / "apps" / app / "test/formal/formal_vectors.ex"
    same = copy.is_file() and copy.read_bytes() == (root / READER).read_bytes()
    return [] if same else [f"{ob}: apps/{app}/test/formal/formal_vectors.ex is not a copy of {READER}"]


def _elixir_delimited(opening, closing):
    """Text from `opening` to the first `closing` that no `\\` escapes (an Elixir delimiter does not nest)."""
    return rf"{re.escape(opening)}(?:\\.|[^\\{re.escape(closing)}])*{re.escape(closing)}"


# Elixir text that names no call: heredocs, strings and charlists, sigils of every delimiter,
# character literals (`?'` opens no charlist) and comments. A heredoc ends at its first line whose text
# after spaces and tabs starts with its terminator, as Elixir's tokenizer reads it: one mid-line ends
# nothing, and no escape hides one, not even a `\` ending the line before. Interpolations are not
# parsed: a string ends at its first unescaped quote, even one in `#{...}`.
_ELIXIR_HEREDOCS = (r'"""[\s\S]*?\n[ \t]*"""', r"'''[\s\S]*?\n[ \t]*'''")
_ELIXIR_QUOTES = (_elixir_delimited('"', '"'), _elixir_delimited("'", "'"))
_ELIXIR_SIGIL = "~(?:[a-z]|[A-Z][A-Z0-9]*)(?:{})".format("|".join(
    (*_ELIXIR_HEREDOCS, *_ELIXIR_QUOTES, *(_elixir_delimited(*pair) for pair in ("()", "[]", "{}", "<>", "//", "||")))))
_ELIXIR_INERT = re.compile("|".join((_ELIXIR_SIGIL, *_ELIXIR_HEREDOCS, *_ELIXIR_QUOTES, r"(?<!\w)\?(?:\\.|.)",
                                     "#[^\n]*")), re.S)
REPLAY = re.compile(r"(?<![\w.])FormalVectors\.replay\(")


def elixir_code(source):
    """An Elixir source with its heredocs, strings, charlists, sigils, character literals and comments
    blanked, newlines and offsets kept."""
    return _ELIXIR_INERT.sub(lambda m: re.sub(r"[^\n]", " ", m.group()), source)


def call_arguments(code, start):
    """The (start, end) of each top-level argument of the call whose `(` ends at `start`; [] if unclosed."""
    depth, spans, begin = 0, [], start
    for i in range(start, len(code)):
        depth += (code[i] in "([{") - (code[i] in ")]}")
        if depth < 0 or (depth == 0 and code[i] == ","):
            spans.append((begin, i))
            begin = i + 1
        if depth < 0:
            return spans
    return []


def replay_problems(root, ob, c):
    """A8: a vector link's test replays its committed file. Outside inert text (`elixir_code`) it calls
    `FormalVectors.replay(<path>, <adapter>)` (a macro of arity 2: one test per vector; not
    `Other.FormalVectors` or `MyFormalVectors`) once, and
    <path> holds the file's path from the test's directory as a string literal, or is a module
    attribute that every definition sets so. A static pre-check: a call in dead code, or in a string
    nested in an interpolation, passes it, and only a receipt is evidence that a replay ran. Without it
    the link supports no level above agreed."""
    if c is None or c["kind"] != "vectors":
        return []
    source = text_of(root / c["test"])
    code, path = elixir_code(source), '"' + posixpath.relpath(c["vectors"], posixpath.dirname(c["test"])) + '"'

    def names_path(start, end):
        argument = source[start:end].strip()
        attribute = re.fullmatch(r"@(\w+)", argument)
        if not attribute:
            return path in argument
        # Each line of code that sets the attribute, read in the source, where its value is not blank.
        definitions = re.finditer(rf"^[ \t]*(@){attribute[1]}[ \t]+[^\s,)\]}}].*$", source, re.M)
        lines = [m[0] for m in definitions if code[m.start(1)] == "@"]
        return bool(lines) and all(path in line for line in lines)

    calls = [call_arguments(code, m.end()) for m in REPLAY.finditer(code)]
    replays = (len(calls) == 1 and len(calls[0]) == 2 and all(source[a:b].strip() for a, b in calls[0])
               and names_path(*calls[0][0]))
    return [] if replays else [f"{ob}: {c['test']} does not replay {c['vectors']} by FormalVectors.replay(<path>, "
                               "<adapter>), so the link supports no level above agreed"]


def replayed_level(computed, unreplayed):
    """The computed level, capped at agreed for a vector link whose test does not replay its file."""
    above = computed is not None and lib.LEVELS.index(computed) > lib.LEVELS.index("agreed")
    return "agreed" if unreplayed and above else computed


def conformance_problems(root, ob, o, budgets):
    c = o.get("conformance")
    if not c:
        return []
    vectors = (vector_problems(root, ob, c, budgets) + kernel_problems(ob, c)
               + reader_problems(root, ob, o["app"])) if c["kind"] == "vectors" else []
    return vectors + surface_problems(root, ob, c["surface"])


# A9: mutant files.

def mutant_file(root, ob, o):
    """(the parsed mutant file if it is schema-valid, else None; its problems)."""
    path = o.get("conformance", {}).get("mutants")
    if not path or not (root / path).is_file():
        return None, []
    try:
        mutants = lib.parse(text_of(root / path))
    except ValueError as error:
        return None, [f"{ob}: unreadable mutant file {path}: {error}"]
    invalid = lib.MUTANT_FILE(mutants, ob)
    return (None, invalid) if invalid else (mutants, mutant_problems(root, ob, o, path, mutants))


def fence_count(root, q):
    """The fence conjuncts (the guard conjuncts only the guard constant's true value keeps) shape.py
    counts over the Quint spec's actions, or None where it cannot read them."""
    classifier = shape()
    try:
        found = classifier.classify(text_of(root / q["file"]), q["spec"], q.get("guard_const", lib.DEFAULT_GUARD))
    except (classifier.QuintError, classifier.Reject):
        return None
    counts = [action["fence_conjuncts"] for action in found["actions"].values()]
    return None if not counts or None in counts else sum(counts)  # an unreadable step has no actions


def guard_problems(root, ob, q, guards):
    """guards lists every fence conjunct of the Quint spec: as many quint entries as shape.py counts.
    RegistryPins counts the Lean twin's (fence_guards)."""
    if not (q and (root / q["file"]).is_file()):
        return []
    listed, counted = sum(g["model"] == "quint" for g in guards), fence_count(root, q)
    if counted is None:
        return [f"{ob}: shape.py cannot count the fence conjuncts of {q['spec']}"]
    return [f"{ob}: guards list {listed} Quint conjuncts; shape.py counts {counted} fence conjuncts in "
            f"{q['spec']}"] if listed != counted else []


def changes_a_site(text, m, sites):
    """Whether code mutant m, applied to its target's text, changes one of the sites: a text that occurs
    once in the target and not once m is applied."""
    mutated = text.replace(m["anchor"], m["replacement"], 1)
    return any(text.count(site) == 1 and site not in mutated for site in sites)


def rung_problems(ob, o, m, text, guards):
    """What the conformant rung counts, checked against the code: a code mutant that carries a guard
    changes one of the guard's code sites, and an adapter mutant targets a file beside the conformance
    test, where the adapter lives."""
    if m["kind"] == "code" and "guard" in m and m["guard"] < len(guards):
        sites = guards[m["guard"]].get("sites")
        if not sites:
            return [f"{ob}: mutant {m['id']} carries guard {m['guard']}, which lists no code site"]
        if not changes_a_site(text, m, sites):
            return [f"{ob}: mutant {m['id']} changes no code site of guard {m['guard']}"]
    home = posixpath.dirname(o["conformance"]["test"])  # A9 reads a mutant file its conformance block names
    if m["kind"] == "adapter" and posixpath.dirname(m["target"]) != home:
        return [f"{ob}: adapter mutant {m['id']} targets {m['target']}, outside {home}/, where the "
                f"conformance test and its adapter live"]
    return []


def mutant_problems(root, ob, o, path, mutants):
    ids = [m["id"] for m in mutants["mutants"]]
    problems = [f"{ob}: mutant file {path} is for {mutants['obligation']}"] if mutants["obligation"] != ob else []
    problems += guard_problems(root, ob, o.get("quint"), mutants["guards"])
    problems += [f"{ob}: mutant id {i} occurs twice" for i in sorted({i for i in ids if ids.count(i) > 1})]
    for m in mutants["mutants"]:
        text = text_of(root / m["target"])
        count = text.count(m["anchor"])
        if count != 1:  # a moved or renamed anchor fails closed
            problems.append(f"{ob}: mutant {m['id']} anchor occurs {count} times in {m['target']}")
        if "guard" in m and not (m["kind"] in ("code", "conjunct") and m["guard"] < len(mutants["guards"])):
            problems.append(f"{ob}: mutant {m['id']} guard {m['guard']} is not an index into guards")
        problems += rung_problems(ob, o, m, text, mutants["guards"]) if count == 1 else []
        gap = m["expect"].get("model_gap")
        if gap and not any(item in gap for item in o["not_established"]):
            problems.append(f"{ob}: mutant {m['id']} model_gap quotes no not_established item")
    return problems


# A3, A5–A7, A9 per obligation; A10 levels.

def named_paths(o):
    q, c = o.get("quint", {}), o.get("conformance", {})
    return [p for p in (q.get("file"), c.get("test"), c.get("vectors"), c.get("mutants")) if p]


def obligation_problems(root, ob, o, obligations, mutants, budgets):
    q, lean, successor = o.get("quint"), o.get("lean"), o.get("superseded_by")
    method = o.get("sameness", {}).get("method")
    known = {m["id"] for m in mutants["mutants"]} if mutants else set()
    rules = [
        (ob.split(".", 1)[0] != o["app"], f"{ob}: app {o['app']} does not match the id"),
        (successor and (successor == ob or successor not in obligations),
         f"{ob}: superseded_by names no other obligation {successor}"),
        (o["model_fit"] == "by_construction" and o.get("conformance", {}).get("kind", "static") != "static",
         f"{ob}: model_fit by_construction requires static conformance"),
        (method in lib.UNIMPLEMENTED_METHODS,
         f"{ob}: sameness method {method} is not implemented yet: formal_vectors has no depth-bounded family")]
    return ([message for broken, message in rules if broken]
            + [f"{ob}: missing file {p}" for p in named_paths(o) if not (root / p).is_file()]
            + (quint_problems(root, ob, q) if q else []) + (lean_problems(root, ob, lean) if lean else [])
            + (quote_problems(root, ob, o) if q and lean and "sameness" in o else [])
            + conformance_problems(root, ob, o, budgets)
            + [f"{ob}: vacuous conjunct {v['conjunct']} names unknown mutant {name}"
               for v in o["vacuous_conjuncts"] for name in (v["mutant"], v["enforced_by"]) if name not in known])


def claim(ob, stated, computed):
    """(problems, warnings) of a stated level against the computed one."""
    if computed is None:
        return [f"{ob}: an obligation needs a quint or lean block"], []
    over = lib.LEVELS.index(stated) - lib.LEVELS.index(computed)
    if over > 0:
        return [f"{ob}: level {stated} over-claims; the evidence supports {computed}"], []
    return [], [f"{ob}: level {stated} under-claims; the evidence supports {computed}; raise it"] if over else []


def catalog_problems(obligations, uncovered, records):
    """A3 and A4: ids name catalog apps, each covered app has one first entry whose
    hash pins the catalog text, and every catalog app is accounted for once."""
    covered, uncovered, ids = {o["app"] for o in obligations.values()}, set(uncovered), set(records)
    first = {ob: o["app"] for ob, o in obligations.items() if o["catalog_role"] == "first_formal_obligation"}
    firsts = {app: sorted(ob for ob, owner in first.items() if owner == app) for app in covered}
    stale = [ob for ob, o in obligations.items() if o["app"] in records
             and o.get("catalog_obligation_sha256", lib.digest(records[o["app"]])) != lib.digest(records[o["app"]])]
    return ([f"{label}: {sorted(names)}" for label, names in [
                ("unaccounted", ids - covered - uncovered), ("both covered and uncovered", covered & uncovered),
                ("not in the catalog", (covered | uncovered) - ids)] if names]
            + [f"{app}: {len(obs)} first_formal_obligation entries {obs}"
               for app, obs in sorted(firsts.items()) if len(obs) != 1]
            + [f"{ob}: catalog_obligation_sha256 does not match the catalog's first_formal_obligation of "
               f"{obligations[ob]['app']}" for ob in stale])


def audit(root, registry, records, base=None):
    """The report of a parsed registry under root against the catalog records and,
    when given, the base Snapshot. Deeper checks run only on schema-valid parts."""
    header = lib.REGISTRY_SCHEMA(registry, "registry")
    if header:
        return Report(header, [], [], {}, frozenset())
    problems, warnings, levels, valid, files = [], [], {}, {}, {}
    for ob, o in registry["obligations"].items():
        found = lib.OBLIGATION(o, ob)
        if not found:
            valid[ob] = o
            files[ob], found = mutant_file(root, ob, o)
            unreplayed = replay_problems(root, ob, o.get("conformance"))
            computed = replayed_level(lib.level(o, files[ob]), unreplayed)
            over, under = claim(ob, o["level"], computed)
            found += obligation_problems(root, ob, o, registry["obligations"], files[ob], registry["budgets"]) + over
            if lib.LEVELS.index(o["level"]) > lib.LEVELS.index("agreed"):
                found += unreplayed
            else:  # a link not yet claimed conformant
                warnings += unreplayed
            warnings += under
            levels[ob] = lib.label(o, computed)
        problems += found
    problems += catalog_problems(valid, registry["uncovered"], records) + conformance_root_problems(root)
    complete = base is not None and len(valid) == len(registry["obligations"])
    changes, restated = ratchet(base, registry, files) if complete else ([], [])
    return Report(problems + changes, warnings, restated, levels, frozenset(o["app"] for o in valid.values()))


# --check-receipts: the receipts the formal conformance job's replays write (formal/vectors/formal_vectors.ex).

RECEIPT_COUNTS = ("vectors", "steps", "probe_states", "frames")
RECEIPT_FIELDS = ("obligation", "head", "vectors_sha256", *RECEIPT_COUNTS, "types_sha256")
RECEIPT_TABLES = ("verdict", "frame_type")


def read_receipt(text):
    """A receipt's `<key>\\t<value>` lines and its `<table>\\t<name>\\t<count>` lines (`verdict <class>`,
    `frame_type <type>`): (fields, {table: {name: count}} in the receipt's order, problems)."""
    fields, tables, problems = {}, {t: {} for t in RECEIPT_TABLES}, []
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) == 3 and parts[0] in tables:
            table, key, value, name = tables[parts[0]], parts[1], parts[2], f"{parts[0]} {parts[1]}"
        elif len(parts) == 2 and parts[0] in RECEIPT_FIELDS:
            table, key, value, name = fields, parts[0], parts[1], parts[0]
        else:
            problems.append(f"has an unknown line: {line}")
            continue
        problems += [f"has {name} twice"] if key in table else []
        problems += [] if table is fields and key not in RECEIPT_COUNTS or re.fullmatch("[0-9]+", value) else [
            f"has {name} {value}, not a count"]
        table[key] = value
    return fields, tables, problems + [f"has no {key}" for key in RECEIPT_FIELDS if key not in fields]


def receipt_problems(root, ob, c, path, head):
    """A receipt of the link `c` was written at `head`, on the committed vector file, and meets the
    registry: the minimums, each minimum verdict class on a fenced step, the frame types in the
    registry's order with at least two frame events each and every frame event of one of them, and
    the reviewed type inventory (TY), where the registry names it."""
    fields, tables, malformed = read_receipt(text_of(path))
    if malformed:
        return [f"{ob}: {path} {problem}" for problem in malformed]
    count, minimum, reviewed = lambda key: int(fields[key]), c["min"], c.get("types_reviewed_sha256")
    verdicts, named = tables["verdict"], c.get("frame_types", [])
    frames = {t: int(n) for t, n in tables["frame_type"].items()}
    vectors = root / c["vectors"]
    digest = hashlib.sha256(vectors.read_bytes()).hexdigest() if vectors.is_file() else None
    rules = [(fields["obligation"] != ob, f"is the receipt of {fields['obligation']}"),
             (fields["head"] != head, f"was written at {fields['head']}, not at the head {head}"),
             (fields["vectors_sha256"] != digest, f"replayed a file other than {c['vectors']}"),
             *((count(key) < minimum[key], f"replayed {count(key)} {key}, below the minimum {minimum[key]}")
               for key in ("vectors", "steps", "probe_states")),
             *((int(verdicts.get(v, "0")) < 1, f"has no fenced step of verdict {v}")
               for v in minimum["verdict_classes"]),
             (list(frames) != named, f"replayed the frame types {list(frames)}, not the registry's {named}"),
             *((n < 2, f"replayed {n} frame events of {t}, fewer than two") for t, n in frames.items()),
             (sum(frames.values()) != count("frames"),
              f"replayed {count('frames')} frame events, {sum(frames.values())} of them of a frame type"),
             (reviewed is not None and fields["types_sha256"] != reviewed,
              f"has the type inventory {fields['types_sha256']}, not the reviewed {reviewed}")]
    return [f"{ob}: {path} {message}" for broken, message in rules if broken]


def vector_links(registry):
    return sorted(ob for ob, o in registry["obligations"].items() if o.get("conformance", {}).get("kind") == "vectors")


def check_receipts(root, registry, directory, head, obligations=None):
    """The problems of `<directory>/<ob>.tsv`, one receipt per expected vector link (`obligations`, else
    every vector link of the schema-valid registry), and of any other receipt there."""
    expected, links = obligations or vector_links(registry), set(vector_links(registry))
    found = {path.name.removesuffix(".tsv"): path for path in Path(directory).glob("*.tsv")}
    problems = [] if expected else ["no vector link to check a receipt of"]
    for ob in expected:
        if ob not in links:
            problems.append(f"{ob}: names no vector link to check a receipt of")
        elif ob not in found:
            problems.append(f"{ob}: no receipt {Path(directory) / (ob + '.tsv')}")
        else:
            problems += receipt_problems(root, ob, registry["obligations"][ob]["conformance"], found[ob], head)
    return problems + [f"{ob}: {found[ob]} is a receipt of no expected vector link"
                       for ob in sorted(set(found) - set(expected))]


# --affected and --plan mutants (§2.4 A14): what the CI jobs of formal-coverage.yml run.

IMPACT = Path(__file__).resolve().parents[1] / "tools/ci_impact_selector.py"
# Files every obligation's links read: the registry, the drivers and tools, the Lean project's
# configuration and toolchain, the workflow. A document is none.
HARNESS = re.compile(r"formal/(?:registry\.json|sameness/.+|vectors/.+|mutants/run\.py|"
                     r"lean/(?:lakefile\.toml|lake-manifest\.json|lean-toolchain|install-toolchain\.sh))|"
                     r"scripts/formal_registry\w*\.py|scripts/quint-evaluator\.sh|tools/ci_impact_selector\.py|"
                     r"tools/merchant_pilot/formal/install_apalache\.sh|\.github/workflows/formal-coverage\.yml")
# An app's files the workflow's path filters run on (A13): its mix.exs, its code, and its formal tests and
# fixtures (group 2), which an app that needs it does not read. Its other files reach its links through
# the app's own lane, which replays the vectors, and through the nightly run, which plans every link.
APP_FILES = re.compile(r"apps/([^/]+)/(?:mix\.exs|lib/.+|(test/(?:formal|fixtures/formal)/.+))")
# App code, which no Quint model reads and the Lean job only through LEAN_FIXTURES (its fixture checks,
# formal/lean/check_*_fixtures.sh); it also replays scf_core's runtime observations.
APP_CODE = re.compile(r"apps/(?!scf_core/)[^/]+/(?:lib|test)/.+")
LEAN_FIXTURES = ("apps/coop_substrate/test/fixtures/commercial_lineage.tsv",
                 "apps/inventory_core/test/fixtures/proof_bank_locations.tsv.gz")
QUINT_FROM = re.compile(r'\bfrom\s+"([^"]+)"')


def harness(path):
    return HARNESS.fullmatch(path) is not None and not path.endswith(".md")


def app_code(path):
    return APP_CODE.fullmatch(path) is not None and path not in LEAN_FIXTURES


def mutant_files(root, registry):
    """{ob: its parsed mutant file} of each obligation that names one. ValueError on a file that is
    unreadable or fails its schema: a plan must not skip its mutants."""
    files = {}
    for ob, o in sorted(registry["obligations"].items()):
        path = o.get("conformance", {}).get("mutants")
        if path:
            try:
                mutants = lib.parse((root / path).read_text(encoding="utf-8"))
            except (OSError, ValueError) as error:
                raise ValueError(f"{ob}: unreadable mutant file {path}: {error}") from None
            invalid = lib.MUTANT_FILE(mutants, path)
            if invalid:
                raise ValueError("\n".join(invalid))
            files[ob] = mutants
    return files


def mutant_groups():
    """A shard's kinds per toolchain their builds need (formal/mutants/run.py BUILD_TOOLCHAIN), groups and
    kinds in its order: code and adapter, Quint and conjunct, Lean."""
    build = runner().BUILD_TOOLCHAIN
    return [tuple(k for k in build if build[k] == toolchain) for toolchain in dict.fromkeys(build.values())]


def mutant_shards(ob, mutants):
    """The mutation job's matrix entries for an obligation's mutants: one per group of mutant_groups it
    uses, with a flag per toolchain, true iff the group's builds and links run on it (run.py toolchains),
    which the job installs."""
    run = runner()
    groups = ((group, [m for m in mutants["mutants"] if m["kind"] in group]) for group in mutant_groups())
    return [{"obligation": ob, "kinds": ",".join(group), "shard": "-".join((ob, *group)),
             **{toolchain: toolchain in run.toolchains(selected) for toolchain in run.TOOLCHAINS}}
            for group, selected in groups if selected]


def mutants_plan(root, registry):
    return [{"ob": s["obligation"], "kinds": s["kinds"], "shard": s["shard"],
             "mutants": registry["obligations"][ob]["conformance"]["mutants"]}
            for ob, mutants in mutant_files(root, registry).items() for s in mutant_shards(ob, mutants)]


def closure(start, step):
    """The items of `start` and, transitively, of `step(item)`."""
    found, todo = set(), list(start)
    while todo:
        item = todo.pop()
        if item not in found:
            found.add(item)
            todo += step(item)
    return found


def quint_closure(root, file):
    """A Quint file and the files its `import … from "<path>"` name, transitively."""
    def imported(path):
        code = re.sub(r"//[^\n]*|/\*.*?\*/", " ", text_of(root / path), flags=re.S)
        names = (posixpath.join(posixpath.dirname(path), n if n.endswith(".qnt") else n + ".qnt")
                 for n in QUINT_FROM.findall(code))
        return [p for p in map(posixpath.normpath, names) if (root / p).is_file()]
    return closure([file], imported)


def lean_closure(root, modules):
    """The files of formal/lean that `modules` are, and that they import, transitively."""
    path = lambda module: f"{LEAN_DIR}/{module}.lean"
    return closure([path(m) for m in modules if (root / path(m)).is_file()],
                   lambda p: [path(m) for m in lean_imports(text_of(root / p)) if (root / path(m)).is_file()])


def formal_files(root, o, mutants):
    """The files an obligation's links read outside its app: its Quint file and what it imports; its
    Lean modules, the formal_vectors executable's root for a sameness or vector link and the conformance
    root (which imports every kernel check module, A8) for a vector link, with what they import; its
    test, vectors and mutant file; its mutants' targets."""
    q, c, lean = o.get("quint"), o.get("conformance", {}), o.get("lean", {})
    vectors = c.get("kind") == "vectors"
    modules = [*lean.get("modules", []), *(sorted(proof_ci()["EXE_ROOTS"]) if vectors or "sameness" in o else []),
               *([CONFORMANCE_ROOT] if vectors else [])]
    return ((quint_closure(root, q["file"]) if q else set()) | lean_closure(root, modules) | set(named_paths(o))
            | ({m["target"] for m in mutants["mutants"]} if mutants else set()))


def referenced_paths(root, registry):
    """The registry, the catalog it is checked against, and every file its obligations' links read
    outside their apps (A13): with the harness, what the workflow's path filters must cover."""
    files = mutant_files(root, registry)
    return {lib.REGISTRY, lib.CATALOG, *(path for ob, o in registry["obligations"].items()
                                         for path in formal_files(root, o, files.get(ob)))}


def umbrella_needs(root):
    """({app: every app it needs in the umbrella, transitively}, by tools/ci_impact_selector.py's
    umbrella_graph, or None and the warning why not)."""
    try:
        graph = load("ci_impact_selector", IMPACT).umbrella_graph(root)
    except (OSError, ValueError) as error:  # its EvidenceError is a ValueError
        return None, f"umbrella graph unavailable ({error}): a change to any app's APP_FILES affects every obligation"
    return {app: closure(graph[app], graph.__getitem__) for app in graph}, None


def affected_plan(root, registry, changed, mutation_changed):
    """The CI jobs' share of a schema-valid registry's obligations (§2.4 A14). A change affects an
    obligation if it touches a file the obligation's links read (formal_files), one of its app's APP_FILES,
    one of those of an app its app needs (but their tests) or the harness; `changed` None affects every
    obligation. The Quint and Lean jobs run on any change but app code, as on every change that triggered
    the workflow before it was planned. The mutation shards are those of the obligations `mutation_changed`
    affects."""
    obligations, files = registry["obligations"], mutant_files(root, registry)
    needs, warning = umbrella_needs(root)
    read = {ob: formal_files(root, o, files.get(ob)) for ob, o in obligations.items()}

    def app_reads(app, path):
        file = APP_FILES.fullmatch(path)
        return file is not None and (needs is None or file[1] == app
                                     or (file[1] in needs.get(app, ()) and not file[2]))

    def affected(paths):
        return sorted(ob for ob, o in obligations.items() if paths is None or any(
            path in read[ob] or harness(path) or app_reads(o["app"], path) for path in paths))

    chosen = affected(changed)
    links = lambda has: [ob for ob in chosen if has(obligations[ob])]
    builds = changed is None or any(not app_code(path) for path in changed)
    return {"obligations": chosen, "quint": builds, "lean": builds,
            "sameness": links(lambda o: "sameness" in o),
            "vectors": links(lambda o: o.get("conformance", {}).get("kind") == "vectors"),
            "conformance": links(lambda o: "conformance" in o),
            "mutation": [s for ob in affected(mutation_changed) if ob in files for s in mutant_shards(ob, files[ob])],
            "warnings": [warning] if warning else []}


def changed_since(root, ref):
    """The paths changed from the merge base of `ref` and HEAD to HEAD, a rename as both of its paths;
    None for `all`. ValueError if `ref` names no commit or shares no history with HEAD."""
    if ref == "all":
        return None
    git = lambda *a: subprocess.run(["git", "-C", str(root), *a], capture_output=True, text=True, encoding="utf-8")
    if not ref or git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}").returncode:
        raise ValueError(f"cannot resolve {ref!r}")
    diff = git("diff", "--name-only", "--no-renames", "-z", f"{ref}...HEAD")
    if diff.returncode:
        raise ValueError(f"cannot diff {ref}...HEAD: {diff.stderr.strip()}")
    return sorted(set(filter(None, diff.stdout.split("\0"))))


def github_outputs(plan):
    """The plan as the plan job's outputs: the affected obligations, a flag per job, the obligations
    each link job runs (space-separated) and the mutation matrix."""
    flag = lambda value: str(bool(value)).lower()
    links = {key: value for job in ("sameness", "vectors", "conformance")
             for key, value in {job: flag(plan[job]), f"{job}_obligations": " ".join(plan[job])}.items()}
    return {"obligations": " ".join(plan["obligations"]), "quint": flag(plan["quint"]), "lean": flag(plan["lean"]),
            **links, "mutation": flag(plan["mutation"]),
            "mutation_matrix": json.dumps({"include": plan["mutation"]}, separators=(",", ":"))}


# Ratchet (§2.5).

@total_ordering
class Rank:
    """An evidence value ordered by key and shown by name (levels, sameness methods)."""

    def __init__(self, key=(-1,), name="none"):
        self.key, self.name = key, name

    def __eq__(self, other):
        return self.key == other.key

    def __lt__(self, other):
        return self.key < other.key

    def __hash__(self):
        return hash(self.key)

    def __str__(self):
        return self.name


def method_rank(s):
    depth = s.get("depth", 0)
    return Rank((lib.METHOD_RANK[s["method"]], depth), f"depth {depth}" if s["method"] == "depth" else s["method"])


def evidence(o, mutants):
    """Each R3–R7 quantity of an obligation, ordered so that the head may only be >= the base."""
    q, s, c = o.get("quint"), o.get("sameness"), o.get("conformance")
    e = {"level": Rank((lib.LEVELS.index(o["level"]),), o["level"])}
    if q:
        run = {**lib.DEFAULT_RUN, **q.get("run", {})}
        e |= {"quint.witnesses": frozenset(q["witnesses"]), "quint.control": "control" in q,
              "quint.max_steps": q["max_steps"],
              "quint.witness_max_steps": q.get("witness_max_steps", q["max_steps"]),
              "quint.run.samples": run["samples"], "quint.run.steps": run["steps"]}
    if s:
        e |= {"sameness.method": method_rank(s), "sameness.edges.max": s["edges"]["max"],
              "sameness.quotes": frozenset((x["lean"], x["quint"]) for x in s["quotes"]),
              "sameness.predicates": frozenset(s["predicates"])}
        e |= {f"sameness.itf.{k}": v for k, v in s["itf"].items()}
    if c:
        e |= {f"conformance.min.{k}": c["min"][k] for k in ("vectors", "steps", "probe_states")}
        e |= {f"conformance.{k}": frozenset(c.get(k, ())) for k in ("instances", "frame_types", "surface")}
        e |= {"conformance.min.verdict_classes": frozenset(c["min"]["verdict_classes"]),
              "conformance.boundary": c["boundary"]}
    if mutants:
        e |= {"mutants": frozenset(m["id"] for m in mutants["mutants"]),
              "mutants.killed": frozenset(lib.killed(mutants))}
    return e


RULES = {"level": "R3", "quint": "R4", "sameness": "R5", "conformance": "R6", "mutants": "R7"}


def losses(ob, old, new):
    """Every quantity of the old evidence that the new evidence does not match or exceed."""
    for key, was in old.items():
        now = new.get(key, type(was)())
        if not now >= was:
            change = f"lost {sorted(was - now)}" if isinstance(was, frozenset) else f"fell from {was} to {now}"
            yield f"ratchet {RULES[key.split('.')[0]]}: {ob} {key} {change}"


def raised(old, new):
    return any(now > old.get(key, type(now)()) for key, now in new.items())


PINNED = ("model_theorem", "bridge_theorem")


def statement_changes(ob, old, new):
    """R8: (problems, RESTATED notices) for pinned Lean statements that changed."""
    problems, restated = [], []
    for role in PINNED:
        was = old.get("lean", {}).get(role, {}).get("statement")
        if was is None or was == new.get("lean", {}).get(role, {}).get("statement"):
            continue
        if new.get("lean", {}).get("strengthens", {}).get("old_sha256") == lib.digest(was):
            continue  # RegistryPins pins the bridge NEW → OLD
        if new.get("restated", {}).get("from_sha256") == lib.digest(was):
            restated.append(f"RESTATED {ob} lean.{role}.statement: {new['restated']['reason']}")
        else:
            problems.append(f"ratchet R8: {ob} lean.{role}.statement changed without strengthens or restated")
    return problems, restated


def ratchet(base, head, files):
    """R1–R9 of a schema-valid head registry (with its mutant files) against the base Snapshot."""
    old, new = base.registry["obligations"], head["obligations"]
    apps = lambda obligations: {o["app"] for o in obligations.values()}
    lost, grown = apps(old) - apps(new), set(head["uncovered"]) - set(base.registry["uncovered"])
    problems = ([f"ratchet R1: no longer covered {sorted(lost)}"] if lost else []) + (
        [f"ratchet R1: newly uncovered {sorted(grown)}"] if grown else [])
    restated = []
    for ob, o in old.items():
        was = evidence(o, base.mutants.get(ob))
        if ob not in new:
            successor = o.get("superseded_by")
            if not (successor in new and not any(losses(ob, was, evidence(new[successor], files.get(successor))))):
                problems.append(f"ratchet R2: obligation {ob} removed" + (
                    f"; its successor {successor} does not carry its level and evidence" if successor else ""))
            continue
        now = evidence(new[ob], files.get(ob))
        problems += losses(ob, was, now)
        dropped = set(o["not_established"]) - set(new[ob]["not_established"])
        if dropped and not raised(was, now):
            problems.append(f"ratchet R9: {ob} not_established lost {sorted(dropped)} "
                            "without stronger level or evidence")
        changed, notices = statement_changes(ob, o, new[ob])
        problems, restated = problems + changed, restated + notices
    return problems, restated


# A12: RegistryPins.lean, compiled with `lake env lean` in the Lean job.

AXIOMS = ("propext", "Classical.choice", "Quot.sound")
PINS_DOC = """/-! RegistryPins: generated by `scripts/formal_registry_audit.py --emit-pins` from
formal/registry.json; never edit. Compiled with `lake env lean -DwarningAsError=true` from
formal/lean, it fails unless each `RegistryPins.pin` finds a registered theorem with exactly its
pinned statement, each `RegistryPins.inv` proves a vector spec's `inv` tokens decide what its
product's registered theorems prove, each `#check` finds a registered name, each `#guard` finds a
Lean twin with as many fence conjuncts as its mutant file's guards (A9), and every declaration of a
registered module uses only these axioms: {axioms}. -/
"""
# A statement reaches Lean only as a string literal, never pasted into source: one term, which
# must elaborate with no hole left (`_`, `?x`, `sorry`) to the constant's type, as
# `example : <statement> := @<name>` checks it.
PINS_CHECKS = """open Lean Elab Command Term Meta in
/-- The type a registry statement states: exactly one term, which elaborates with no hole left. Its
positions are dropped, so that an error points at the pin, not into the statement's text. -/
def RegistryPins.stated (text : String) : TermElabM Expr := do
  let stx ← match Parser.runParserCategory (← getEnv) `term text with
    | .ok stx => pure (stx.rewriteBottomUp (·.setInfo .none))
    | .error e => throwError "RegistryPins: the statement {repr text} is not one term: {e}"
  let type ← elabType stx
  synthesizeSyntheticMVarsNoPostponing
  let type ← instantiateMVars type
  if type.hasMVar || type.hasSorry then
    throwError "RegistryPins: the statement {repr text} leaves a hole"
  return type

open Lean Elab Command Term Meta in
/-- The registered theorem `name` has exactly the pinned statement. -/
def RegistryPins.pin (name : Name) (statement : String) : CommandElabM Unit := liftTermElabM do
  let type := (← getConstInfo name).type
  unless ← isDefEq (← RegistryPins.stated statement) type do
    throwError "RegistryPins: {name} states {type}, not the pinned {statement}"

open Lean Elab Command Term Meta in
/-- The bridge `name` of lean.strengthens proves `(new) → (old)`, old the base's statement. -/
def RegistryPins.bridge (name : Name) (new old : String) : CommandElabM Unit := liftTermElabM do
  let type := (← getConstInfo name).type
  unless ← isDefEq (← mkArrow (← RegistryPins.stated new) (← RegistryPins.stated old)) type do
    throwError "RegistryPins: {name} states {type}, not ({new}) → ({old})"

open Lean Elab Command in
/-- A vector spec's `inv` tokens are `decide` of the claims, each exactly one term over `σ` (its
positions dropped, as `stated` drops them): `rfl` proves `∀ σ, <spec>.inv σ = [decide (<claim>), …]`. -/
def RegistryPins.inv (spec : Name) (claims : List String) : CommandElabM Unit := do
  let decides ← claims.toArray.mapM fun claim => do
    match Parser.runParserCategory (← getEnv) `term claim with
    | .ok stx => `(decide ($(⟨stx.rewriteBottomUp (·.setInfo .none)⟩)))
    | .error e => throwError "RegistryPins: the claim {repr claim} is not one term: {e}"
  let σ := mkIdent `σ
  elabCommand (← `(example : ∀ $σ:ident, $(mkIdent (spec ++ `inv)) $σ = [$decides,*] := fun _ => rfl))
"""
# Controls: a `pin` or `bridge` that compared the statement with itself, not with the constant's type,
# would pass every pin; #guard_msgs fails the compile unless each refuses True.intro's wrong statement.
PINS_CONTROLS = """-- Controls: `pin` and `bridge` refuse a statement that is not the constant's type.
/-- error: RegistryPins: True.intro states True, not the pinned False -/
#guard_msgs in
run_cmd RegistryPins.pin ``True.intro "False"

/-- error: RegistryPins: True.intro states True, not (True) → (True) -/
#guard_msgs in
run_cmd RegistryPins.bridge ``True.intro "True" "True"
"""


AXIOM_AUDIT = """open Lean Elab Command in
run_cmd do
  let env ← getEnv
  let allowed := [{allowed}]
  for m in [{modules}] do
    let some i := env.getModuleIdx? m | throwError "RegistryPins: module {{m}} is not imported"
    let names := env.header.moduleData[i.toNat]!.constNames
    for n in names do
      for a in ← liftCoreM (collectAxioms n) do
        unless allowed.contains a do throwError "RegistryPins: {{n}} of {{m}} depends on axiom {{a}}"
    logInfo m!"{{m}}: {{names.size}} declarations within {axioms}"
"""


def lean_string(text):
    """`text` as a Lean string literal: `"` and `\\` escaped, and a newline, a tab or another character
    Python does not print as itself (of the Basic Multilingual Plane) as its escape."""
    def char(c):
        if c in '"\\':
            return "\\" + c
        if c.isprintable() or ord(c) > 0xFFFF:
            return c
        return {"\n": "\\n", "\t": "\\t"}.get(c, f"\\u{ord(c):04x}")
    return '"' + "".join(map(char, text)) + '"'


def fence_guards(mutants):
    """The fence conjuncts a Lean twin's `fenceConjuncts` counts: the mutant file's Lean guards, else
    its Quint guards, which the twin transliterates."""
    models = [g["model"] for g in mutants["guards"]]
    return models.count("lean") or models.count("quint")


def strengthened(ob, lean, base):
    """(Lean commands, problems) for lean.strengthens: `bridge : NEW → OLD` pinned for each pinned
    statement that differs from the base's, OLD being that base statement, the one whose sha256 it
    names (R8 checks the hash); else, the base stating NEW already, the bridge's existence."""
    if "strengthens" not in lean:
        return [], []
    if base is None:
        return [], [f"{ob}: lean.strengthens needs --base-ref, which holds the statement it strengthens"]
    bridge, was = lean["strengthens"], base.registry["obligations"].get(ob, {}).get("lean", {})
    olds = {role: was.get(role, {}).get("statement") for role in PINNED if role in lean}
    pinned = [f"run_cmd RegistryPins.bridge ``{bridge['bridge']} {lean_string(lean[role]['statement'])} "
              f"{lean_string(old)}"
              for role, old in olds.items() if old not in (None, lean[role]["statement"])
              and lib.digest(old) == bridge["old_sha256"]]
    return pinned or [f"#check @{bridge['bridge']}"], []


def proved(lean):
    """The theorem a lean block registers of its code-shaped product, else of its model."""
    return lean.get("bridge_theorem", lean["model_theorem"])


def inv_pin(spec, o, obligations):
    """`example : ∀ σ, <spec>.inv σ = [decide (<p>), …] := fun _ => rfl`, built by RegistryPins.inv
    from string literals (§2.4 A12): a vector link's `inv` tokens decide what the registry proves of
    its product, each p the conclusion (after the last ` → `) of the `proved` theorem of an obligation
    whose theorem shares the link's namespace, in id order."""
    namespace = lambda lean: proved(lean)["name"].rpartition(".")[0]
    claims = [proved(p["lean"])["statement"].rpartition(" → ")[2] for p in obligations.values()
              if namespace(p["lean"]) == namespace(o["lean"])]
    return f"run_cmd RegistryPins.inv ``{spec} [{', '.join(map(lean_string, claims))}]"


def pins(root, registry, base=None):
    """(RegistryPins.lean, problems) of a schema-valid registry (A12). Per obligation with a lean block:
    its model and bridge statements pinned (`RegistryPins.pin`), its other registered names checked,
    a strengthened statement's bridge pinned against the base, its vector spec's `inv` tokens pinned
    to the propositions they decide (inv_pin), and, once a mutant file is named,
    `#guard <model namespace>.fenceConjuncts = <fence_guards>`. Then every declaration of the
    registered modules is audited against AXIOMS."""
    obligations = {ob: o for ob, o in sorted(registry["obligations"].items()) if "lean" in o}
    modules = sorted({m for o in obligations.values() for m in o["lean"]["modules"]})
    lines, problems = ["import Lean", *(f"import {m}" for m in modules), "",
                       PINS_DOC.format(axioms=", ".join(AXIOMS)), "set_option linter.unusedVariables false", "",
                       PINS_CHECKS, PINS_CONTROLS], []
    for ob, o in obligations.items():
        lean = o["lean"]
        stated = [lean[role] for role in PINNED if role in lean]
        named = set(t["name"] for t in stated) | {lean.get("strengthens", {}).get("bridge")}
        bridge, unpinned = strengthened(ob, lean, base)
        mutants, unread = mutant_file(root, ob, o)
        vectors = o.get("conformance", {}).get("kind") == "vectors"
        spec, nameless = vector_spec(root, ob, o["conformance"]) if vectors else (None, [])
        namespace = lean["model_theorem"]["name"].rpartition(".")[0]
        lines += [f"-- {ob}", *(f"run_cmd RegistryPins.pin ``{t['name']} {lean_string(t['statement'])}"
                                for t in stated),
                  *(f"#check @{n}" for n in lean_names(lean) if n not in named), *bridge,
                  *([inv_pin(spec, o, obligations)] if spec else []),
                  *([f"#guard {namespace}.fenceConjuncts = {fence_guards(mutants)}"] if mutants else []), ""]
        problems += unpinned + nameless + (unread if mutants is None else [])
    audit = AXIOM_AUDIT.format(allowed=", ".join(f"``{a}" for a in AXIOMS), axioms=", ".join(AXIOMS),
                               modules=", ".join(f"`{m}" for m in modules))
    return "\n".join(lines) + ("\n" + audit if modules else ""), problems


class BaseProblem(Exception):
    pass


def load_base(root, ref, migrate):
    """(Snapshot of the base, problem). Fails closed: an unresolvable ref, or a base
    file that is present but unreadable or fails its schema (a null document
    included), is a problem. A base with only v1 formal/coverage.json is migrated
    in memory once it has the v1 shape, and the full ratchet applies once the
    migration meets the header and Quint schema; only a commit with neither file
    is the bootstrap case (no ratchet). `migrate` raises ValueError on a v1
    document of that shape that it cannot convert."""
    git = lambda *a: subprocess.run(["git", "-C", str(root), *a], capture_output=True, text=True, encoding="utf-8")
    if git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}").returncode != 0:
        return None, f"cannot resolve ratchet base {ref}"
    present = lambda path: git("cat-file", "-e", f"{ref}:{path}").returncode == 0

    def checked(path, value, schema):
        invalid = schema(value)
        if invalid:
            raise BaseProblem(f"invalid ratchet base {ref}:{path}: {'; '.join(invalid)}")
        return value

    def parsed(path, schema):
        """The base's file at path, which is present, parsed and schema-checked."""
        try:
            value = lib.parse(git("show", f"{ref}:{path}").stdout)
        except ValueError as error:
            raise BaseProblem(f"unreadable ratchet base {ref}:{path}: {error}") from None
        return checked(path, value, schema)

    def migrated(v1):
        try:
            registry = migrate(v1)
        except ValueError as error:
            raise BaseProblem(f"cannot migrate ratchet base {ref}:{lib.COVERAGE}: {error}") from None
        return checked(lib.COVERAGE, registry, lib.migrated_problems)

    v1 = not present(lib.REGISTRY)
    if v1 and not present(lib.COVERAGE):
        return None, None
    try:
        registry = (migrated(parsed(lib.COVERAGE, lambda value: lib.V1_COVERAGE(value, "coverage"))) if v1
                    else parsed(lib.REGISTRY, lib.schema_problems))
        paths = {ob: o.get("conformance", {}).get("mutants") for ob, o in registry["obligations"].items()}
        mutants = {ob: parsed(path, lambda value: lib.MUTANT_FILE(value, ob))
                   for ob, path in paths.items() if path and present(path)}
    except BaseProblem as error:
        return None, str(error)
    return Snapshot(registry, mutants, v1), None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    parser.add_argument("--base-ref", help="git ref whose registry (or v1 coverage, converted in memory) "
                                           "no evidence may fall below")
    output = parser.add_mutually_exclusive_group()
    output.add_argument("--plan", choices=["quint", "sameness", "vectors", "conformance", "mutants"],
                        help="quint: one line per Quint check (file main control invariant witness max_steps "
                             "witness_max_steps run_samples run_steps); sameness, vectors, conformance: one line "
                             "of key=value fields per obligation that has the link (formal/sameness/check.sh, "
                             "formal/vectors/check.sh, the conformance job); mutants: one per mutation shard")
    output.add_argument("--affected", metavar="REF",
                        help="the obligations a change since the merge base of REF and HEAD affects (`all`: "
                             "every obligation), and each CI job's share of them, as JSON")
    output.add_argument("--emit-pins", metavar="FILE",
                        help="write RegistryPins.lean (A12) to FILE, for `lake env lean FILE` in formal/lean; "
                             "with --base-ref, a strengthened statement's bridge is pinned against the base")
    output.add_argument("--check-receipts", metavar="DIR",
                        help="check DIR/<obligation>.tsv, the receipt of each vector link's replay, against --head "
                             "and the registry; one per link of --obligations (default: every vector link)")
    parser.add_argument("--head", metavar="SHA", help="the commit the receipts must have been written at")
    parser.add_argument("--obligations", type=lambda ids: ids.split(","), help="ID[,ID...]: the expected receipts")
    parser.add_argument("--mutation-base", metavar="REF", help="the mutation shards' REF for --affected (default: its own)")
    parser.add_argument("--github-output", metavar="FILE", help="append --affected's plan to FILE as job outputs")
    args = parser.parse_args()
    for flag, given, needed, present in (("--head", args.head, "--check-receipts", args.check_receipts),
                                         ("--obligations", args.obligations, "--check-receipts", args.check_receipts),
                                         ("--mutation-base", args.mutation_base, "--affected", args.affected),
                                         ("--github-output", args.github_output, "--affected", args.affected)):
        if given is not None and present is None:
            parser.error(f"{flag} needs {needed}")
    if args.check_receipts and not args.head:
        parser.error("--check-receipts needs --head")
    root = Path(args.root).resolve()
    try:
        registry = lib.parse((root / lib.REGISTRY).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        parser.error(f"unreadable {lib.REGISTRY}: {error}")
    if args.check_receipts:
        problems = lib.schema_problems(registry)
        if problems:  # receipts against a malformed registry could silently skip a minimum
            sys.exit("\n".join(problems))
        problems = check_receipts(root, registry, args.check_receipts, args.head, args.obligations)
        print(json.dumps({"head": args.head, "receipts": args.obligations or vector_links(registry),
                          "problems": problems}, indent=2))
        return 1 if problems else 0
    if args.plan or args.affected is not None:
        problems = lib.schema_problems(registry)
        if problems:  # a plan from a malformed registry could silently skip checks
            sys.exit("\n".join(problems))
    if args.affected is not None:
        try:
            changed = changed_since(root, args.affected)
            mutation = (changed if args.mutation_base in (None, args.affected)
                        else changed_since(root, args.mutation_base))
            plan = affected_plan(root, registry, changed, mutation)
        except ValueError as error:
            sys.exit(str(error))
        for warning in plan["warnings"]:
            print(warning, file=sys.stderr)
        print(json.dumps({"base": args.affected, "mutation_base": args.mutation_base or args.affected,
                          "changed": changed, **plan}, indent=2))
        if args.github_output:
            with open(args.github_output, "a", encoding="utf-8") as out:
                out.write("".join(f"{key}={value}\n" for key, value in github_outputs(plan).items()))
        return 0
    if args.plan:
        if args.plan == "quint":
            for row in lib.quint_plan(registry):
                print(*row)
            return 0
        plans = {"sameness": lib.sameness_plan, "vectors": lib.vectors_plan, "conformance": lib.conformance_plan,
                 "mutants": partial(mutants_plan, root)}
        try:
            rows = plans[args.plan](registry)
        except ValueError as error:
            sys.exit(str(error))
        spaced = [f"{row['ob']}: {k} {v!r} holds whitespace" for row in rows for k, v in row.items()
                  if re.search(r"\s", str(v))]
        if spaced:  # a key=value line cannot carry it
            sys.exit("\n".join(spaced))
        for row in rows:
            print(" ".join(f"{k}={v}" for k, v in row.items()))
        return 0
    records = lib.catalog(root)
    base, base_problem = (load_base(root, args.base_ref, partial(migrate.convert, records=records))
                          if args.base_ref else (None, None))
    if args.emit_pins:
        problems = lib.schema_problems(registry) or ([base_problem] if base_problem else [])
        text, problems = (None, problems) if problems else pins(root, registry, base)
        if problems:  # pins of a malformed registry could silently skip statements
            sys.exit("\n".join(problems))
        Path(args.emit_pins).write_text(text, encoding="utf-8")
        return 0
    report = audit(root, registry, records, base)
    problems = ([base_problem] if base_problem else []) + report.problems
    for notice in report.restated:  # a restatement is always visible, never silent
        print(notice, file=sys.stderr)
    covered = report.covered & set(records)
    print(json.dumps({"covered": len(covered), "catalog": len(records),
                      "percent": round(100 * len(covered) / len(records), 1) if records else 0.0,
                      "not_covered": sorted(set(records) - covered), "levels": report.levels,
                      "ratchet": {"base": args.base_ref, "migrated_v1": bool(base and base.migrated),
                                  "mode": "enforced" if base else
                                  ("bootstrap" if args.base_ref and not base_problem else "off")},
                      "refinement_claimed": False, "warnings": report.warnings, "restated": report.restated,
                      "problems": problems}, indent=2))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
