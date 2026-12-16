# RestaurantHost

The rebuilt Eatsbot pickup MVP: a cash-only storefront and a
kitchen board, both Phoenix LiveView, with every order step admitted through
the signed Log (`CoopSubstrate.Log`, rule `RestaurantCore.Admission`).

    storefront (/)        price basket ─ sign RestaurantOrderPlacedV1 ─┐
                                                                       ├─▶ Log admits or refuses
    kitchen board (/board) sign RestaurantOrderStepV1 ─────────────────┘        │
                         ◀──────────── live view of what the Log holds ◀───────┘

* **Storefront.** Menu from a `CommerceCore.Catalog`, priced with `Tax` and
  `Pricing`. A customer can order as a guest or sign in through
  `BizKit.Identity` and see their own orders. Customers give a pickup name and
  pay cash at the counter. The host signs
  the priced snapshot with the storefront device (granted `checkout`). A
  repeated submit carries the same checkout key, so it returns the same order.
  The page then follows the order's state live.
* **Kitchen board.** Lists open orders with exactly the steps each can take
  now (`OrderCore.Lifecycle.available_actions/2`) and signs each with the
  board's own device key. A board acts only after pairing:
  `/board/pair/:board/:secret` compares the secret's SHA-256 in constant time
  and puts the board in the browser's signed session. If the operator
  configures staff principals, staff must also sign in. A governance-signed
  device revocation fences that key in the Log, and the merchant never
  grants it again.
* **No state of its own.** Orders are read back from the Log's gate. No
  financial operation exists: money is Hawala's, and payment is cash.

Each device is a key that a governance grant (`RestaurantDeviceGrantedV1`) has
bound to the merchant. The host holds the device seeds. See [deployment and
operator commands](../../docs/deploy.md#the-restaurant-release).

## Tests

`test/slice4_gate_test.exs` is the slice gate: a pickup order is placed on the
web, accepted, prepared and completed on the board, and the guest's page shows
"Picked up". Each test builds its restaurant in a fresh Log chapter
(`RestaurantHost.World`), so the shared ledger needs no reset between host
tests. `test/board_cancellation_test.exs` submits the actual cancellation form
and checks order identity, signed reason and staff, stale versions, and
staff/device revocation. Needs Postgres for the Log's event store.

From the repository root, using a disposable test database (the substrate
test alias drops and recreates its event store):

```sh
export MIX_ENV=test
export BIZKIT_BUNDLED_TEST_LOCALE=true
export EVENTSTORE_USERNAME=postgres
export EVENTSTORE_PASSWORD=postgres
mix deps.get --check-locked
(cd apps/coop_substrate && mix test test/restaurant_admission_test.exs test/log_test.exs test/governance_authorization_test.exs --warnings-as-errors)
(cd apps/restaurant_host && mix compile --warnings-as-errors)
(cd apps/restaurant_host && mix test --no-start --warnings-as-errors)
```

`BIZKIT_BUNDLED_TEST_LOCALE=true` selects Localize's bundled locale cache at
configuration time, before standalone Mix tasks start their dependencies.
The umbrella otherwise points Localize at the legacy Eatsbot application,
which these narrow jobs do not load. The override requires both `MIX_ENV=test`
and the explicit flag; development and production keep their existing
settings. It does not enable runtime locale downloads. `--no-start` keeps the
host's explicit startup in its test helper.

The shared PostgreSQL runner also exercises the real Dispatch worker against
RestaurantHost over loopback HTTP. From a clean checkout, follow the disposable
database and toolchain setup in
[`procurement-dispatch.yml`](../../.github/workflows/procurement-dispatch.yml),
then run `bash scripts/test-procurement-dispatch.sh`.

The restaurant scenarios require checkout through delivered status, outage and
retry recovery without duplicate assignment or custody writes, and refusal of a
signed pickup submitted after kitchen cancellation. The runner records its
source revision and `restaurant-worker.log` under
`.artifacts/procurement-dispatch/<revision>/`. These scenarios use synthetic
identities and the LiveView test client. Record a successful hosted run for the
revision before claiming acceptance of the added cases.

## Pickup MVP boundaries

Customers and staff use prebound Biz-kit identities. Menus carry no
discounts; a signed-in customer's first three visits each carry a picked
welcome gift (`RestaurantCore.Welcome`). The optional delivery pilot
automatically hands ready orders to Dispatch on a configured route. Card payments belong to
Hawala.
The release can be tested with an empty restaurant ledger before the
separate legacy cutover tracked in [#176](https://github.com/larsbx/biz-kit/issues/176).
