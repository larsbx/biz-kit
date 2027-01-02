defmodule SchoolOps.MixProject do
  use Mix.Project

  def project do
    [
      app: :school_ops,
      version: "0.1.0",
      elixir: "~> 1.19",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      deps: [
        {:task_core, in_umbrella: true},
        {:biz_kit_extension, in_umbrella: true},
        {:biz_kit_identity, in_umbrella: true},
        {:jason, "~> 1.4"},
        {:plug, "~> 1.18"},
        {:websock, "~> 0.5"},
        {:websock_adapter, "~> 0.7"},
        {:bandit, "~> 1.12", only: :test}
      ]
    ]
  end

  def application, do: [extra_applications: [:crypto], mod: {SchoolOps.Application, []}]
end
