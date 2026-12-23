#!/usr/bin/env python3
"""biz-kit module induction: link a module's code to its formal models.

formal/link/links.json (schema biz-kit.formal-links.v1) lists, per module
obligation, the model, the committed sequences generated from it, the replay
test that drives the real code through them, and the mutants that replay must
kill. Each entry declares the induction stage it has reached (I0 to I5,
formal/link/README.md); `check` enforces every gate up to that stage.

  link.py check [--fresh]   validate the manifest and every entry's gates;
                            --fresh also regenerates each sequence file in
                            memory and compares it (needs quint, java)
  link.py generate ID       write ID's sequences
  link.py mutants ID        run ID's mutants against its replay (needs the app's
                            test database); exit 1 if one survives
  link.py agree [ID]        I6: build the Lean twin, check its theorems' axioms, and replay
                            the sequences through it (all I6 links without ID; needs lake)
  link.py plan              print the replay, mutant and agreement commands, one per line
  link.py new --app A --name N [--tla] [--root DIR]
                            scaffold a module's induction from the templates
  link.py jar               print the path of the pinned tla2tools.jar

stdlib only; run with `python3 -I`.
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
import urllib.request
from collections import deque
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = "formal/link/links.json"
SCHEMA = "biz-kit.formal-links.v1"
HARNESS = "formal/link/formal_link.ex"
BROWSER = "formal/link/browser_replay.cjs"
TEMPLATES = Path(__file__).resolve().parent / "templates"
STAGES = ("I0", "I1", "I2", "I3", "I4", "I5", "I6")
LEAN = "formal/lean"
AXIOMS = {"propext", "Classical.choice", "Quot.sound"}
MIN_MUTANTS = 3
# Stable release candidate: SHA-256 is the identity, not the mutable release URL.
# Upstream v1.7.4 release notes also publish SHA-1 bee4a54f3ee3d4afc347c3240ec2d9e93b075104.
TLA = {"version": "v1.7.4", "sha256": "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"}
LABEL = "label"


# -- manifest -----------------------------------------------------------------

def load(root=ROOT):
    return json.loads((root / MANIFEST).read_text(encoding="utf-8"))


def stage_index(entry):
    return STAGES.index(entry["stage"])


def gates(link_id, e, root=ROOT):
    """Problems with entry `e` at its declared stage. Each stage adds a gate."""
    p, at = [], stage_index(e) if e.get("stage") in STAGES else -1
    exists = lambda rel: (root / rel).is_file()
    if at < 0:
        return [f"{link_id}: stage must be one of {', '.join(STAGES)}"]
    if e.get("kind") not in ("quint", "tla"):
        p.append(f"{link_id}: kind must be quint or tla")
    # I0 decision: the module's decision document exists and names its model.
    if not exists(e.get("decision", "")):
        p.append(f"{link_id}: I0 needs the decision document {e.get('decision')}")
    elif at >= 2 and e["model"]["file"] not in (root / e["decision"]).read_text(encoding="utf-8"):
        p.append(f"{link_id}: the decision document must name the model {e['model']['file']}")
    # I1 contract: test-first tests of the module's contract.
    if at >= 1:
        tests = e.get("contract_tests", [])
        if not tests or not all(exists(t) for t in tests):
            p.append(f"{link_id}: I1 needs contract_tests, each an existing file")
    # I2 model: a checked model with a control and a witness.
    if at >= 2:
        m = e.get("model", {})
        if not exists(m.get("file", "")):
            p.append(f"{link_id}: I2 needs the model {m.get('file')}")
        elif e["kind"] == "quint":
            text = (root / m["file"]).read_text(encoding="utf-8")
            reg = json.loads((root / "formal/registry.json").read_text())["obligations"].get(link_id)
            if not reg or reg.get("quint", {}).get("file") != m["file"]:
                p.append(f"{link_id}: I2 needs a registry obligation {link_id} on {m['file']}")
            if not re.search(rf"\bvar {LABEL}: str\b", text):
                p.append(f"{link_id}: a linked Quint model declares `var {LABEL}: str`")
        elif e["kind"] == "tla":
            if not exists(m.get("config", "")) or not exists(m.get("check", "")):
                p.append(f"{link_id}: I2 needs the TLC config and its check script")
    # I3 linked: committed sequences and a replay of the real code through them.
    if at >= 3:
        s, r = e.get("sequences", {}), e.get("replay", {})
        if not exists(s.get("file", "")):
            p.append(f"{link_id}: I3 needs the sequences {s.get('file')} (link.py generate {link_id})")
        if not exists(r.get("test", "")):
            p.append(f"{link_id}: I3 needs the replay test {r.get('test')}")
        else:
            replay = (root / r["test"]).read_text(encoding="utf-8")
            if Path(s.get("file", "-")).name not in replay:
                p.append(f"{link_id}: the replay test must read {Path(s.get('file', '-')).name}")
            if re.search(r"@moduletag\s+skip:", replay):
                p.append(f"{link_id}: the replay test is still skipped (the scaffold's placeholder)")
        if e["kind"] == "quint" and not s.get("labels"):
            p.append(f"{link_id}: I3 needs the labels every kept trace set must cover")
    # I4 mutation: mutants that each remove one rule, anchored exactly once.
    if at >= 4:
        ms = e.get("mutants", [])
        if len(ms) < MIN_MUTANTS:
            p.append(f"{link_id}: I4 needs at least {MIN_MUTANTS} mutants")
        for m in ms:
            target = root / m.get("file", "-")
            count = target.read_text(encoding="utf-8").count(m.get("anchor", "\0")) if target.is_file() else 0
            if count != 1:
                p.append(f"{link_id}: mutant {m.get('id')}: anchor occurs {count} times in {m.get('file')}")
            if not m.get("meaning"):
                p.append(f"{link_id}: mutant {m.get('id')}: say which rule it removes (meaning)")
    # I5 CI: a workflow runs the replay and the mutants.
    if at >= 5:
        flows = "".join(f.read_text(encoding="utf-8") for f in (root / ".github/workflows").glob("*.yml"))
        app_rel = e.get("replay", {}).get("test", "").removeprefix(f"apps/{e['app']}/")
        if app_rel not in flows:
            p.append(f"{link_id}: I5 needs a workflow that runs {app_rel}")
        if f"link.py mutants {link_id}" not in flows:
            p.append(f"{link_id}: I5 needs a workflow that runs `link.py mutants {link_id}`")
    # I6 Lean twin: an unbounded proof of the model's invariant, kernel-checked in the
    # Lean shards, and agreement with the model on the committed sequences.
    if at >= 6:
        p += lean_problems(link_id, e, root)
    return p


def lean_problems(link_id, e, root=ROOT):
    p, lean = [], e.get("lean", {})
    module = lean.get("module", "")
    source = root / LEAN / f"{module}.lean"
    if not module or not source.is_file():
        return [f"{link_id}: I6 needs lean.module, a file in {LEAN}"]
    targets = re.search(r"defaultTargets\s*=\s*\[(.*?)\]", (root / LEAN / "lakefile.toml").read_text(), re.S)
    if not targets or f'"{module}"' not in targets.group(1):
        p.append(f"{link_id}: {module} must be a default target of {LEAN}/lakefile.toml (the shards kernel-check it)")
    text = source.read_text(encoding="utf-8")
    names = [lean.get("theorem", "")] + lean.get("witnesses", []) + lean.get("controls", [])
    if not lean.get("theorem") or not lean.get("witnesses") or not lean.get("controls"):
        p.append(f"{link_id}: I6 needs lean.theorem, lean.witnesses and lean.controls")
    for name in filter(None, names):
        if f"theorem {name.rsplit('.', 1)[-1]}" not in text:
            p.append(f"{link_id}: {name} is not a theorem of {module}")
    if not (root / lean.get("agreement", "-")).is_file():
        p.append(f"{link_id}: I6 needs lean.agreement, the checker replaying the sequences through the twin")
    if e.get("kind") == "quint":
        reg = json.loads((root / "formal/registry.json").read_text())["obligations"].get(link_id, {})
        if module not in reg.get("lean", {}).get("modules", []):
            p.append(f"{link_id}: the registry obligation must hold the twin (lean.modules {module})")
        elif registry_level(reg, root) not in ("dual", "agreed", "conformant", "boundary"):
            p.append(f"{link_id}: the registry obligation must reach level dual (Lean twin, witnesses, control)")
    return p


def registry_level(o, root=ROOT):
    import importlib.util
    spec = importlib.util.spec_from_file_location("formal_registry", root / "scripts/formal_registry.py")
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib.level(o)


def harness_problems(doc, root=ROOT):
    """Every app with an Elixir replay holds a byte-identical copy of the harness."""
    canonical = (root / HARNESS).read_bytes()
    apps = {e["app"] for e in doc["links"].values() if stage_index(e) >= 3}
    return [f"apps/{a}/test/support/formal_link.ex must be a copy of {HARNESS} (link.py check fixes nothing; copy it)"
            for a in sorted(apps)
            if not (root / f"apps/{a}/test/support/formal_link.ex").is_file()
            or (root / f"apps/{a}/test/support/formal_link.ex").read_bytes() != canonical]


# -- sequences: Quint ---------------------------------------------------------

def itf(v):
    if isinstance(v, dict):
        if "#set" in v:
            return sorted((itf(x) for x in v["#set"]), key=json.dumps)
        if "#bigint" in v:
            return int(v["#bigint"])
        if "#map" in v:
            return {k: itf(x) for k, x in v["#map"]}
        if "tag" in v:
            return itf(v["value"]) if v["tag"] == "Some" else None
        return {k: itf(x) for k, x in v.items()}
    if isinstance(v, list):
        return [itf(x) for x in v]
    return v


def quint_traces(e, root=ROOT):
    m, s = e["model"], e["sequences"]
    with tempfile.TemporaryDirectory() as out:
        subprocess.run(["quint", "run", f"--main={m['main']}", m["file"], f"--invariant={m['invariant']}",
                        f"--max-steps={s['max_steps']}", f"--n-traces={s['samples']}",
                        f"--max-samples={s['samples']}", f"--seed={s['seed']}", "--mbt",
                        f"--out-itf={out}/t{{seq}}.itf.json"], cwd=root, check=True, capture_output=True)
        files = sorted(Path(out).glob("t*.itf.json"), key=lambda f: int(f.name[1:].split(".")[0]))
        sampled = []
        for f in files:
            states = json.loads(f.read_text())["states"]
            plain = [{k.rsplit("::", 1)[-1]: itf(x) for k, x in st.items() if "::" in k and not k.startswith("mbt::")}
                     for st in states]
            steps = []
            for raw, after in zip(states[1:], plain[1:]):
                action = raw["mbt::actionTaken"]
                picks = {k: itf(x) for k, x in raw["mbt::nondetPicks"].items()}
                steps.append({"action": action, "args": {k: picks[k] for k in s["actions"][action]},
                              "label": after[LABEL], "state": after})
            sampled.append({"init": plain[0], "steps": steps})
    return select(sampled, s["labels"], s["cover"])


def select(sampled, labels, cover):
    """Traces, in sampled order, in which each label occurs in at least `cover` traces (greedy)."""
    need, kept = {l: cover for l in labels}, []
    gain = lambda t: sum(1 for l in {s["label"] for s in t["steps"]} if need.get(l, 0) > 0)
    while any(need.values()):
        best = max((t for t in sampled if t not in kept), key=gain, default=None)
        if best is None or not gain(best):
            raise SystemExit(f"the samples cover too few of {sorted(l for l, n in need.items() if n)}; "
                             "raise samples or max_steps")
        kept.append(best)
        for l in {s["label"] for s in best["steps"]}:
            if need.get(l, 0) > 0:
                need[l] -= 1
    return {"traces": sorted(kept, key=sampled.index)}


# -- sequences: TLA+ ----------------------------------------------------------

QUOTED = r'"((?:[^"\\]|\\.)*)"'
NODE = re.compile(r'^(-?\d+) \[label=' + QUOTED + r'(.*)$', re.M)
EDGE = re.compile(r'^(-?\d+) -> (-?\d+) \[label=' + QUOTED, re.M)


def tla_value(text):
    text = text.strip()
    if text in ("TRUE", "FALSE"):
        return text == "TRUE"
    if text.startswith("{"):
        return sorted(json.loads(f"[{text[1:-1]}]"), key=json.dumps)
    return json.loads(text)


def tla_state(label):
    lines = label.replace('\\"', '"').split("\\n")
    return {k.strip(): tla_value(v) for k, v in (l.lstrip("/\\ ").split(" = ", 1) for l in lines)}


def tla_action(label):
    name, _, rest = label.replace('\\"', '"').partition("(")
    return name, json.loads(f"[{rest[:-1]}]") if rest else []



def chat_action_label(label, before, after):
    """Recover TLC 1.7.4's omitted operator arguments for OperationsChat only.

    Expand/Collapse identify their unique place by the set delta; Ask identifies
    it by the resulting chatAt, even on a self-loop. Check the guard and all
    post-state fields for the non-bug configuration. Never guess an argument
    for an unknown action or silently accept a contradictory explicit label.
    This is a finite graph decoder, not a general TLA+ translation.
    """
    action, args = tla_action(label)
    exp, new_exp = set(before["expanded"]), set(after["expanded"])
    at, snap = before["chatAt"], before["snapshot"]
    expected = []
    if action in ("Expand", "Collapse", "Ask"):
        candidates = (new_exp - exp if action == "Expand" else
                      exp - new_exp if action == "Collapse" else {after["chatAt"]})
        if len(candidates) != 1 or not snap:
            raise ValueError(f"invalid or ambiguous OperationsChat {action} edge")
        place = next(iter(candidates))
        if place in ("none", "tile", "detached") or not isinstance(place, str):
            raise ValueError(f"invalid OperationsChat place: {place!r}")
        expected = [place]
        if action == "Expand":
            if place in exp:
                raise ValueError("Expand guard false")
            exp.add(place)
        elif action == "Collapse":
            if place not in exp:
                raise ValueError("Collapse guard false")
            exp.remove(place)
            if at == place:
                at = "none"
        else:
            if place not in exp:
                raise ValueError("Ask guard false")
            at = place
    elif action == "Dock":
        if before["parent"] in ("none", "tile", "detached"):
            raise ValueError("Dock guard false")
        at = "none"
    elif action in ("RefreshWith", "RefreshWithout"):
        snap = action == "RefreshWith"
    else:
        raise ValueError(f"unknown OperationsChat action: {action!r}")
    if (args and args != expected) or ("(" in label and args != expected):
        raise ValueError(f"contradictory OperationsChat action arguments: {label!r}")
    slots = [at] if snap and at in exp else []
    target = {"chatAt": at, "expanded": sorted(exp), "snapshot": snap,
              "slots": slots, "parent": at if slots else "tile", "lost": before["lost"]}
    if after != target:
        raise ValueError(f"OperationsChat edge does not satisfy {action}: {label!r}")
    return action + ("(" + json.dumps(expected[0]) + ")" if expected else "")


def jar():
    home = Path.home() / ".cache/tla"
    path = home / f"tla2tools-{TLA['version']}-{TLA['sha256']}.jar"
    if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == TLA["sha256"]:
        return path
    home.mkdir(parents=True, exist_ok=True)
    url = f"https://github.com/tlaplus/tlaplus/releases/download/{TLA['version']}/tla2tools.jar"
    with urllib.request.urlopen(url, timeout=120) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != TLA["sha256"]:
        raise SystemExit("tla2tools.jar checksum mismatch")
    # Publish only verified bytes, atomically, including under concurrent CI calls.
    with tempfile.NamedTemporaryFile(dir=home, delete=False) as tmp:
        staged = Path(tmp.name)
        try:
            tmp.write(data)
            tmp.flush()
        except BaseException:
            staged.unlink(missing_ok=True)
            raise
    try:
        staged.replace(path)
    finally:
        staged.unlink(missing_ok=True)
    return path


def tla_graph(e, root=ROOT):
    m = e["model"]
    spec, cfg = root / m["file"], root / m["config"]
    with tempfile.TemporaryDirectory() as meta:
        # TLC v1.7.4 generates trace-exploration specs only on opt-in;
        # it does not recognize the newer -noGenerateSpecTE switch.
        try:
            subprocess.run(["java", "-cp", str(jar()), "tlc2.TLC", "-workers", "1",
                            "-metadir", meta, "-dump", "dot,actionlabels", f"{meta}/graph",
                            "-config", cfg.name, spec.name], cwd=spec.parent, check=True,
                           capture_output=True, text=True)
        except subprocess.CalledProcessError as exc:
            print(exc.stdout or "", file=sys.stderr)
            print(exc.stderr or "", file=sys.stderr)
            raise
        dot = Path(meta, "graph.dot").read_text()
    nodes, init = {}, None
    for n, label, rest in NODE.findall(dot):
        nodes[n] = tla_state(label)
        if "style = filled" in rest:
            init = n
    raw_edges = EDGE.findall(dot)
    if (m["file"] == "formal/tla/OperationsChat.tla" and
            m["config"] == "formal/tla/OperationsChat.cfg"):
        raw_edges = [(a, b, chat_action_label(l, nodes[a], nodes[b]))
                     for a, b, l in raw_edges]
    edges = sorted(set(raw_edges),
                   key=lambda x: (json.dumps(nodes[x[0]], sort_keys=True), x[2], json.dumps(nodes[x[1]], sort_keys=True)))
    return nodes, edges, init


def cover_edges(nodes, edges, init, max_steps):
    """Paths from `init` that together take every edge, each at most max_steps long."""
    out = {}
    for x in edges:
        out.setdefault(x[0], []).append(x)
    todo, paths = set(edges), []
    while todo:
        path, at = [], init
        while todo and len(path) < max_steps:
            seen, queue, found = {at}, deque([(at, [])]), None
            while queue and found is None:
                node, route = queue.popleft()
                for x in out.get(node, []):
                    if x in todo:
                        found = route + [x]
                        break
                    if x[1] not in seen:
                        seen.add(x[1])
                        queue.append((x[1], route + [x]))
            if found is None or (path and len(path) + len(found) > max_steps):
                break
            for x in found:
                todo.discard(x)
                action, args = tla_action(x[2])
                path.append({"action": action, "args": args, "state": nodes[x[1]]})
            at = found[-1][1]
        if not path:
            raise SystemExit("an edge is unreachable from the initial state within max_steps")
        paths.append(path)
    return paths


def tla_paths(e, root=ROOT):
    nodes, edges, init = tla_graph(e, root)
    return {"states": len(nodes), "edges": len(edges), "init": nodes[init],
            "paths": cover_edges(nodes, edges, init, e["sequences"]["max_steps"])}


def sequences(link_id, e, root=ROOT):
    body = quint_traces(e, root) if e["kind"] == "quint" else tla_paths(e, root)
    doc = {"link": link_id, "model": e["model"], "generator": "formal/link/link.py",
           "parameters": {k: v for k, v in e["sequences"].items() if k != "file"}, **body}
    return json.dumps(doc, indent=1, sort_keys=True) + "\n"


# -- mutants ------------------------------------------------------------------

def replay_command(e):
    rel = e["replay"]["test"].removeprefix(f"apps/{e['app']}/")
    return ["mix", "test", rel, *(["--include", "browser"] if e["replay"].get("browser") else [])]


def run_replay(e, root):
    run = subprocess.run(replay_command(e), cwd=root / "apps" / e["app"], capture_output=True, text=True)
    out = run.stdout + run.stderr
    if "== Compilation error" in out or "CompileError" in out:
        return "error", out
    return ("pass" if run.returncode == 0 else "fail"), out


def mutants(link_id, e, root=ROOT):
    """`e` with another replay test (--test) asks whether that test catches them too."""
    status, out = run_replay(e, root)
    if status != "pass":
        raise SystemExit(f"{link_id}: the unmutated replay must pass:\n{out[-3000:]}")
    print(f"ok: {link_id}: unmutated replay passes")
    survivors = 0
    for m in e["mutants"]:
        path = root / m["file"]
        original = path.read_text(encoding="utf-8")
        if original.count(m["anchor"]) != 1:
            raise SystemExit(f"mutant {m['id']}: anchor occurs {original.count(m['anchor'])} times")
        try:
            path.write_text(original.replace(m["anchor"], m["replacement"]), encoding="utf-8")
            status, out = run_replay(e, root)
        finally:
            path.write_text(original, encoding="utf-8")
        if status == "error":
            raise SystemExit(f"mutant {m['id']} does not compile:\n{out[-2000:]}")
        survivors += status != "fail"
        print(f"{'ok' if status == 'fail' else 'SURVIVED'}: mutant {m['id']} ({m['meaning']})")
    run_replay(e, root)  # rebuild the restored code
    return survivors


# -- Lean ---------------------------------------------------------------------

def agree(link_id, e, root=ROOT):
    """Builds the twin, checks its theorems exist and stay within the allowed axioms,
    then replays the committed sequences through it. Needs `lake` on PATH."""
    lean = e["lean"]
    cwd = root / LEAN
    subprocess.run(["lake", "build", lean["module"]], cwd=cwd, check=True, capture_output=True)
    names = [lean["theorem"], *lean["witnesses"], *lean["controls"]]
    with tempfile.NamedTemporaryFile("w", suffix=".lean", delete=False) as f:
        f.write(f"import {lean['module']}\n" + "".join(f"#print axioms {n}\n" for n in names))
    out = subprocess.run(["lake", "env", "lean", f.name], cwd=cwd, capture_output=True, text=True)
    Path(f.name).unlink()
    if out.returncode:
        raise SystemExit(f"{link_id}: {out.stdout}{out.stderr}")
    for name in names:
        m = re.search(rf"'{re.escape(name)}' depends on axioms: \[([^\]]*)\]", out.stdout)
        used = {a.strip() for a in m.group(1).split(",")} if m else set()
        if m is None and f"'{name}' does not depend on any axioms" not in out.stdout:
            raise SystemExit(f"{link_id}: no axiom report for {name}")
        if used - AXIOMS:
            raise SystemExit(f"{link_id}: {name} uses axioms {sorted(used - AXIOMS)}")
    print(f"ok: {link_id}: {len(names)} theorems of {lean['module']} within {', '.join(sorted(AXIOMS))}")
    run = subprocess.run(["lake", "env", "lean", "--run", str(root / lean["agreement"]),
                          str(root / e["sequences"]["file"])], cwd=cwd, capture_output=True, text=True)
    print((run.stdout + run.stderr).strip())
    return run.returncode


# -- scaffold -----------------------------------------------------------------

def scaffold(app, name, tla, root=ROOT):
    """Writes a module's induction skeleton and its manifest entry at stage I0."""
    if not re.fullmatch(r"[a-z][a-z0-9_]*", app) or not re.fullmatch(r"[a-z][a-z0-9_]*", name):
        raise SystemExit("app and name are lower_snake_case")
    link_id, today = f"{app}.{name}", date.today().isoformat()
    camel = "".join(w.capitalize() for w in name.split("_"))
    module = "".join(w.capitalize() for w in app.split("_"))
    lean_module, lean_agree = f"BizKit{module}{camel}", f"{module}{camel}Agreement"
    values = {"APP": app, "NAME": name, "ID": link_id, "DATE": today, "CAMEL": camel, "MODULE": module,
              "LEANMOD": lean_module, "LEANAGREE": lean_agree}
    files = {
        f"docs/architecture/{today}-{name.replace('_', '-')}.md": "decision.md",
        f"formal/quint/obligations/{app}_{name}.qnt": "obligation.qnt",
        f"apps/{app}/test/{app}/formal/{name}_replay_test.exs": "replay_test.exs",
        f"{LEAN}/{lean_module}.lean": "Twin.lean",
        f"formal/link/lean/{lean_agree}.lean": "Agreement.lean",
    }
    if tla:
        files[f"formal/tla/{camel}.tla"] = "Model.tla"
        files[f"formal/tla/{camel}.cfg"] = "Model.cfg"
        files[f"apps/{app}/test/browser/{name}.adapter.cjs"] = "adapter.cjs"
    written = []
    for rel, template in files.items():
        target = root / rel
        if target.exists():
            raise SystemExit(f"{rel} exists; the scaffold never overwrites")
        text = (TEMPLATES / template).read_text(encoding="utf-8")
        for k, v in values.items():
            text = text.replace(f"{{{{{k}}}}}", v)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
        written.append(rel)
    lakefile = root / LEAN / "lakefile.toml"
    lake = lakefile.read_text(encoding="utf-8")
    targets = re.search(r"defaultTargets\s*=\s*\[", lake)
    if not targets:
        raise SystemExit(f"{LEAN}/lakefile.toml has no defaultTargets")
    lake = lake[:targets.end()] + f'"{lean_module}", ' + lake[targets.end():]
    lakefile.write_text(lake.rstrip() + f'\n\n[[lean_lib]]\nname = "{lean_module}"\n', encoding="utf-8")
    doc = load(root)
    if link_id in doc["links"]:
        raise SystemExit(f"{link_id} is already in {MANIFEST}")
    doc["links"][link_id] = {
        "app": app, "stage": "I0", "kind": "quint",
        "decision": next(r for r in files if r.startswith("docs/")),
        "contract_tests": [],
        "model": {"file": f"formal/quint/obligations/{app}_{name}.qnt", "main": f"{app}_{name}",
                  "invariant": "obligation"},
        "sequences": {"file": f"apps/{app}/test/fixtures/formal/{name}.sequences.json", "seed": "1",
                      "samples": 1000, "max_steps": 12, "cover": 3,
                      # The template model's; replace with your model's labels and action arguments.
                      "labels": ["act", "refused"], "actions": {"act": ["x"]}},
        "replay": {"test": f"apps/{app}/test/{app}/formal/{name}_replay_test.exs", "browser": False},
        "mutants": [],
        "lean": {"module": lean_module, "theorem": f"{lean_module}.reachable_obligation",
                 "witnesses": [f"{lean_module}.Instances.witness_reachable"],
                 "controls": [f"{lean_module}.Instances.control_violates"],
                 "agreement": f"formal/link/lean/{lean_agree}.lean"},
    }
    if tla:
        doc["links"][f"{link_id}_ui"] = {
            "app": app, "stage": "I0", "kind": "tla",
            "decision": doc["links"][link_id]["decision"],
            "contract_tests": [],
            "model": {"file": f"formal/tla/{camel}.tla", "config": f"formal/tla/{camel}.cfg",
                      "check": "formal/tla/check.sh"},
            "sequences": {"file": f"apps/{app}/test/fixtures/formal/{name}_ui.sequences.json", "max_steps": 24},
            "replay": {"test": f"apps/{app}/test/{app}/formal/{name}_ui_replay_test.exs", "browser": True},
            "mutants": [],
        }
    write(doc, root)
    return written + [f"{LEAN}/lakefile.toml", MANIFEST]


