defmodule GroupBuyCore.MixProject do
  use Mix.Project

  def project do
    [
      app: :group_buy_core,
      version: "0.1.0",
      elixir: "~> 1.19",
      deps: [],
      # The conformance vectors' reader, which the formal test loads
      # (formal/vectors/sync_reader.sh): not a test file.
      test_ignore_filters: ["test/formal/formal_vectors.ex"]
    ] ++ umbrella_paths()
  end

  def application, do: [extra_applications: [:crypto]]

  defp umbrella_paths do
    if Path.basename(Path.dirname(__DIR__)) == "apps" and
         File.regular?(Path.expand("../../mix.exs", __DIR__)) do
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
end
