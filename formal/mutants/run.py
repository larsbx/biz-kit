#!/usr/bin/env python3
"""Run an obligation's mutants, each judged only by the link its expectation names.

formal/mutants/<obligation>.json (formal_layer §2.1 MutantFile) lists mutants of code,
adapters, Quint and Lean models, each with the link expected to kill it, or the reason it
survives (`equivalent`, `model_gap`). The runner works in a git worktree of HEAD under
$RUNNER_TEMP, so the checkout is never touched; mix builds code and adapter mutants, and runs
the conformance test, there against a copy of the checkout's deps/ (run `mix deps.get` first).
It first runs each link it needs on the unmutated tree, which must pass. Then, per mutant, it
applies the replacement, builds, runs the links, restores the target and compares. Each write
of a target gets an mtime in a later whole second than its last: mix sees a change only by
size or by such an mtime.

  * killed_by L: L must refute the mutant (others may too); a survivor is a mismatch;
  * equivalent, model_gap: every link of the mutant's kind must pass; a kill is a mismatch.
    Those links are: the conformance test for code and adapter mutants; quint_verify and
    the sameness links for Quint mutants; the kernel check and the sameness links for Lean
    mutants; quint_verify for a guard conjunct (N1), quint_control for an invariant
    conjunct (N2);
  * a runner error, never a kill: an anchor that does not occur exactly once, a mutant
    that does not build, a link that fails without refuting (a crash, a missing tool, a
    timeout), a link that refutes the unmutated tree, a kernel build that fails other than by
    `decide` refuting its check module's own propositions, and shape.py rejecting a mutated
    spec (`FAIL local-shape`, no family ran). The kernel link kills only by refuting the
    obligation's own kernel_check.theorem: a refutation of another theorem of the module (another
    obligation's) leaves it standing.

A Lean mutant's module is built with its proofs replaced by `sorry`, so the links run and
a broken proof never counts as a kill (J2 fatal flaw 11); a Lean mutant that changes only
proofs is an error. quint_control has no baseline: the control violates the invariant by
design, and N2 kills when it violates the one conjunct a mutant leaves.

Usage: run.py [--root DIR] --obligations ID[,ID…] [--kinds KIND[,KIND…]] [--out FILE]
prints a line per mutant and writes them as JSON lines to --out (a CI artifact, never
committed). Exit 0 iff every mutant behaved as expected; 2 on a usage error or if any mutant
ended in a runner error, which establishes nothing about it; else 1. Set QUINT to the quint
executable (default `quint`). The sameness links build the worktree's own formal_vectors:
an inherited FORMAL_VECTORS is dropped.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
_spec = spec_from_file_location("formal_registry", ROOT / "scripts/formal_registry.py")
lib = module_from_spec(_spec)
_spec.loader.exec_module(lib)

CONFORMANCE = ("VC_T", "VC_P", "ST", "SEC", "FR")
GROUP = {**{link: "conformance" for link in CONFORMANCE}, **{link: link for link in lib.KILLERS if link not in CONFORMANCE}}
SAMENESS = ("S1", "S2", "S3", "local")
KIND_GROUPS = {"code": ("conformance",), "adapter": ("conformance",), "quint": ("quint_verify", *SAMENESS),
               "lean": ("kernel", *SAMENESS)}
NO_BASELINE = {"quint_control"}
MIX_KINDS = ("code", "adapter")
MIX_PATHS = ("MIX_BUILD_PATH", "MIX_BUILD_ROOT", "MIX_DEPS_PATH")
TREE_TOOLS = {"conformance": MIX_PATHS, **{link: ("FORMAL_VECTORS",) for link in SAMENESS}}
# The toolchain each build and link runs on (Tools), which CI installs per shard: mix for code and adapter
# builds and the conformance test, lake for Lean builds and the kernel check, quint for Quint builds and
# quint verify (Apalache); the sameness links' check.sh builds formal_vectors with lake and runs quint
# test, run (its Rust evaluator) and verify. CI starts Postgres, which the conformance test uses, with mix.
# The audit's mutation shards group the kinds by BUILD_TOOLCHAIN, in its order.
TOOLCHAINS = ("beam", "lean", "quint")
BUILD_TOOLCHAIN = {**dict.fromkeys(MIX_KINDS, "beam"), "quint": "quint", "conjunct": "quint", "lean": "lean"}
LINK_TOOLCHAINS = {"conformance": frozenset({"beam"}), "kernel": frozenset({"lean"}),
                   **dict.fromkeys(("quint_verify", "quint_control"), frozenset({"quint"})),
                   **dict.fromkeys(SAMENESS, frozenset({"lean", "quint"}))}
assert set(GROUP) == set(lib.KILLERS) and set(GROUP.values()) == set(LINK_TOOLCHAINS)


class RunnerError(Exception):
    """The run cannot go on: the checkout or the worktree is not as the runner needs it."""


class LinkError(Exception):
    """A link failed without refuting the mutant."""


def tail(out, lines=12):
    return "\n".join(out.strip().splitlines()[-lines:])


# What each link's output says.

TAGS = re.compile(r"\[(VC_T|VC_P|ST|SEC|FR)\] ")
LOCATED = r"^error: (?:\./)*(?P<file>\S+?\.lean):(?P<line>\d+):\d+: "
ERROR = re.compile(LOCATED, re.M)
REFUTATION = re.compile(LOCATED + r"Tactic `decide` proved that the proposition\n(?:  .*\n)+is false$", re.M)


def conformance_refutes(status, out):
    """The driver's tags (formal/vectors/formal_vectors.ex) in a failed ExUnit run."""
    if status == 0:
        return set()
    tags = set(TAGS.findall(out))
    if not tags:
        raise LinkError(f"the conformance test failed without a check's tag:\n{tail(out)}")
    return tags


