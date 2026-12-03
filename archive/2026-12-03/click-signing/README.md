# Click-signing correspondence candidate

I0 follow-up to #483 and #480. See [decision](../../../docs/architecture/2026-12-03-click-signing-correspondence.md).
This is isolated candidate evidence, not a production change.

Run from this directory:
```sh
node tests/run_node.mjs
python3 tests/model_check.py
python3 tests/run_browser.py
```
Node uses a minimal DOM stub and actual WebCrypto with synthetic JSON, not canonical CBOR or TaskHost endpoints.
Local rerun: 24 runtime assertions, 100 finite states, 1,400 labelled transitions, seven independent model guard removals detected. Chromium previously timed out; Lean, Quint and TLC candidates have not been engine-verified.
The group models use semantic identifiers and one consent episode; the prototype batch matching is order-sensitive, while production permits permutations. The caller must derive governance policy, genuine human intent, canonical CBOR projection, context epochs and operation-wide locking. A local intent ID cannot solve reload/tab/device or lost-response duplicates.
The source models in formal/ are I0 candidates only, not registered proof obligations or Lean default targets. Real browser replay, production mutants, CI wiring, and Lean agreement remain pending.
