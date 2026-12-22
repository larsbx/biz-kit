defmodule DispatchCore.MixProject do
  use Mix.Project

  def project do
    [
      app: :dispatch_core,
      version: "0.1.0",
      elixir: "~> 1.19",
      # The model-replay harness (test/support/formal_link.ex, a byte-identical
      # copy that link.py checks) is loaded by test_helper.exs, never compiled
      # into this app's build, where another app's copy would redefine it.
      # Jason only decodes the committed model sequences.
      test_ignore_filters: [&String.starts_with?(&1, "test/support/")],
      deps: [{:jason, "~> 1.4", only: :test}]
    ] ++ umbrella_paths()
  end

  defp umbrella_paths do
    if Path.basename(Path.dirname(__DIR__)) == "apps" and
         File.regular?(Path.expand("../../mix.exs", __DIR__)) and
         File.dir?(Path.expand("../../apps", __DIR__)) do
      [
        build_path: "../../_build",
        config_path: "../../config/config.exs",
        deps_path: "../../deps",
        lockfile: "../../mix.lock"
      ]
    else
      []
    end
  end

  def application, do: [extra_applications: []]
end
