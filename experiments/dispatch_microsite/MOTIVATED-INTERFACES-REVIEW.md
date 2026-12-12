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
