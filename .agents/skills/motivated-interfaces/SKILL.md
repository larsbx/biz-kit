---
name: motivated-interfaces
description: Design, implement and review task-oriented interfaces; remove unjustified decoration and copy while preserving accessibility, interaction semantics and authority. Use for UI creation, redesign, component adoption and visual review.
---

# Motivated interfaces

## Procedure
1. Identify the user's objective, the information needed for their next decision, and the available actions. Inspect the existing design system and actual runtime states before changing anything.
2. Establish one primary workspace or action hierarchy. Use typography and spacing before adding boundaries. Each visible element must have an identifiable function: orientation, evidence, state, action, or accessibility.
3. Audit every string, icon, boundary, color, and movement. Remove redundant labels, promotional language, implementation jargon that is irrelevant to the task, and ornament without an operational purpose. Prefer meaningful domain terminology and concise action labels. Do not use middle dots or em dashes as separators in new interface copy.
4. Use the established palette, typography and components rather than introducing fashionable defaults. In Biz-kit, preserve both independently selectable themes. Instrument-style details are acceptable when they encode genuine information or are essential to the chosen theme without obscuring the task. Do not turn theme selection into a role or permission selector.
5. Distinguish normal, exceptional, unavailable, empty, pending and failed states. Do not simulate activity or imply verification without evidence. Retain status indicators when they are necessary for safety, coordination or user decisions, even when persistent. Motion should be tied to a meaningful transition and respect reduced-motion preferences.
6. Use accessible native controls where possible. Ensure visible focus, appropriate names, keyboard and touch operation, contrast, and clear recovery paths. Do not remove necessary instructions or confirmations in the name of brevity.
7. Review rendered screens, not only code. Compare before and after from the same starting state: data, filters, viewport and theme. Exercise realistic tasks, both themes, narrow and wide layouts, and adverse states. Remove or revise elements that fail the purpose audit. Repeat until the remaining choices are justified.

## Biz-kit invariants
- Theme selection is presentation only; preserve workspace, navigation, disclosure, record identity, focus, authority and pending action semantics.
- Prefer exact record membership, progressive disclosure and canonical shared components. Keep passive measurements passive; actionable summaries expose their actual destination.
- Preserve signed-host boundaries, revocation behavior, and explicit consent. Do not remove necessary risk disclosures or authorization gates.
- Verify canonical shared resource parity across consumers. Preserve fictional preview boundaries and distinguish preview evidence from live behavior.

## Review gate
For each material change, record the user task, element or behavior, reason for retaining/changing/removing it, and verification evidence. Treat aesthetic heuristics as review prompts, not automatic failure criteria. A release must have no unexplained decoration, misleading state, redundant copy, inaccessible interaction or theme-dependent authority. Check keyboard/touch, responsive layout, empty/error/stale states, focus after refresh, and theme transitions. Report untested cases explicitly; never claim visual or formal verification without running the relevant checks.

## Review prompts
Common generic-UI patterns. Each asks "what does this encode?"; a justified one stays, per the review gate.
- Layout: hero sections or metric-card grids as a default dashboard; floating, rounded app shells; decorative rails; dead space as styling.
- Components: glassmorphism; gradient fills or borders; pill buttons; radii of 20px or more; shadows with 24px or more blur; nested cards; floating or animated labels; status dots drawn with `::before`.
- Type: small uppercase, letter-spaced labels above headings; gradient text; mixed serif and sans; Arial, Segoe UI or Trebuchet as the chosen face.
- Motion: translate or scale on hover; bounce or spring; entrance animations on load.

`npm run check` in `desktop/` prints the mechanically detectable subset (`desktop/tools/css-smells.mjs`) as `review:` lines. They never fail the build.

## Source
Adapted in original wording from birep, *LLM UI Smells & How to Avoid Them*, accessed 2026-12-12: https://gist.github.com/birep/bb865b2799d3f86d55fde62d7911afbb . Review prompts and the same-state comparison adapted in original wording from Leo Stehlik, *No Slop UI* v0.8.3 (MIT), accessed 2026-12-19: https://no-slop-ui.dev/ . Biz-kit-specific interaction and authority requirements are additional project rules.
