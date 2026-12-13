# Motivated interfaces — Dispatch tracker

Scope: the tracker shared by actual experimental hub/service microsites and the fictional read-only pre-Papa preview. Port of the owner-tested Site revision, reconciled against Biz-kit main 1737cd33a52408e4b019663455de443059d8e945. No server-side authority, ledger, pricing, matching, safety screen, or dispatch command is changed.

| User task | Element | Reason and change | Verification |
|---|---|---|---|
| Orient | Preview header and boundary | One workspace name and visible fictional-data disclosure; remove dead self-link and redundant promotion. Actual microsite links to real catalog remain. | Prior staged visual review; shared markup regression. |
| Select test case | Accessible scenario roller | Six domain outcomes and three availability cases; native touch scrolling, keyboard operation and explicit selected state. No selection is an authority change. | Chromium, both themes, nine cases at four widths. |
| Verify a request | Status and record identity | Keep canonical status and original DOM anchors; suppress unlabelled progress strip from view. | Chromium node identity on switch and unchanged refresh. |
| Decide | Service, quote, provider, arrival | Keep passive readouts; remove repeated card borders and label absent values. Zero ETA remains a measured zero. | Chromium normal/hold/pending/unavailable and mock exported hub zero-ETA test. |
| Understand safety | Current safety state plus notice body | Remove only the repeated safety-hold heading; retain safety advice titles and all notes. | Hold fixture, canonical rendering and Python safety suite. |
| Know validity | Data availability and last known | Explicit empty/unavailable, last recorded event timestamp, stale status and ETA; clear misleading countdown. | Fictional matrix and served-exported hub with intercepted fictional failure/recovery GETs. |
| Recover | Existing tracking refresh | Retry only the read-only projection for current generation; no automated intake. Late response cannot update a replaced record; explicit refusal or absent record clears the previous projection and stops polling. | Mock browser POST, GET failure, GET recovery; late old-record response and definitive refusal with no retry. |
| Inspect evidence | Native history disclosure | Collapse by default, keep ordered trace and open state across theme changes; retain necessary workflow/safety explanation as a separate disclosure on catalog pages. | Chromium disclosure and semantic markup tests. |
| Choose theme | Existing canonical control | Appearance only, no record or control remount; resource parity. | Eight Node tests, sync checker, browser keyboard and persistence. |

## Verification

Local: 40 Python tests including all catalog exports and shared fragment; eight Node component/presentation tests; canonical synchronization; Chromium test covering 72 scenario/theme/width combinations plus mock real-page tracking recovery and refusal/late-response controls. The earlier private staging visual audit inspected both themes at desktop and narrow widths. No physical touch device or screen-reader audio test; no live provider or production authorization test. The hosted CI gate remains required. Papa deployment is a separate release action, not established by these tests.


## Pre-Papa phone-test refinement

Source: the owner-private test Site's exact source revision
`9cc2a18fa77021db08ae334a81bcd7a1cd3b6de2`, built over Biz-kit
`27efdd033870159ca4d22259c04712986842ddd6`. The source receipt's Git blob
hashes and staging-only SHA-256 hashes were checked before copying the three
preview files and the shared tracker fragment. Canonical static application
and shared library files are unchanged from that pinned branch.

| User task | Behavior | Motivation and evidence |
|---|---|---|
| Swipe to choose | Native vertical pan and momentum, proximity snap, settle on one detent | A custom touch drag barely moved on the owner's phone. Native scrolling then moved; the owner asked for a tiny increase in travel. 46px pitch instead of 44px, no intercepted finger movement or changed browser friction. The hosted regression exercises genuine Chromium CDP touch input and committed selection in both themes. |
| Locate selection | One sharp centered option, 0.45px adjacent blur, aligned detent guide | Shows the physical selection; higher-contrast preference disables blur. Keyboard, click, drag and wheel regression covers selection, focus and snapping. |
| Sense a change | Short quiet click and optional 8ms vibration on trusted interaction | Feedback follows actual detent transitions; browser support, hardware availability and user-activation policy govern feedback. No synthetic event should enable audio/haptics. No feedback is required for selection. |
| Check status and arrival first | Reorder the shared tracker status and arrival; compact preview header and passive readouts | Keep the primary decision visible, including in the narrow layout. Preserve tracker DOM IDs and native history disclosure. |
| Preserve evidence and boundaries | Keep all nine outcomes, explicit unavailable/last-known states, and isolated CSP | 72 staging fixture/theme/width combinations passed including alignment, identity and non-intercepted modeled pan. The existing exported-hub regression remains intact (only fictional intercepted responses); no live requests, provider activation or server deployment. |

Local after port: 40 Dispatch Python tests, eight Node tests, canonical sync
check and source receipt passed. The exact staged layout previously passed the
72-case browser matrix. The newly extended hosted Chromium test must pass
before merging; local Chromium binary is unavailable in the current runner.
Physical-device motor feel, actual audio and vibration, and screen-reader
hardware behavior are not asserted by the automation.

## Compact controls and local map preview

Ported owner-private site source revision
`3a8fe0f24326c4e8401ca55372234ea2c8de8fa0` (receipt verified). The
36px switch has a 48×44px button target and retains the canonical
presentation-only pressed state and accessible theme name. History is a
native disclosure with a chevron when collapsed and an aria-hidden × to
close when expanded. Scope the compact styles to Dispatch tracker pages,
not the canonical component library or unrelated consumers.

The tracking map is **preview-only**. It follows status and arrival and is
shown only for fictional en-route, completed and last-known cases.
Public OpenStreetMap geometry in downtown Columbus is not the owner's
location or a provider's position. The connected-road example route is
not navigation (turn restrictions, closures, speeds, truck constraints,
and actual ETA are not calculated). Play/pause replays eight discrete
fictional samples, never fabricates intermediate observations. The solid
route prefix is an illustrative path, not independent movement evidence.
A stale observation is muted and does not play. Completion retains the
example destination, not a current provider fix; pending, safety-held,
escalated, outside coverage, absent and unavailable cases clear overlays.
Textual status is authoritative even with no renderer.

MapLibre GL JS 5.10.0 is the primary renderer and Leaflet 1.9.4 is the local
no-WebGL fallback. Both official npm package tarballs were verified
against their SHA-512 registry integrity; upstream code and licenses are
unmodified. `preview/map-provenance.json` records exact data extraction
and package provenance. Offline builds stage the compressed local assets
only after validating exact member names, regular-file type, lengths,
SHA-256 digests and size budget against the checked-in manifest. No
external tiles, glyphs, telemetry, network API or form submission is
allowed. The preview CSP adds only same-origin workers and data images;
no eval or external scripts. Actual served/exported hub and service
templates contain no fictional map or playback; their static shared
resources and existing tracking recovery/authority controls remain intact.

Production remains separately gated: use the existing GEV/Cesium
operator workspace and authorized Dispatch location snapshot/SSE
contract. Customer-facing map observation and routing/ETA authority
are not provided by this preview or its eight example samples.
Operational basemaps should use an explicitly selected, attributed
OSM-derived tile distribution rather than relying on donated public
OSM tile servers.

Verification: 41 local Python tests, canonical sync, eight Node tests,
actual Chromium browser tracker regression with real keyboard,
mouse, wheel and emulated touch, and independent MapLibre (software
WebGL), Leaflet (WebGL disabled) gates in both themes at four widths.
The earlier hosted failure was Playwright string evaluation under
strict CSP; the poll now uses locator assertions and DOM reads without
weakening policy. No physical telephone haptics, actual field device
location, authorization of real service, or physical-device map
performance is established. The hosted gate remains mandatory.