def module_file(module):
    return module.replace(".", "/") + ".lean"


def kernel_refutes(module, theorem, source, status, out):
    """`lake build <module>`, `source` its text: an error unless every error it reports is
    `decide` refuting a proposition of the module's own file, and a kill iff one of them is in
    `theorem`. The build also elaborates the module's imports, whose proofs are not sorried; a
    refutation there is a broken proof, not the vectors. Lean elaborates every declaration of
    the file, so a theorem with no refutation holds."""
    if status == 0:
        return set()
    errors = [(m["file"], int(m["line"])) for m in ERROR.finditer(out)]
    refuted = [(m["file"], int(m["line"])) for m in REFUTATION.finditer(out)]
    if not refuted or refuted != errors or {file for file, _ in errors} != {module_file(module)}:
        raise LinkError(f"lake build {module} failed without its kernel check refuting the vectors:\n{tail(out)}")
    lines = theorems(source).get(theorem)
    if lines is None:
        raise LinkError(f"{module_file(module)} declares no theorem {theorem}")
    return {"kernel"} if any(line in lines for _, line in refuted) else set()


def verify_refutes(link, status, out):
    if status != 0 and "[violation]" in out:
        return {link}
    if status == 0 and "[ok]" in out:
        return set()
    raise LinkError(f"quint verify neither verified nor found a violation:\n{tail(out)}")


def driver_refutes(link, status, out):
    """formal/sameness/check.sh: exit 1 with a `FAIL <link>:` line refutes, 0 passes, anything
    else is a tool error. `FAIL local-shape:` (shape.py rejects the spec) ran no family."""
    if status == 0:
        return set()
    if status == 1 and re.search(rf"^FAIL {re.escape(link)}:", out, re.M):
        return {link}
    if status == 1 and link == "local" and re.search(r"^FAIL local-shape:", out, re.M):
        raise LinkError(f"the mutant leaves the shape grammar, so no `local` family ran:\n{tail(out)}")
    raise LinkError(f"formal/sameness/check.sh --only {link} failed (exit {status}) without refuting:\n{tail(out)}")


