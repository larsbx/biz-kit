# Relay: dispatch microsites spike (POC)

A coast-to-coast managed service for roadside assistance, towing, plumbing,
electrical, HVAC, locksmith and handyman work. Each trade is broken down into
the specific problems it fixes, and **every service is its own microsite**:
**156 services across 7 trades**, listed in [CATALOG.md](CATALOG.md). A hub
page links them all and takes free-text requests.

On any site, the customer describes the problem in plain words. A pipeline of
dispatch agents triages it, screens it for safety, quotes it, matches a
licensed partner, offers the job down a ranked list, and plays out the field
timeline. The customer watches each decision in an **agent trace**.

It runs on Python 3.11+ with the standard library only. The `anthropic` SDK is
optional and is only needed for Claude triage.

```sh
python3 -m relay                        # hub http://localhost:8080 · sites /s/<slug> · ops /ops
python3 -m relay build dist --api https://api.example.com                         # static export, sibling dirs
python3 -m relay build dist --api https://api.example.com --domain example.com    # one subdomain per service + sitemap
python3 -m relay catalog                # regenerate CATALOG.md after editing the service table
python3 -m relay --minute 0.2 --log events.jsonl   # faster clock, persisted log
pip install anthropic && python3 -m relay --claude # Claude triage (ant auth login, or set ANTHROPIC_API_KEY)
python3 -m unittest discover -s tests -t .
```

## One site per service

| | |
| --- | --- |
| Source of truth | `TABLE` in `relay/services.py`: one row per service (`name \| hours or $flat \| urgency \| blurb \| cues`). The slug, site, triage cues, list price and catalog entry are all derived from that row |
| Template | `templates/service.html` (plus the shared `base.html`, `_intake.html` and `_track.html`); `relay/sites.py` renders it |
| Each site has | An H1 and blurb, a list-price band, licensing and 24/7 ticks, an intake form pinned to the service, the live tracker, the trade's safety notes, an FAQ, related services in the trade, and schema.org `Service` JSON-LD |
| Served | `/s/<slug>`, or `Host: <slug>.<any-domain>` (subdomain routing) |
| Exported | `build` writes `dist/<slug>/{index.html,site.css,app.js}`. Each directory deploys on its own; `sites.json` lists them, and with `--domain` a `sitemap.xml` too |
| Pinning | A site sends `service=<slug>`. The service is fixed, but triage still sets the urgency and the safety screen still runs. If the text clearly describes another service, the trace notes it (`suggested`) |

Adding a service is one row in the table. The tests then check that it
triages to itself from its own name, that its copy can't trip the safety
stop, that it quotes a valid band and renders completely, and that
`CATALOG.md` is up to date.

## Shape

```
POST /api/requests {text, zip, service?}
  └─ plan(job, text, zip, now)  — pure; returns the job's whole event history
       intake ─► triage ─► safety ─► locate ─► quote ─► match ─► dispatch ─► field
  └─ Ledger.append(events)      — append-only, optional JSONL mirror
GET /api/jobs/<id>  = fold(job, events | at ≤ now)
```

| Module | Role |
| --- | --- |
| `relay/services.py` | The service catalog (156 rows) |
| `relay/catalog.py` | Declarative data: the per-trade rate card, urgency cues, safety rules (tagged by trade), 20 coverage metros |
| `relay/geo.py` | ZIP3 → metro → point, plus haversine distance |
| `relay/network.py` | A synthetic partner roster: 3 per trade per metro, 420 in all, derived from a hash so it is the same every run |
| `relay/agents.py` | `triage_rules` (text → service), `safety_screen`, `guarded`, `pin`, `quote`, `list_price`, `match`, `plan`. All are pure functions |
| `relay/sites.py` | Renders the hub, service and ops pages; `build` for static export; `catalog_markdown` |
| `relay/llm.py` | Optional Claude classifier using structured JSON output, with server-side refusal fallback. Any failure falls back to the rules |
| `relay/ledger.py` | `Event`, the `Ledger` store, and `fold`, which projects a job's state from its events |
| `relay/server.py` | A stdlib HTTP server for every page and the JSON API (with CORS for exported sites) |
| `templates/`, `static/` | The page templates; the shared `site.css` and `app.js` |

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
| Keyword triage over the service cues | Claude triage over the same catalog as the default, with rules as the offline fallback; photo intake |
| One template, generic FAQ | Per-service copy and photos, local landing pages (service × metro), reviews |
| Rate card | Per-metro pricing, partner rate cards, a towing mileage quote from the route |
| No payments or identity | Card pre-authorisation at dispatch, customer verification, B2B accounts (fleets, property managers, insurers) |
| In-memory log and JSONL | The biz-kit signed ledger (`coop_substrate`); the dispatch domain in `apps/dispatch` / `dispatch_core` |
| Customer-only flow | Partner app, human dispatcher console for escalations, SLA and quality monitoring |

