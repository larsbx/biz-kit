# Biz-kit: one operational interface, two presentation modes

## Decision

Bridge is the default industrial interface: neutral surfaces, clear instrument
boundaries, readable type, and distinct operational status colors. Command is
an optional dark telemetry interface with amber selection accents, squared
instrument frames, and tabular/monospace headings. Both are original Biz-kit
implementations over the existing UI, informed by:

- [OpenBridge](https://www.openbridge.no/) — industrial consistency and clarity.
- [Evangelion UI](https://www.ff.bio/ui/evangelion) — expressive telemetry and
  control-room component treatments.

No third-party logos, illustrations, fonts, code, or runtime dependencies
are imported. This is not a claim of OpenBridge conformance.

## Where a person switches

- Desktop: the title bar's **Bridge / Command** button.
- TaskHost Operations and project tasks: the always-visible section-layout
  toolbar, outside the individual tiles.
- Reference library: the top bar.

The pressed state of the native button means Command; Bridge is unpressed.
The modes share controls, labels, focus, order and layout. Dark/light/system
lighting remains a desktop Bridge setting; high contrast remains available
in either mode. Web Bridge honors the OS dark preference. Command is dark.
The Operations assistant's presentation inherits the same palette without
remounting or changing its response library.

The validated preference lives at `biz-kit.presentation.v1` in local storage.
Unknown/unavailable storage falls back to Bridge; switching still works in
memory when persistence is blocked. Same-origin pages and tabs share the
preference. The remote Operations child webview and native desktop shell have
independent origins and therefore independent preferences: no cross-origin
IPC or injection is added. External embedded applications (e.g. a seller's
orders board) retain their own presentation. Standalone dispatch/customer
portals and experimental microsites are not redesigned by this change.

## Source and verification boundary

`desktop/ui/lib/presentation.{css,js}` are the shared resources; the existing
`desktop/tools/sync-task-tiles.mjs` check enforces byte equality with the
TaskHost allowlisted static copies. Token aliases adapt the same palette to
both apps' existing component styles. The controller allowlists only the two
new assets, preserving its current CSP. No API, feature flags, sessions,
authority grants, signing commands, ledger events or validation conditions
are changed by a mode switch.

Tests cover default, invalid and unavailable storage; same-origin
synchronization; WCAG contrast arithmetic (4.5:1 token text, 3:1 boundaries);
keyboard toggle; persistence after reload and cross-page navigation; unchanged
DOM instances, form drafts, layout, and no non-read request on switching;
unchanged assistant conversation, and the existing authorization and browser
acceptance suite. These are targeted checks, not a full accessibility or
safety certification.
