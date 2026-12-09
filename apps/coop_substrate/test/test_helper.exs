# What the appender registered at boot (`Log.init/1`), before the test-only types below
# replace it: the coop key fence's formal test holds its type inventory (TY) to it.
Application.put_env(
  :coop_substrate,
  :boot_event_types,
  Application.get_env(:coop_substrate, :extra_event_types, %{})
)

# Test-only registry extension (TypeRegistry :extra_event_types hook):
# a two-role type to exercise bilateral/asynchronous dual signing.
# Set once, before the suite, so async tests can read it safely.
Application.put_env(:coop_substrate, :extra_event_types, %{
  "TestBilateralEvent" => %{
    required_roles: ["author", "counterparty"],
    disclosure_class: :edges,
    stream: {:chapter_scoped, "test-bilateral"},
    payload: %{
      required: %{"terms" => :string, "amount_minor" => :int},
      optional: %{}
    }
  }
})

# CommerceCore is a test-only, runtime: false dependency here. Catalog events
# (#81) call it inside the appender, and its Money needs ex_money's apps.
{:ok, _} = Application.ensure_all_started(:commerce_core)

# Leave no ledger behind. Tests that forge history (`@tag :tampers_ledger`) end
# on records the application cannot boot against; handing one to the next run
# wedges it at `Log.init/1`, before the reset that would clear it can run.
ExUnit.after_suite(fn _results ->
  CoopSubstrate.LogCase.truncate_store!()
  CoopSubstrate.LogCase.truncate_records!()
end)

ExUnit.start()