All partners, prices and coverage are synthetic. No request is sent to a real provider.

## Isolated presentation regression

The checked-in preview uses fictional states and disables network connections and
form submission through its CSP. Build it with
`python preview/build.py /tmp/dispatch-preview`. Serve only the output directory
on loopback to compare the two themes, not the Relay runtime.

The presentation workflow runs the full Dispatch unittest suite (including both
catalog export layouts), canonical resource synchronization and component tests,
then `python tests/browser_tracking.py` after installing Playwright and Chromium.
The browser test verifies native theme switching, DOM identity, focus, unchanged
projection refresh, operational status text and contrast, responsive widths and
absence of API requests. This is targeted accessibility validation, not a full
accessibility certification.

## Motivated tracker presentation

The hub, service pages and isolated preview now share the same tracker fragment.
The request status is primary, readouts are passive, and decision evidence is
available in a native disclosure. Missing values have explicit labels; an
unverified last-known snapshot is distinguished from an available current
projection. A failed tracking refresh retries only the existing read-only GET
for the current job; definite refusal or missing record stops reads and hides the previous projection. Intake and operational authorities are unchanged.

The preview has a nine-outcome fictional scenario roller with native vertical
touch scrolling/momentum, 46px detents, keyboard, click and mouse-wheel
selection, and optional click/haptic feedback on trusted user interaction.
It retains its no-connection, no-form-submission CSP. The roller is a preview
fixture selector, never a real dispatch command. The shared tracker puts
status and arrival first in both themes. The canonical component resources remain byte-identical
across all consumers.

### Papa test deployment boundary

For pre-operational testing, deploy only the built static preview to a dedicated
loopback-only location under the existing authenticated host administration.
This is not the separately installed `truck-dispatch.service` and does not
start Relay, activate a provider, access a database, change a proxy, or publish
a network port. Build from the exact approved revision using
`python preview/build.py /path/to/isolated-output`; record the source SHA and
file hashes, and verify the served bytes and read-only health. An actual
production Dispatch integration requires its separate authority and release gates.

### Isolated street-map tracker

The phone-test preview shows real public OSM street geography with a
fictional connected-road example and eight discrete recorded-point demo
samples. MapLibre GL JS (5.10.0, CSP worker) and Leaflet (1.9.4, no-WebGL
fallback) load locally under the preview's no-connection/no-form CSP.
Everything needed for the build is checked in under `preview/map-assets`;
the manifest pins decompressed bytes and the vendor licenses are retained.
`preview/map-provenance.json` pins the public data source, ODbL attribution,
and package integrity. `python preview/build-map-data.py INPUT.osm OUTPUT.js`
reproduces the geography derivation when supplied the recorded source bytes.
The source XML includes contributor metadata and is **not** shipped.
The derived sample dataset is available under ODbL 1.0.

```sh
python preview/build.py /tmp/dispatch-preview
python -m unittest discover -s tests
python tests/browser_tracking.py
MAP_ENGINE=MapLibre python tests/map-browser.py
MAP_ENGINE=Leaflet python tests/map-browser.py
```

Use the pinned Playwright installation from the presentation workflow.
The map and replay remain fixture-only. The actual microsite has the same
compact appearance toggle and history disclosure, but no synthetic
provider coordinates, map or demo-derived ETA. Production customer
tracking must be integrated through the existing scoped location
projection and authorized provider configuration; this change does not
activate or deploy any production service.
