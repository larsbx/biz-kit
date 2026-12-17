# Biz-kit: one operational interface, two visual themes

## Decision

OpenBridge-inspired is the default industrial interface: neutral surfaces, clear instrument
boundaries, readable type, and distinct operational status colors. Evangelion-inspired is
an optional dark telemetry interface with amber selection accents, squared
instrument frames, and tabular/monospace headings. Both are original Biz-kit
implementations over the existing UI, informed by:

- [OpenBridge](https://www.openbridge.no/) — industrial consistency and clarity.
- [Evangelion UI](https://www.ff.bio/ui/evangelion) — expressive telemetry and
  control-room component treatments.

No third-party logos, illustrations, fonts, code, or runtime dependencies
are imported. This is not a claim of OpenBridge conformance.

## Where a person switches

- Desktop: the title bar's **OpenBridge-inspired / Evangelion-inspired** button.
- TaskHost Operations and project tasks: in the desktop app, the always-visible
  section-layout toolbar, outside the individual tiles. In a browser, where the
  pages are not tiled (2026-12-17), they carry no switch of their own: they
  follow the preference chosen on a same-origin page (the reference library),
  else OpenBridge-inspired with the OS's light or dark. A switch there served
  no task on the page.
- Reference library: the top bar.

The pressed state of the native button means Evangelion-inspired; OpenBridge-inspired is unpressed.
The themes share controls, labels, focus, order and layout. Dark/light/system
lighting remains a desktop OpenBridge-inspired setting; high contrast remains available
in either theme. Web OpenBridge-inspired honors the OS dark preference. Evangelion-inspired is dark.
The Operations assistant's presentation inherits the same palette without
remounting or changing its response library.

The validated preference lives at `biz-kit.presentation.v1` in local storage.
Legacy bridge/command values are read as openbridge/evangelion respectively. Unknown/unavailable storage falls back to OpenBridge-inspired; switching still works in
memory when persistence is blocked. Same-origin pages and tabs share the
preference. The remote Operations child webview and native desktop shell have
independent origins and therefore independent preferences: no cross-origin
IPC or injection is added. External embedded applications (e.g. a seller's
orders board) retain their own presentation. The Dispatch experimental customer tracker adopts these themes; the operations board retains its existing layout. Other standalone portals are unchanged.

## Source and verification boundary

`desktop/ui/lib/presentation.{css,js}` are the shared resources; the existing
`desktop/tools/sync-task-tiles.mjs` check enforces byte equality with the
TaskHost allowlisted static copies. Token aliases adapt the same palette to
both apps' existing component styles. The controller allowlists only the four
new assets, preserving its current CSP. No API, feature flags, sessions,
authority grants, signing commands, ledger events or validation conditions
are changed by a theme switch.

Tests cover default, invalid and unavailable storage; same-origin
synchronization; WCAG contrast arithmetic (4.5:1 token text, 3:1 boundaries);
keyboard toggle; persistence after reload and cross-page navigation; unchanged
DOM instances, form drafts, layout, and no non-read request on switching;
unchanged assistant conversation, and the existing authorization and browser
acceptance suite. These are targeted checks, not a full accessibility or
safety certification.

## First-party component system (v1)

The design references above inform the broad design goals only. No source,
styles, assets, typography, packages, or component implementation from either
external library are used. This is an independently authored Biz-kit UI library,
not a port, clone, or compatibility implementation.

The public component API is `desktop/ui/lib/components.js` and the stylesheet
is `components.css`. Both are served alongside the presentation resources
and are synchronized byte-for-byte by the existing sync checker. All components
are native HTML; the theme switch changes only presentation tokens.

| Primitive | API | Boundary |
|---|---|---|
| Buttons and theme control | `button`, `themeToggle` | Buttons default to type button; callback is host-owned. |
| Panel and adoption | `panel`, `adopt` | Adopt preserves the original DOM node, listeners, drafts and identity. |
| Numerical readout | `readout`, `setReadout` | Display the supplied value; no inferred operational state. |
| Status/notice | `status`, `alert` | Explicit text with closed semantic tone; optional polite live status. |
| Task progress | `progress`, `setProgress` | Exact bounded values; unknown is indeterminate, not zero. |
| Measurement/series | `meter`, `barSeries` | Declared bounds and common scale; no implicit units or authorization. |
| Text fields | `field` | Native label/input/hint; onInput reports a draft only. |
| Selection group | `choices`, `setChoice` | Caller controls selection; native button keyboard behavior. |
| Tables | `table` | Caption and column headers, row widths checked; strings rendered as text. |
| Timeline/checklist | `timeline`, `checklist` | Facts and user draft input; never signatures or evidence approval. |
| Dialog | `dialog` | Native dialog shell, local close only; host opens and owns actions. |

The initial integration migrates desktop and TaskHost tile frames and tile
controls, Operations task statuses/actions and summary readouts. Existing signed
forms, assistant request logic, API routes, authorization and data projections
remain unchanged. Remaining product-specific rendering can adopt the library
incrementally, with existing DOM/authority regressions retained.

The owner-private preview site demonstrates the exact component resources with
fictional data plus an interactive catalogue. It has no network/application
service integrations; it does not replace the deployed production host.
Verification includes local contrast arithmetic, constructor validation, native
browser behavior, DOM identity, disabled controls, field associations, controlled
selection, unknown progress, bounded meter, common-scale series, dialog close,
literal table values and the application acceptance suite.

The checked-in catalogue is rebuilt without a package install:

```sh
node desktop/tools/build-presentation-preview.mjs /tmp/biz-kit-preview
```

Serve the output directory with a static HTTP server. The emitted
`source-hashes.json` records SHA-256 for every preview input and each canonical
library resource. No bundling or vendor dependency is required.
