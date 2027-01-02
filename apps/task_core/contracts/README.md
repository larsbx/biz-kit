# TaskCore delivery contract

[`openapi.json`](openapi.json) describes TaskHost's existing governance routes
for reading a task and preparing and submitting its signed cancellation.
[`delivery_safety.qnt`](delivery_safety.qnt) is the full executable TaskCore
post-commit delivery model, including its six negative-control configurations.
Retries, delivery consent withdrawal, restart recovery and provider acknowledgments
are host-internal transitions. Task cancellation and delivery consent withdrawal
have separate authority and effects.

[`model.json`](model.json) pins the parameters, positive model entry points,
invariant, replay names and tool versions. The positive model has one accepted
source event, one logical effect, two workers, at most two attempts, three lease
generations, and a maximum row version of eight. TLC explores the reachable
finite graph of the Quint model through its TLA+ translation. The checker
is TLC v1.7.4 (banner 2.19) bundled in the digest-pinned Apalache 0.56.1
distribution. [`tlc.json`](tlc.json) pins its runtime settings.

| Replay | Expected observation |
| --- | --- |
| Retry after authenticated final absence | The first attempt is fenced and the second uses the same immutable provider key. |
| Withdrawal before begin | The claimed worker cannot commit a send and the attempt count stays zero. |
| Withdrawal after begin | An earlier authorized request can reach the provider and its acceptance evidence is retained. |
| Restart after a lost reply | An expired lease leaves a durable unknown outcome and a replacement worker cannot relaunch it. |
| Duplicate acknowledgement | The same acknowledgement at the current row version is idempotent. A stale version or a different attempt is refused by the replay operation. |

[`implementation-binding.json`](implementation-binding.json) pairs each Quint
replay with named ExUnit coverage in the policy and dispatcher suites. The
contract check verifies the references against the runtime test suite and
archives the mapping with the source revision. The
[Proof Bank record](../../../docs/proof-bank/task-core/REFINEMENT_V1.md)
defines the concrete state mapping, the conditional Lean refinement theorem,
and the acceptance cases for a PostgreSQL delivery host.

Provider acceptance is scoped to the modeled acknowledgment. The safety result
depends on stable provider idempotency, retention across delayed arrivals, and
authenticated final absence that fences earlier attempts. The runtime replays
exercise the Elixir policy and a synthetic file-backed host and provider.
Production database refinement, provider behavior, recipient delivery and
liveness require separate evidence.

## Reproduce from a checkout

From the repository root, use Node 22, Java 17, and Elixir 1.19.0
with OTP 27.3.4, as in CI. Choose new directories for the checker's
download and for the evidence.

```sh
npm install --prefix /tmp/taskcore-quint --ignore-scripts @informalsystems/quint@0.32.0
export PATH="/tmp/taskcore-quint/node_modules/.bin:$PATH"
export QUINT_HOME=/tmp/taskcore-quint-home
bash tools/merchant_pilot/formal/install_apalache.sh "$QUINT_HOME"
python3 formal/delivery/check_contract.py --output /tmp/taskcore-contract-evidence
python3 formal/delivery/check_runtime.py --output /tmp/taskcore-runtime-evidence
```

The delivery safety workflow uploads the contract alongside the exact-revision
TLC log, Quint replay results, and Elixir execution receipts. The same files can
be downloaded individually from the public repository at the checked commit.