# Lean sources: their commands and theorems, and their proofs replaced by `sorry`.

MODIFIERS = r"(?:@\[[^\]\n]*\]\s*)*(?:(?:private|protected|noncomputable|nonrec|partial|unsafe)\s+)*"
DECLARATION = re.compile(MODIFIERS + r"(?:theorem|lemma|example)\b")
THEOREM = re.compile(MODIFIERS + r"(?:theorem|lemma)\s+(?P<name>[^\s:({\[⦃]+)")
SCOPE = re.compile(r"namespace\s+(?P<namespace>\S+)|(?:noncomputable\s+)?section\b|(?P<end>end)\b")
CHECK = re.compile(r"#(?:guard|eval)\b")


def comments_and_strings(text):
    """The (start, end) of each comment (nested `/- -/` included) and string literal."""
    spans, i = [], 0
    while i < len(text):
        if text.startswith("--", i):
            end = text.find("\n", i)
            end = len(text) if end < 0 else end
        elif text.startswith("/-", i):
            depth, end = 1, i + 2
            while depth and end < len(text):
                if text.startswith("/-", end):
                    depth, end = depth + 1, end + 2
                elif text.startswith("-/", end):
                    depth, end = depth - 1, end + 2
                else:
                    end += 1
        elif text[i] == '"':
            end = i + 1
            while end < len(text) and text[end] != '"':
                end += 2 if text[end] == "\\" else 1
            end += 1
        else:
            i += 1
            continue
        spans.append((i, end))
        i = end
    return spans


KEYWORD = re.compile(r"(?<![\w'.!?])(let|have|where)(?![\w'!?])")


def statement_end(code, start, stop):
    """Where a declaration's statement ends, at bracket depth 0: its `:=` (not a `let` or
    `have` binding's), its `where`, or the newline before its first `|` alternative; None if
    none is in code[start:stop]."""
    depth, bindings = 0, 0
    for i in range(start, stop):
        c = code[i]
        depth += (c in "([{⟨") - (c in ")]}⟩")
        word = KEYWORD.match(code, i) if depth == 0 else None
        if word and word.group(1) == "where":
            return i, ":= sorry"
        bindings += bool(word)
        if depth == 0 and code.startswith(":=", i):
            if not bindings:
                return i, ":= sorry"
            bindings -= 1
        if depth == 0 and c == "\n" and code[i + 1:stop].lstrip(" ").startswith("|"):
            return i, " := sorry"
    return None


def commands(text):
    """`text` with its comments and strings blanked, and the (start, stop) of each command: a
    command starts at a non-blank column-0 line outside a comment and ends where the next starts."""
    spans = comments_and_strings(text)
    code = list(text)
    for start, end in spans:
        code[start:end] = [c if c == "\n" else " " for c in text[start:end]]
    starts = [p for p in range(len(text)) if (p == 0 or text[p - 1] == "\n") and text[p] not in " \t\n"
              and not any(start < p < end for start, end in spans)]
    return "".join(code), list(zip(starts, starts[1:] + [len(text)]))


def theorems(text):
    """Each theorem and lemma of a Lean source by its full name, in its `namespace`s: the range of
    1-based lines its command spans."""
    code, spans = commands(text)
    scopes, found = [], {}
    for start, stop in spans:
        scope, declared = SCOPE.match(code, start), THEOREM.match(code, start)
        if scope and scope["end"]:
            scopes = scopes[:-1]
        elif scope:
            scopes.append(scope["namespace"].split(".") if scope["namespace"] else [])
        elif declared:
            name = declared["name"]
            full = name.removeprefix("_root_.") if name.startswith("_root_.") else \
                ".".join([*(part for names in scopes for part in names), name])
            found[full] = range(text.count("\n", 0, start) + 1, text.count("\n", 0, stop - 1) + 2)
    return found


