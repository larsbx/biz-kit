# Relay: dispatch microsite spike (POC)

A one-page site sits in front of a pipeline of dispatch agents for a
coast-to-coast managed service: roadside assistance, towing, plumbing, electrical,
HVAC, locksmith and handyman work. The customer describes the problem in plain
words. The agents triage it, screen it for safety, quote it, match a licensed
partner, offer the job down a ranked list, and play out the field timeline.
The customer watches each decision in an **agent trace**.

It runs on Python 3.11+ with the standard library only. The `anthropic` SDK is
optional and is only needed for Claude triage.

```sh
python3 -m relay                        # http://localhost:8080   (ops board: /ops)
python3 -m relay --minute 0.2 --log events.jsonl   # faster clock, persisted log
pip install anthropic && python3 -m relay --claude # Claude triage (ant auth login, or set ANTHROPIC_API_KEY)
python3 -m unittest discover -s tests -t .
```

## Shape

```
POST /api/requests {text, zip}
  └─ plan(job, text, zip, now)  — pure; returns the job's whole event history
       intake ─► triage ─► safety ─► locate ─► quote ─► match ─► dispatch ─► field
  └─ Ledger.append(events)      — append-only, optional JSONL mirror
GET /api/jobs/<id>  = fold(job, events | at ≤ now)
```

| Module | Role |
| --- | --- |
| `relay/catalog.py` | Declarative data: trades and the rate card, urgency cues, safety rules, 20 coverage metros |
| `relay/geo.py` | ZIP3 → metro → point, plus haversine distance |
| `relay/network.py` | A synthetic partner roster: 3 per trade per metro, 420 in all, derived from a hash so it is the same every run |
| `relay/agents.py` | `triage_rules`, `safety_screen`, `guarded`, `quote`, `match`, `plan`. All are pure functions |
| `relay/llm.py` | Optional Claude classifier using structured JSON output, with server-side refusal fallback. Any failure falls back to the rules |
| `relay/ledger.py` | `Event`, the `Ledger` store, and `fold`, which projects a job's state from its events |
| `relay/server.py` | A stdlib HTTP server for the microsite and JSON API |
| `static/index.html` | The microsite (intake, live tracker, agent trace) and the ops board |

### Design invariants (pinned by tests)

- **The safety floor is never lowered.** `guarded(classify)` runs the
  deterministic screen over whatever classifier ran, Claude included. Gas,
  CO, fire, injury or a downed line ⇒ `safety_hold`, and nothing is dispatched.
- **Licensed trades go only to partners licensed in the job's state.** Each
  exclusion is recorded with its reason.
- **Plans are deterministic:** the same `(job, text, zip, now)` gives the same events.
- **State is a fold:** there are no mutable job rows. Future-dated field events
  (`en_route`, `on_site`, `completed`) show up as the clock passes them.
- **Dispatch always ends in an outcome:** either `assigned` → … → `completed`,
  or `escalated` to a human dispatcher (at most 3 offers), `out_of_coverage`, or `safety_hold`.

## POC → product: what's faked and what replaces it

| Faked here | Production |
| --- | --- |
| Partner roster, acceptance and ETA | Vetted partner onboarding (licence and insurance verification), live offers by SMS or app, real GPS ETAs |
| ZIP3 → metro centroid | Geocoding, service polygons, rural coverage by radius |
| Keyword triage | Claude triage as the default, with rules as the offline fallback; photo intake |
| Rate card | Per-metro pricing, partner rate cards, a towing mileage quote from the route |
| No payments or identity | Card pre-authorisation at dispatch, customer verification, B2B accounts (fleets, property managers, insurers) |
| In-memory log and JSONL | The biz-kit signed ledger (`coop_substrate`); the dispatch domain in `apps/dispatch` / `dispatch_core` |
| Customer-only flow | Partner app, human dispatcher console for escalations, SLA and quality monitoring |

All partners, prices and coverage are synthetic. No request is sent to a real provider.
