"""Replay synthetic provenance tutoring against Halaqa intake and BizKit waits."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys

SOURCE = "7a1acb164965ffecdb7e98af7b935346e4c889ea"
TUTOR = "e4b8919e039d193315c727abdb848eeec691b285"
HALAQA = "5498a986cefc56b2dba5d6d0a89fdd07da54591a"
PILOT = Path("curriculum/islamic-studies/grade-6-transmission-provenance-pilot")
STANDARD = "halaqa.objective-intake/0.1"
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[4]


def check(test, message):
    if not test:
        raise AssertionError(message)


def run(args, **kwargs):
    return subprocess.run(
        args, text=True, check=True, stdout=subprocess.PIPE, timeout=45, **kwargs
    ).stdout.strip()


def encode(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def write_json(path, value):
    path.write_text(encode(value), encoding="utf-8")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def pin_checkout(path, revision):
    check(run(["git", "-C", path, "rev-parse", "HEAD"]) == revision, f"source drift: {path}")


def source_items(pilot, name):
    learner = (pilot / f"{name}-learner.md").read_text(encoding="utf-8")
    teacher = (pilot / f"{name}-teacher.md").read_text(encoding="utf-8")
    prompts = re.findall(r"^\*\*([A-Z]\d+)\.\*\* (.+)$", learner, re.MULTILINE)
    keys = re.findall(r"^\| ([A-Z]\d+) \| (.+) \|$", teacher, re.MULTILINE)
    check(len(prompts) == len(keys) == len(dict(prompts)) == len(dict(keys)),
          f"duplicate or missing rows: {name}")
    check(dict(prompts).keys() == dict(keys).keys(), f"item/key mismatch: {name}")
    return dict(prompts), dict(keys)


def prepare_halaqa(halaqa, state, prompts, packet):
    profile_file = halaqa / "spec/intake/fixtures/profiles.json"
    intake = [sys.executable, "-I", halaqa / "spec/intake/intake.py"]
    school = read_json(halaqa / "spec/intake/fixtures/school-wudu.json")["documents"][0]
    check(school["id"] == "school", "expected the existing School Ops delivery scope")

    scope = {
        "circle": "school-fixture", "charter": "charter-1", "profile": "school-ops",
        "profile_revision": "1", "actor": "tutor", "action": "prepare-evidence",
        "object": "reassessment", "purpose": "learner-support", "phase": "assessment",
    }
    concern = {
        "context": "p3-scope", "affected": "learner",
        "risk": "Unknown upstream source mistaken for verified independence",
        "exposure": "action", "objectives": ["g5"], "role": "guards",
    }
    curriculum = {"id": "grade6-provenance", "revision": SOURCE, "clauses": [
        {"id": "p3-scope", "text": "Synthetic P3 reassessment fixture.",
         "kind": "context", "mapping": scope},
        {"id": "g5", "text": prompts["G5"], "kind": "objective", "mapping": {
            "context": "p3-scope", "aim": "Trace stated copying",
            "criterion": "Count known stated origins and cite the supporting paths",
        }},
        {"id": "g6", "text": prompts["G6"], "kind": "concern", "mapping": concern},
        {"id": "orchard", "text": packet, "kind": "unresolved", "mapping": {
            "question": "What evidence establishes the unknown link?",
        }},
    ]}
    docs = [school, curriculum]
    bundle = {"standard": STANDARD, "documents": [
        {**d, "clauses": [{"id": c["id"], "text": c["text"]} for c in d["clauses"]]}
        for d in docs
    ]}
    sidecar = {
        "standard": STANDARD, "source_bundle_sha256": digest(encode(bundle).encode()),
        "mappings": {c["id"]: {"kind": c["kind"], "mapping": c["mapping"]}
                     for doc in docs for c in doc["clauses"]},
    }
    bundle_path, sidecar_path = state / "sources.json", state / "annotations.json"
    write_json(bundle_path, bundle)
    write_json(sidecar_path, sidecar)
    args = [*intake, bundle_path, "--profiles", profile_file, "--annotations", sidecar_path]
    original = read_json(bundle_path)
    altered = read_json(bundle_path)
    altered["documents"][1]["clauses"][1]["text"] += " Tampered."
    write_json(bundle_path, altered)
    rejected = subprocess.run(args, text=True, capture_output=True, timeout=45)
    check(rejected.returncode == 2 and "source digest mismatch" in rejected.stderr,
          "Halaqa should refuse mismatched source and annotations")
    write_json(bundle_path, original)

    candidate = json.loads(run(args))
    check(candidate["state"] == "candidate", "intake output is only a candidate")
    rule = candidate["rules"]["send-reminder"]
    check(candidate["contexts"][rule["context"]]["phase"] == "delivery"
          and rule["deontic"] == {"plane": "authorization",
                                  "conditions": ["grant-recorded", "scheduled"],
                                  "impediments": ["withdrawal-in-force"]},
          "school delivery rule or its scope drifted")
    origins = [candidate["objectives"]["g5"]["source"], candidate["concerns"]["g6"]["source"]]
    for source in origins:
        check(source["revision"] == SOURCE
              and source["text_sha256"] == digest(prompts[source["clause"].upper()].encode()),
              "evidence clause must bind exact source text")
    queue = {r["records"][0]: r for r in candidate["review_queue"]}
    for record in ("orchard", "school-live-authority"):
        check(queue[record]["status"] == "open" and queue[record]["decision"] is None,
              f"unresolved issue was decided: {record}")
    return candidate["candidate_sha256"], origins, rule["source"], queue["orchard"]["evidence"][0]


def score_response(response, key):
    """Compare the claims separately so one correct claim cannot mask another."""
    return {claim for claim, expected in key.items() if response.get(claim) != expected}


def build_form(pilot, state):
    pairs = [source_items(pilot, family) for family in ("entry", "practice", "reference")]
    prompts = {item: value for p, _ in pairs for item, value in p.items()}
    teacher = {item: value for _, k in pairs for item, value in k.items()}
    check(len(prompts) == len(teacher) == 30, "exercise bank should expose 30 separate pairs")
    check("converge at O" in teacher["G5"] and "source is unknown" in teacher["G6"],
          "fixture requires the P3 convergence and unknown-link key")
    packets = (pilot / "packets.md").read_text(encoding="utf-8")
    orchard = packets.split("## Packet Orchard", 1)[1].split("## Packet Bridge", 1)[0].strip()
    check("O → A → B; O → C" in orchard and "D has no known upstream link" in orchard,
          "fixture requires the original stated graph")

    # Two separate exposed practice claims supply the synthetic reteaching trigger.
    practice_key = {"known_origins": 1, "unknown_source": "unknown"}
    practice_response = {"known_origins": 2, "unknown_source": "independent"}
    gaps = score_response(practice_response, practice_key)
    check(gaps == {"known_origins", "unknown_source"}
          and not score_response(practice_key, practice_key),
          "reassessment requires a diagnosed practice gap")

    # Novel graph: the first two requested copies converge, the third has a separate
    # stated origin, and identical wording still supplies no edge for the last card.
    roles = ["origin", "parent", "leaf", "sibling", "other-origin", "other-copy", "unknown"]
    labels = [f"C{i}" for i in range(1, len(roles) + 1)]
    random.Random(SOURCE + ":synthetic-p3-v1").shuffle(labels)
    names = dict(zip(roles, labels))
    original, parent, leaf, sibling, other, other_copy, unknown = labels
    graph = {original: ("catalogued", None), parent: ("stated-copy", original),
             leaf: ("stated-copy", parent), sibling: ("stated-copy", original),
             other: ("catalogued", None), other_copy: ("stated-copy", other),
             unknown: ("copy-source-unknown", None)}
    form = {
        "id": "synthetic-p3-reassessment-v1", "status": "draft",
        "cards": [{"id": card, "role": role, "stated_source": source,
                   "wording": "The archive desk opens on Wednesday."}
                  for card, (role, source) in sorted(graph.items())],
        "prompt": f"How many known stated origins do {leaf}, {sibling}, and {other_copy} "
                  f"have together? Give the three stated paths. Explain the status of "
                  f"{unknown}'s source and whether the packet establishes actual opening.",
    }
    key = {
        "known_origins": 2,
        "paths": [[original, parent, leaf], [original, sibling], [other, other_copy]],
        "unknown_source": "unknown", "actual_opening": "unestablished",
    }
    correct = {
        "known_origins": 2,
        "paths": [[names[r] for r in path] for path in (
            ("origin", "parent", "leaf"), ("origin", "sibling"), ("other-origin", "other-copy")
        )],
        "unknown_source": "unknown", "actual_opening": "unestablished",
    }
    check(not score_response(correct, key), "the fresh response must satisfy the private key")
    for claim, wrong in (("known_origins", 1), ("unknown_source", "independent"),
                         ("actual_opening", "established"),
                         ("paths", [[original, leaf], [original, sibling], [other, other_copy]])):
        check(score_response({**correct, claim: wrong}, key) == {claim},
              f"the rubric missed the synthetic misconception in {claim}")
    check(form["prompt"] not in prompts.values(), "reassessment prompt was previously exposed")
    public, private = state / "learner", state / "reviewer"
    public.mkdir()
    private.mkdir(mode=0o700)
    write_json(public / "reassessment.json", form)
    write_json(private / "key.json", key)
    form_path = public / "reassessment.json"
    rendered = form_path.read_text(encoding="utf-8")
    learner_form = json.loads(rendered)
    check(set(learner_form) == {"id", "status", "cards", "prompt"}
          and all(set(card) == {"id", "role", "stated_source", "wording"}
                  for card in learner_form["cards"])
          and all(teacher[i] not in rendered for i in ("G5", "G6", "X3", "S5", "S6"))
          and set(public.iterdir()) == {form_path},
          "learner-facing material leaked answer keys")
    return prompts, orchard, form_path


def prepare(state, school, tutor, halaqa):
    for checkout, revision in ((school, SOURCE), (tutor, TUTOR), (halaqa, HALAQA)):
        pin_checkout(checkout, revision)
    state.mkdir(mode=0o700)
    prompts, packet, form = build_form(school / PILOT, state)
    intake_hash, origins, rule_source, packet_source = prepare_halaqa(halaqa, state, prompts, packet)
    form_hash = digest(form.read_bytes())
    agent = ROOT / "apps/agent_core/lib/agent_core"
    modules = ("capabilities", "execution_port", "profiles", "preflight")
    requires = [arg for module in modules for arg in ("-r", agent / f"{module}.ex")]
    out = run(["elixir", *requires, "-r", tutor / "apps/school_ops/lib/school_ops/tutor.ex",
               HERE / "agent_contract.exs", SOURCE, form, "form-" + form_hash])
    check(out == "form-" + form_hash, "AgentCore candidate did not bind learner-form bytes")
    receipt = {
        "kind": "synthetic-formative-progress",
        "workflow_revision": SOURCE, "form_sha256": form_hash,
        "intake_candidate_sha256": intake_hash, "rule_source": rule_source,
        "documented_sources": [*origins, packet_source],
        "generated": {"origin_count": 2, "unknown_link": "unresolved", "actual_opening": "unestablished"},
        "classification": "formative_only", "mastery": "undetermined",
    }
    write_json(state / "reviewer" / "receipt.json", receipt)
    print("PASS pinned pairs (30), separate keys, generated P3 form, Halaqa intake and AgentCore")


def sql(query, **params):
    args = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"]
    for key, value in params.items():
        args.extend(["-v", f"{key}={value}"])
    return run(args, input=query)


def receipt_ref(state):
    return "evidence-" + digest((state / "reviewer" / "receipt.json").read_bytes())


def event(wait, op, input_id, correlation=None, receipt=None):
    return sql(
        "SELECT verdict, workflow_revision, resolution, progress_ref, pending_reminder "
        "FROM bizkit_wait.apply('fixture-home', 'fixture-tenant', 'fixture-run', "
        ":'wait', :'op', :'input_id', NULLIF(:'corr',''), NULLIF(:'receipt',''));",
        wait=wait, op=op, input_id=input_id, corr=correlation or "", receipt=receipt or "",
    ).split("|")


def expect(actual, expected):
    check(actual == expected, f"expected {expected!r}, received {actual!r}")


def open_wait(wait, grant, how):
    return sql(
        "SELECT bizkit_wait.open_granted_wait('fixture-home', 'fixture-tenant', 'fixture-run', "
        ":'wait', :'grant', :'revision', 'p3-correlation', 0, "
        "CASE WHEN :'how' = 'due' THEN 1 ELSE 9223372036854775807 END);",
        wait=wait, grant=grant, revision=SOURCE, how=how,
    )


def record(state):
    for filename in ("postgres.sql", "consent-grants.sql"):
        run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-f", ROOT / "deploy/execution-waits" / filename])
    sql("INSERT INTO bizkit_wait.consent_grants (home_id, tenant_id, grant_id) VALUES "
        "('fixture-home', 'fixture-tenant', 'fixture-grant'), "
        "('fixture-home', 'fixture-tenant', 'fixture-control-grant');")
    for wait, grant, how in (
        ("progress", "fixture-grant", "open"), ("pending", "fixture-grant", "due"),
        ("blocked-feedback", "fixture-grant", "open"), ("control", "fixture-control-grant", "due"),
    ):
        expect(open_wait(wait, grant, how), "opened")

    receipt = receipt_ref(state)
    expect(event("progress", "signal", "reply-1", "wrong-correlation", receipt)[0],
           "correlation_mismatch")
    with ThreadPoolExecutor(max_workers=2) as pool:
        first = pool.submit(event, "progress", "signal", "reply-1", "p3-correlation", receipt)
        second = pool.submit(event, "progress", "signal", "reply-1", "p3-correlation", receipt)
        results = [first.result(), second.result()]
    expect(sorted(row[0] for row in results), ["existing", "resolved"])
    for row in results:
        expect(row[1:], [SOURCE, "signal", receipt, "f"])
    expect(event("progress", "signal", "reply-1", "p3-correlation", "changed-receipt")[0],
           "input_conflict")
    expect(event("pending", "timeout", "pending-timeout"), ["resolved", SOURCE, "timeout", "", "t"])
    expect(event("control", "timeout", "control-timeout"), ["resolved", SOURCE, "timeout", "", "t"])
    (state / "postgres-start").write_text(sql("SELECT pg_postmaster_start_time();"), encoding="utf-8")
    print("PASS concurrent duplicate, changed receipt, wrong correlation and scheduled waits")


def replay(state):
    check(sql("SELECT pg_postmaster_start_time();")
          != (state / "postgres-start").read_text(encoding="utf-8"),
          "replay must run after a PostgreSQL restart")
    receipt = receipt_ref(state)
    expect(event("progress", "signal", "reply-1", "p3-correlation", receipt),
           ["existing", SOURCE, "signal", receipt, "f"])
    expect(event("control", "dispatch", "control-dispatch")[0], "dispatch_admitted")

    def withdraw():
        return sql("SELECT bizkit_wait.withdraw_grant("
                   "'fixture-home', 'fixture-tenant', 'fixture-grant', 'withdrawal-1');")

    expect(withdraw(), "withdrawn")
    expect(withdraw(), "existing")
    expect(open_wait("later", "fixture-grant", "open"), "grant_withdrawn")
    expect(event("pending", "dispatch", "pending-dispatch")[0], "grant_withdrawn")
    expect(event("blocked-feedback", "signal", "reply-2", "p3-correlation", receipt)[0],
           "grant_withdrawn")
    expect(event("progress", "signal", "reply-1", "p3-correlation", receipt),
           ["grant_withdrawn", "", "", "", "f"])
    expect(sql("SELECT wait_id, resolved_kind, progress_ref, dispatch_id FROM bizkit_wait.waits "
               "WHERE consent_grant_id = 'fixture-grant' ORDER BY wait_id;").splitlines(),
           ["blocked-feedback|||", "pending|timeout||", f"progress|signal|{receipt}|"])
    print("PASS PostgreSQL restart, durable progress, withdrawal, and effect suppression")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("prepare", "record", "replay"))
    parser.add_argument("state", type=Path)
    for source in ("school", "tutor", "halaqa"):
        parser.add_argument(f"--{source}", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    if args.phase == "prepare":
        if not all((args.school, args.tutor, args.halaqa)):
            parser.error("prepare requires all three source checkouts")
        prepare(args.state, args.school, args.tutor, args.halaqa)
    elif args.phase == "record":
        record(args.state)
    else:
        replay(args.state)


if __name__ == "__main__":
    main()