def sorry_proofs(text):
    """`text` with every theorem, lemma and example proved by `sorry`, and #guard and #eval
    commands dropped (`commands` delimits them)."""
    code, spans = commands(text)
    pieces = [text[:spans[0][0]] if spans else text]
    for p, stop in spans:
        command = text[p:stop]
        declared = DECLARATION.match(text, p)
        end = statement_end(code, declared.end(), stop) if declared else None
        if CHECK.match(command):
            command = ""
        elif end:
            body = text[end[0]:stop]
            command = text[p:end[0]] + end[1] + body[len(body.rstrip()):]
        pieces.append(command)
    return "".join(pieces)


# The toolchain: builds and links on a worktree.

class Tools:
    """The real builds and links; `work` beside the worktree holds what the tools write."""

    def __init__(self, timeout):
        self.timeout, self.quint = timeout, os.environ.get("QUINT", "quint")

    @staticmethod
    def env(link, **extra):
        """os.environ without what would point `link` at the checkout's build, not the tree's."""
        return {**{k: v for k, v in os.environ.items() if k not in TREE_TOOLS[link]}, **extra}

    @staticmethod
    def write(path, data):
        """Writes `data` to `path` with an mtime in a later whole second than the file's last
        one, and not in the future. mix sees a source change only by its size or by an mtime in
        a later whole second than at its last compile: a same-size edit written in that second
        would leave the previous mutant's binary in place, to be judged as this one's."""
        last = int(path.stat().st_mtime)
        path.write_bytes(data)
        while int(path.stat().st_mtime) <= last:  # the file system's clock may lag time.time()
            time.sleep(max(last + 1 - time.time(), 0) + 0.01)
            os.utime(path)

    def sh(self, cmd, cwd, env=None):
        try:
            done = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=self.timeout, env=env)
        except subprocess.TimeoutExpired:
            raise LinkError(f"{' '.join(map(str, cmd))} timed out after {self.timeout} s") from None
        except OSError as error:
            raise LinkError(f"{cmd[0]}: {error}") from None
        return done.returncode, done.stdout + done.stderr

    def mix(self, args, cwd):
        """`mix` in a worktree app (MIX_ENV=test) on the worktree's own deps and _build, which
        no inherited MIX_BUILD_PATH, MIX_BUILD_ROOT or MIX_DEPS_PATH may redirect."""
        return self.sh(["mix", *args], cwd, self.env("conformance", MIX_ENV="test"))

    def build(self, kind, ob, o, tree, target):
        if kind in MIX_KINDS:
            status, out = self.mix(["compile"], tree / "apps" / o["app"])
        elif kind == "lean":
            if Path(target).parent != Path("formal/lean"):
                return f"{target} is not a module of formal/lean"
            status, out = self.sh(["lake", "build", Path(target).stem], tree / "formal/lean")
        else:
            status, out = self.sh([self.quint, "typecheck", str(tree / target)], tree.parent / "work")
        return None if status == 0 else tail(out)

    def link(self, group, ob, o, tree, mutant):
        q, c = o.get("quint", {}), o.get("conformance", {})
        if group == "conformance":
            if "test" not in c:
                raise LinkError(f"{ob} names no conformance test")
            app = Path(*Path(c["test"]).parts[:2])
            return conformance_refutes(*self.mix(["test", str(Path(c["test"]).relative_to(app))], tree / app))
        if group == "kernel":
            if "kernel_check" not in c:
                raise LinkError(f"{ob} names no kernel check")
            module, theorem = c["kernel_check"]["module"], c["kernel_check"]["theorem"]
            status, out = self.sh(["lake", "build", module], tree / "formal/lean")
            source = (tree / "formal/lean" / module_file(module)).read_text(encoding="utf-8") if status else ""
            return kernel_refutes(module, theorem, source, status, out)
        if group in SAMENESS:
            return driver_refutes(group, *self.sh(["bash", "formal/sameness/check.sh", "--only", group, ob], tree,
                                                  self.env(group)))
        main = q.get("main" if group == "quint_verify" else "control")
        if not main:
            raise LinkError(f"{ob} names no Quint {'main' if group == 'quint_verify' else 'control'} module")
        return verify_refutes(group, *self.sh(
            [self.quint, "verify", f"--main={main}", f"--invariant={q['invariant']}",
             f"--max-steps={q.get('witness_max_steps', q['max_steps'])}", str(tree / q["file"])], tree.parent / "work"))


