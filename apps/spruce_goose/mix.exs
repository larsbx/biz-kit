defmodule SpruceGoose.MixProject do
  use Mix.Project

  def project do
    [
      app: :spruce_goose,
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      escript: [
        main_module: SpruceGoose.CLI,
        name: "sprucegoose",
        path: System.get_env("SPRUCE_GOOSE_ESCRIPT_PATH", "sprucegoose-direct")
      ],
      test_ignore_filters: [~r|^test/fixtures/|],
      elixirc_paths: elixirc_paths(Mix.env()),
      releases: releases(),
      deps: deps()
    ]
  end

  # Keep the runtime self-contained, preserve provenance chunks, and evaluate
  # config/runtime.exs on the destination. The governed builder supplies the
  # external --path and the destination supplies secrets through its environment.
  defp releases do
    [
      spruce_goose: [
        applications: [spruce_goose: :permanent],
        include_erts: true,
        runtime_config_path: "../../config/runtime.exs",
        strip_beams: false
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  def application do
    [
      extra_applications: [:logger],
      mod: {SpruceGoose.Application, []}
    ]
  end

  defp deps do
    [
      # Task and workflow rules shared with the ledger and any other host.
      {:task_core, in_umbrella: true},
      # The common ledger: the change feed and its read access are served here.
      {:coop_substrate, in_umbrella: true},
      # On the shared ledger (`:domains`, config/config.exs).
      {:dispatch_core, in_umbrella: true},
      {:proof_bank_core, in_umbrella: true},
      # Who a person is: sign-in through a replaceable provider, sessions.
      {:biz_kit_identity, in_umbrella: true},
      # Blueprint source verifiers, shared until SpruceGoose retires; the host
      # is not started by SpruceGoose.
      {:task_host, in_umbrella: true, runtime: false},
      {:req, "~> 0.5"},
      {:yaml_elixir, "~> 2.12"},
      {:picosat_elixir, "~> 0.2"},
      {:ash, "~> 3.39"},
      {:ash_postgres, "~> 2.10"},
      {:ash_authentication, "~> 5.0-rc"},
      {:bandit, "~> 1.12"},
      {:jason, "~> 1.4"},
      # Present transitively via llm_db; named directly because the revise
      # verb parses TOML and must not depend on another package's dep tree.
      {:toml, "~> 0.7"},
      {:b3, "~> 0.2.0"},
      {:oban, "~> 2.19"},
      {:igniter, "~> 0.6", only: [:dev, :test]}
    ]
  end
end
