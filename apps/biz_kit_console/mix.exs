defmodule BizKit.Console.MixProject do
  use Mix.Project

  def project do
    [
      app: :biz_kit_console,
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: [{:plug, "~> 1.18"}]
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto]]
end