def write(doc, root=ROOT):
    doc["links"] = dict(sorted(doc["links"].items()))
    (root / MANIFEST).write_text(json.dumps(doc, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


# -- main ---------------------------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check"); c.add_argument("--fresh", action="store_true")
    g = sub.add_parser("generate"); g.add_argument("id")
    mu = sub.add_parser("mutants"); mu.add_argument("id")
    mu.add_argument("--test", help="a test of the app to run in place of the replay")
    ag = sub.add_parser("agree"); ag.add_argument("id", nargs="?")
    sub.add_parser("plan")
    sub.add_parser("jar")
    n = sub.add_parser("new"); n.add_argument("--app", required=True); n.add_argument("--name", required=True)
    n.add_argument("--tla", action="store_true"); n.add_argument("--root", type=Path, default=ROOT)
    a = ap.parse_args(argv)

    if a.cmd == "new":
        for rel in scaffold(a.app, a.name, a.tla, a.root):
            print(f"wrote {rel}")
        print("next: formal/link/README.md, stage I0 → I1")
        return 0
    if a.cmd == "jar":
        print(jar())
        return 0
    doc = load()
    if doc.get("schema") != SCHEMA:
        raise SystemExit(f"{MANIFEST}: schema must be {SCHEMA}")
    if a.cmd == "check":
        problems = [p for i, e in sorted(doc["links"].items()) for p in gates(i, e)] + harness_problems(doc)
        for i, e in sorted(doc["links"].items()):
            if a.fresh and stage_index(e) >= 3:
                f = ROOT / e["sequences"]["file"]
                if f.read_text(encoding="utf-8") != sequences(i, e):
                    problems.append(f"{i}: {e['sequences']['file']} is stale (link.py generate {i})")
        for p in problems:
            print(f"ERROR: {p}")
        if not problems:
            print(f"ok: {len(doc['links'])} links at their stages" + (", sequences fresh" if a.fresh else ""))
        return 1 if problems else 0
    if a.cmd == "plan":
        for i, e in sorted(doc["links"].items()):
            if stage_index(e) >= 3:
                print(f"{i}\tcd apps/{e['app']} && {' '.join(replay_command(e))}")
            if stage_index(e) >= 4:
                print(f"{i}\tpython3 -I formal/link/link.py mutants {i}")
            if stage_index(e) >= 6:
                print(f"{i}\tpython3 -I formal/link/link.py agree {i}")
        return 0
    if a.cmd == "agree" and a.id is None:
        failed = [i for i, e in sorted(doc["links"].items()) if stage_index(e) >= 6 and agree(i, e)]
        return 1 if failed else 0
    e = doc["links"].get(a.id) or sys.exit(f"no link {a.id} in {MANIFEST}")
    if a.cmd == "generate":
        out = ROOT / e["sequences"]["file"]
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(sequences(a.id, e), encoding="utf-8")
        print(f"wrote {e['sequences']['file']}")
        return 0
    if a.cmd == "mutants":
        if a.test:
            e = {**e, "replay": {"test": a.test, "browser": False}}
        return 1 if mutants(a.id, e) else 0
    if a.cmd == "agree":
        return 1 if agree(a.id, e) else 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