# The run.

def git(repo, *args):
    done = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    if done.returncode:
        raise RunnerError(f"git {' '.join(args)}: {done.stderr.strip()}")
    return done.stdout


def groups(m):
    expect = m["expect"]
    if "killed_by" in expect:
        return [GROUP[expect["killed_by"]]]
    if m["kind"] == "conjunct":
        return ["quint_verify" if "guard" in m else "quint_control"]
    return list(KIND_GROUPS[m["kind"]])


def toolchains(mutants):
    """The toolchains that building `mutants` and running the links that judge them need."""
    return {BUILD_TOOLCHAIN[m["kind"]] for m in mutants} | {
        toolchain for m in mutants for group in groups(m) for toolchain in LINK_TOOLCHAINS[group]}


def judged(m, status, by=(), message=""):
    [(expected, detail)] = m["expect"].items()
    if status == "error":
        ok = False
    elif expected == "killed_by":
        ok = status == "killed" and detail in by
        message = message or ("" if ok else f"expected to be killed by {detail}, " +
                              (f"killed by {', '.join(sorted(by))}" if by else "survived"))
    else:
        ok = status == "survived"
        message = message or ("" if ok else f"{expected} ({detail}), but killed by {', '.join(sorted(by))}")
    return {"id": m["id"], "kind": m["kind"], "expect": f"{expected} {detail}", "status": status,
            "by": sorted(by), "ok": ok, "message": message}


def mutate(m, ob, o, tree, tools, baseline):
    target = tree / m["target"]
    original = target.read_bytes()
    text = original.decode("utf-8")
    occurs = text.count(m["anchor"])
    if occurs != 1:
        return judged(m, "error", message=f"anchor occurs {occurs} times in {m['target']}")
    for group in groups(m):
        if group not in NO_BASELINE and group not in baseline:
            try:
                refuted = tools.link(group, ob, o, tree, None)
                baseline[group] = f"{group} refutes the unmutated tree ({', '.join(sorted(refuted))})" if refuted else None
            except LinkError as error:
                baseline[group] = f"{group} fails on the unmutated tree: {error}"
        if baseline.get(group):
            return judged(m, "error", message=baseline[group])
    mutated = text.replace(m["anchor"], m["replacement"], 1)
    if m["kind"] == "lean":
        mutated = sorry_proofs(mutated)
        if mutated == sorry_proofs(text):
            return judged(m, "error", message="the mutant changes only proofs, which are replaced by sorry")
    tools.write(target, mutated.encode("utf-8"))
    try:
        broken = tools.build(m["kind"], ob, o, tree, m["target"])
        if broken:
            return judged(m, "error", message=f"does not compile: {broken}")
        by = set().union(*(tools.link(group, ob, o, tree, m["id"]) for group in groups(m)))
        return judged(m, "killed" if by else "survived", by)
    except LinkError as error:
        return judged(m, "error", message=str(error))
    finally:
        tools.write(target, original)
        if git(tree, "status", "--porcelain", "--untracked-files=no"):
            raise RunnerError(f"the worktree is not clean after mutant {m['id']}")


