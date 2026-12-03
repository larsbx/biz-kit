# Operations quickstart

Run biz-kit's operating surfaces locally and drive them with signed `mix`
tasks: the ledger, the task host, the rebuilt Eatsbot (`restaurant_host`) and
Dispatch. These are what replace the retired Eatsbot Fly app and, once the
[Mama handover](docs/architecture/2026-11-24-sprucegoose-mama-handover.md) is
complete, SpruceGoose's `sprucegoose` CLI and its Oban worker.

Everything here uses fresh local databases, synthetic people and disposable
keys. It is not production evidence and touches neither Mama nor any live
service. For a packaged, Docker-only acceptance run, use the
[procurement quickstart](QUICKSTART_PROCUREMENT.md) instead.

## 1. Prerequisites

- Elixir 1.19 and Erlang/OTP 27, with Rust (for the ledger's NIF)
- PostgreSQL 16 with PostGIS on `localhost:5432`, reachable as `postgres`
  with `PGPASSWORD` (default `postgres`)
- dispatch's role on a fresh cluster: `create role dispatch login superuser;`

```sh
git clone https://github.com/larsbx/biz-kit.git && cd biz-kit
mix deps.get
```

## 2. Start the stack

```sh
scripts/e2e-stack.sh             # recreate the databases and seed, then serve
scripts/e2e-stack.sh --prepare   # recreate and seed only
```

**Every run drops and recreates its databases.** Preparing seeds the
Dispatch fixtures, declares a governance key on a fresh ledger and grants
the restaurant's storefront and kitchen board their devices. Serving then
starts:

| Service | Address | What it is |
| --- | --- | --- |
| Dispatch | `http://localhost:4000/v1` | Dispatch API, accepting biz-kit sessions |
| Task host | `http://127.0.0.1:4001` | Sign-in (`/auth/<provider>/login`), the task web view (`/app`), `/operations` and the API (`/api/v1`) |
| Restaurant | `http://127.0.0.1:4070` | Storefront (`/`) and kitchen board over the signed ledger; menu at `/api/restaurant-menu` |

The state directory (`E2E_STATE_DIR`, default `.e2e/`) holds:

- `stack.json`, which d-patch's end-to-end tests read;
- `restaurant-stack.json`, with the storefront's address and the board's pairing URL;
- `keys/`, the stack's governance seed (0600). Use it as `HARNESS_KEYS_DIR` for the commands below.

Run the Dispatch fixtures against the running stack with
`scripts/e2e-stack.sh fixture …`. The layout is described in
[the end-to-end stack](docs/architecture/2026-10-21-end-to-end-stack.md).

## 3. Run the restaurant

Open the storefront, and pair the kitchen board with the URL in
`restaurant-stack.json`. The stack's restaurant is merchant `shop` in
chapter `e2e-restaurant`. Governance changes the menu and devices with signed
commands. Read the current revision from `GET /api/restaurant-menu`, then
write `menu.json`:

```json
{"merchant_id": "shop", "expected_revision": 0, "currency": "USD",
 "items": [{"id": "margherita", "sku": "MARG", "name": "Margherita", "price_minor": 1250}]}
```

```sh
export HARNESS_KEYS_DIR=.e2e/keys
mix restaurant.manage publish-menu menu.json --chapter e2e-restaurant --server http://127.0.0.1:4070
mix restaurant.manage revoke-device revoke.json --chapter e2e-restaurant --server http://127.0.0.1:4070   # {"merchant_id":"shop","key_id":"k-…"}
mix restaurant.grant board-2 --chapter e2e-restaurant --merchant shop --server http://127.0.0.1:4070
```

Discounts, empty
menus, replacing a revoked key and the Dispatch hand-off are covered in
[docs/deploy.md](docs/deploy.md#the-restaurant-release).

## 4. Work tasks from the command line

`mix coop.task` replaces the `sprucegoose` CLI (handover decision S4). It
runs in its own client against the task host (`--server` or `BIZKIT_URL`,
here `http://127.0.0.1:4001`). Reads and commands are scoped to one
`CHAPTER/TENANT/PROJECT`.

1. **A device key and a session.** Generate a seed, then save a session bearer
   from the [native sign-in](docs/architecture/2026-10-21-native-sign-in.md)
   exchange to a private file:

   ```sh
   mix coop.task keygen ~/.biz-kit/device.seed
   ```

2. **Enrol the device.** Governance approves the request in the task host:

   ```sh
   mix coop.task enrol C/T/P laptop --seed-file ~/.biz-kit/device.seed --session-file ~/.biz-kit/session
   mix coop.task devices C/T/P --session-file ~/.biz-kit/session
   ```

3. **Read.** Each read is one consistent ledger snapshot. Pass `--after` and
   `--snapshot` from a result to continue it:

   ```sh
   mix coop.task list C/T/P --open --grant G --key-id K --seed-file ~/.biz-kit/device.seed
   mix coop.task show C/T/P TASK --grant G --key-id K --seed-file ~/.biz-kit/device.seed
   ```

   `todo-list`, `hierarchy`, `whoami` and `verify-sop` take the same options.
   `projects` lists the projects your session can see.

4. **Act.** Write a JSON intent with the command (`request`) and the complete
   payload you reviewed (`expect`). The device signs it only if the host holds
   a matching command:

   ```sh
   mix coop.task act C/T/P intent.json --session-file ~/.biz-kit/session --grant G --key-id K --seed-file ~/.biz-kit/device.seed
   mix coop.task upload C/T/P evidence.pdf --session-file ~/.biz-kit/session --evidence-for TASK
   ```

The focused tasks `coop.task.attest`, `.authority`, `.cancel`,
`.dependencies` and `.predecessor`, as well as `coop.blueprint`, document
themselves: `mix help coop.task.cancel`. `mix coop.task id` mints a task ID
in the published `tsk-…` syntax.

## 5. Ledger operations

All of these sign with role keys kept as 0600 seeds under `HARNESS_KEYS_DIR`.
No command prints a seed.

- **Role keys.** `mix harness.keys list` shows the keys on disk.
  `mix harness.keys genesis` generates any missing seeds and declares every
  declarable role under governance in `chapter-genesis`. Running it again
  reports each declaration already made as `error` and declares any role
  added since, such as `derivation_executor` on an older ledger. Publish the
  checkpoint it writes (`genesis_checkpoint.bin`) somewhere other than this
  machine.
- **Verifying artifacts.** This is what SpruceGoose's Oban worker did.
  Governance admits a `DerivationPermitAdmittedV1`. A declared
  `derivation_executor` key then decides each pending permit exactly once
  (`CoopSubstrate.Derivations`). With the stack stopped (`mix run` starts
  every app, ports included), run a pass with:

  ```sh
  mix run -e '{:ok, s} = CoopSubstrate.Harness.Ops.load_signer("derivation_executor"); IO.inspect(CoopSubstrate.Derivations.Worker.run_once("chapter-genesis", s))'
  ```

  A run is safe to repeat or overlap with another: one that finds nothing to
  decide records nothing. To run passes on a schedule, set
  `COOP_DERIVATIONS_CHAPTER=chapter-genesis` (and optionally
  `COOP_DERIVATIONS_INTERVAL_MS`, default 60000) before starting the release:
  one node in the cluster then decides pending permits every interval, and
  logs a pass it could not run, such as one without the key.
- **Key history.** `CoopSubstrate.ReleaseTasks.audit_keys/0`; see
  [docs/deploy.md](docs/deploy.md#audit-chapter-key-history).

## 6. Deploy a release

```sh
scripts/release-smoke.sh   # builds, boots and exercises the orchestration profile locally

MIX_ENV=prod mix release orchestration
# on the host, before every start (both idempotent):
bin/orchestration eval "SpruceGoose.ReleaseTasks.migrate()"
bin/orchestration eval "TaskHost.ReleaseTasks.migrate()"
```

SpruceGoose's migration step leaves the profile with handover step M6.

The settings (`COOP_ARTIFACT_DIR`, ports, secrets) and the `restaurant` release
are described in [docs/deploy.md](docs/deploy.md).

## 7. Retire a legacy writer

When a writer retires, its history is archived and its database fenced, in
this order:

1. `mix coop.archive_writer <WRITER> --database-url URL --out DIR` exports the
   archive. `mix coop.archive_writer --verify DIR` checks it.
2. Governance admits `LegacyHistoryArchived` for that archive.
3. `mix coop.preflight_writer <WRITER> --chapter C --archive DIR …` verifies
   the archive against that record without signing anything.
4. `mix coop.fence_writer <WRITER> --chapter C --database-url URL --archive DIR
   --manifest-sha256 HEX --archive-event-id ID` signs `LegacyWriterFenced` and installs the fence. The fence cannot be
   lifted.

The evidence each step
needs is in the
[cutover acceptance runbook](docs/architecture/2026-11-23-retirement-cutover-acceptance.md).
For SpruceGoose, these steps are handover step M5, and they run on Mama by its
owner.
