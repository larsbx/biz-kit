# Native apps' sessions in the host's Postgres, as in the releases
# (config/runtime.exs sets this for dev and prod only).
Application.put_env(:biz_kit_identity, :session_store, BizKit.Identity.PostgresSessionStore)
Application.put_env(:biz_kit_identity, :session_repo, TaskHost.Repo)

# :browser needs Node, Playwright and Chromium (test/browser).
{:ok, _} = Application.ensure_all_started(:task_host)
ExUnit.start(exclude: [:browser])

# Leave no ledger behind (as coop_substrate's helper does): the event store is
# shared by every app's suite, and a host started next replays whatever is left
# at boot. Catalog events left here, for one, need CommerceCore, which hosts
# such as scf_host never start, so the next suite could not boot.
ExUnit.after_suite(fn _ ->
  CoopSubstrate.LogCase.truncate_store!()
  CoopSubstrate.LogCase.truncate_records!()
end)