def run_mutants(root, ob, o, mutants, tools, kinds=None, scratch=None):
    """The outcome of each selected mutant of `mutants` (a schema-valid MutantFile of `ob`).
    A worktree has no deps/ (git ignores it): mix, which builds code and adapter mutants and runs
    the conformance test (toolchains' beam), uses a copy of the checkout's, which must match its
    mix.lock, and the worktree's own _build."""
    if git(root, "status", "--porcelain", "--untracked-files=no"):
        raise RunnerError(f"{root} has uncommitted changes to tracked files; mutants run on HEAD")
    selected = [m for m in mutants["mutants"] if not kinds or m["kind"] in kinds]
    mix = "beam" in toolchains(selected)
    if mix and not (root / "deps").is_dir():
        raise RunnerError(f"{root} has no deps/: run `mix deps.get` there before mutants that mix builds or "
                          "the conformance test judges")
    base = Path(tempfile.mkdtemp(prefix="bizkit-mutants-", dir=scratch or os.environ.get("RUNNER_TEMP")))
    tree = base / "tree"
    (base / "work").mkdir()
    git(root, "worktree", "add", "--detach", "--quiet", str(tree), "HEAD")
    try:
        if mix and not (tree / "deps").exists():
            shutil.copytree(root / "deps", tree / "deps", symlinks=True)
        baseline = {}
        return [{"obligation": ob, **mutate(m, ob, o, tree, tools, baseline)} for m in selected]
    finally:
        git(root, "worktree", "remove", "--force", str(tree))
        shutil.rmtree(base, ignore_errors=True)


def load(root, ob, registry):
    o = registry["obligations"].get(ob)
    if o is None:
        raise RunnerError(f"{ob} is not in {lib.REGISTRY}")
    path = o.get("conformance", {}).get("mutants", f"formal/mutants/{ob}.json")
    try:
        mutants = lib.parse((root / path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise RunnerError(f"{ob}: no readable mutant file {path}: {error}") from None
    problems = lib.MUTANT_FILE(mutants, path) or (
        [f"{path} is for {mutants['obligation']}"] if mutants["obligation"] != ob else [])
    if problems:
        raise RunnerError("\n".join(problems))
    return o, mutants


def exit_status(results):
    """0 iff every mutant behaved as expected; 2 if any ended in a runner error; else 1."""
    return 2 if any(r["status"] == "error" for r in results) else 0 if all(r["ok"] for r in results) else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--obligations", required=True, type=lambda s: s.split(","))
    parser.add_argument("--kinds", type=lambda s: set(s.split(",")), help="code, adapter, quint, lean, conjunct")
    parser.add_argument("--out", type=Path, help="JSON lines, one outcome per mutant")
    parser.add_argument("--timeout", type=int, default=3600, help="seconds per build or link")
    args = parser.parse_args()
    if args.kinds and args.kinds - {"code", "adapter", "quint", "lean", "conjunct"}:
        parser.error(f"unknown kinds {sorted(args.kinds)}")
    root = args.root.resolve()
    try:
        registry = lib.parse((root / lib.REGISTRY).read_text(encoding="utf-8"))
        problems = lib.schema_problems(registry)
        if problems:
            raise RunnerError("\n".join(problems))
        loaded = [(ob, *load(root, ob, registry)) for ob in args.obligations]
        results = [r for ob, o, mutants in loaded
                   for r in run_mutants(root, ob, o, mutants, Tools(args.timeout), args.kinds)]
    except (OSError, ValueError, RunnerError) as error:
        print(f"run.py: {error}", file=sys.stderr)
        return 2
    for r in results:
        print(f"{'ok      ' if r['ok'] else 'MISMATCH'} {r['obligation']} {r['id']} {r['kind']} expect {r['expect']}: "
              f"{r['status']}{' by ' + ','.join(r['by']) if r['by'] else ''}{' — ' + r['message'] if r['message'] else ''}")
    if args.out:
        args.out.write_text("".join(json.dumps(r) + "\n" for r in results), encoding="utf-8")
    return exit_status(results)


if __name__ == "__main__":
    sys.exit(main())
