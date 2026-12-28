# Synthetic Grade 6 provenance tutor acceptance

This fixture uses the fictional provenance pilot from [School Ops draft PR #90](https://github.com/larsbx/school-ops/pull/90) at `7a1acb164965ffecdb7e98af7b935346e4c889ea`. The three exposed learner sheets and three teacher keys remain separate in the source. The fixture checks all 30 pairs and reuses G5, G6 and Packet Orchard for P3. Its generated exercise introduces a second known stated origin and retains an unknown link with identical wording. It checks stated paths, uncertainty and the absence of event evidence. Its generated key lives separately in the fixture's reviewer directory.

The replay runs the SchoolOps Tutor from [draft BizKit PR #519](https://github.com/larsbx/biz-kit/pull/519) at `e4b8919e039d193315c727abdb848eeec691b285` against AgentCore on this branch. It validates the pilot refusal, a separate synthetic ready control, the full profile digest, a local execution-port double and formative evidence classification. Halaqa's Objective Intake processor at `5498a986cefc56b2dba5d6d0a89fdd07da54591a` binds the original clauses and their annotations, checks its existing delivery scope and withdrawal impediment, and keeps unresolved review entries open.

The database exercise calls BizKit's checked-in wait and scoped grant entry points. It races identical feedback, rejects a changed receipt and a wrong correlation, restarts PostgreSQL with the same database, and replays with fresh clients. Its withdrawal cases cover a pending reminder, fresh feedback, a retry of already accepted feedback and a new wait. A separate grant provides the positive dispatch-admission control. The database keeps the opaque reference to the committed formative receipt. The fixture keeps the synthetic receipt bytes in its run directory and checks the reference again on replay.

The workflow provisions a disposable PostgreSQL 16 database and runs the three phases of `replay.py`. For a local replay, use an empty disposable database configured through the standard `PG*` client variables, Python 3.11 or newer, Elixir 1.19 and the three pinned Git checkouts.

```sh
python3 -I replay.py prepare /tmp/synthetic-provenance-state \
  --school /path/to/pinned/school-ops --tutor /path/to/pinned/biz-kit-519 \
  --halaqa /path/to/pinned/halaqa.io
python3 -I replay.py record /tmp/synthetic-provenance-state
# Restart the disposable PostgreSQL server while preserving its data directory.
python3 -I replay.py replay /tmp/synthetic-provenance-state
```

The simulated authority, feedback and adapter are local to the fixture. Evidence stays draft and formative with mastery undetermined. Verification covers candidate formation, receipt linkage and database admission. Real delivery, signed-ledger admission, authenticated guardian and learner consent, backend recovery and educational approval are outside this synthetic exercise.
