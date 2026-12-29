defmodule CoopSubstrate.MixProject do
  use Mix.Project

  def project do
    [
      app: :coop_substrate,
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      # The conformance vectors' reader, which the formal tests load (formal/vectors/sync_reader.sh).
      test_ignore_filters: ["test/formal/formal_vectors.ex"],
      aliases: aliases(),
      deps: deps()
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {CoopSubstrate.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:biz_kit_cluster, in_umbrella: true},
      # The task lifecycle the ledger admits, shared with any other host.
      {:task_core, in_umbrella: true},
      # Pure, engine-neutral plan validation for the source-ordered admission gate.
      {:agent_core, in_umbrella: true},
      # The restaurant order lifecycle the ledger admits (eatsbot rebuild).
      {:restaurant_core, in_umbrella: true},
      # The configured domains (`:domains`, config/config.exs): each host that opens
      # a ledger depends on them, never the core, which only tests with them.
      {:dispatch_core, in_umbrella: true, only: [:dev, :test]},
      {:proof_bank_core, in_umbrella: true, only: [:dev, :test]},
      # The SCF rulebook the Log applies to SCF events (pure, dependency-free).
      # A runtime dependency so EVERY release replaying a shared store has it.
      {:scf_core, in_umbrella: true},
      # Test only: the core names no domain (P10); test/membership_dues_rule_test.exs
      # holds Projections.Membership.extend/2 to MembershipCore.Membership's rule.
      {:membership_core, in_umbrella: true, only: :test},
      # The opt-in staging subscriber calls operational registrations at runtime.
      {:agent_ops_store, in_umbrella: true},
      {:commerce_core, in_umbrella: true, only: :test, runtime: false},
      # Inert cross-currency provenance acceptance; no production dependency.
      {:barter_core, in_umbrella: true, only: :test, runtime: false},
      {:federation_service, in_umbrella: true, only: :test},
      {:group_buy_core, in_umbrella: true},
      {:inventory_core, in_umbrella: true},
      {:rustler, "~> 0.36"},
      {:cbor, "~> 1.0"},
      # Canonical log per the AshEvents spike decision (SUBSTRATE.md §3):
      # the eventstore library only — Commanded aggregates are NOT adopted.
      {:eventstore, "~> 1.4"},
      {:jason, "~> 1.4"},
      # Blueprints are YAML (TaskHost.read_blueprint/1).
      {:yaml_elixir, "~> 2.12"},
      {:stream_data, "~> 1.1", only: [:test, :dev]}
    ]
  end

  defp aliases do
    [
      # Drop first: the ledger is folded in full at app boot (Log.init/1 ->
      # recover/0), and one undecodable record raises there, so leftover state
      # from a previous run takes down the whole suite, not just one test.
      # Operational records (CoopSubstrate.Records) live in the same database,
      # in a schema of their own: drop it once; create (the schema) and
      # initialise both.
      test: [
        "event_store.drop --quiet -e CoopSubstrate.EventStore",
        "event_store.create --quiet",
        "event_store.init --quiet",
        "test"
      ]
    ]
  end
end
