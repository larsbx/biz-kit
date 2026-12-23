# Money needs Localize. The umbrella's shared config points Localize at the
# legacy eatsbot's locale cache, which this app does not load; use the
# dependency's bundled English locale and start the host only after that.
Application.put_env(:localize, :otp_app, :localize)
{:ok, _} = Application.ensure_all_started(:restaurant_host)
ExUnit.start()

# Leave no ledger behind (as coop_substrate's helper does): the event store is
# shared by every app's suite, and a host started next replays whatever is left
# at boot. Catalog events left here, for one, need CommerceCore, which hosts
# such as scf_host never start, so the next suite could not boot.
ExUnit.after_suite(fn _ ->
  CoopSubstrate.LogCase.truncate_store!()
  CoopSubstrate.LogCase.truncate_records!()
end)
