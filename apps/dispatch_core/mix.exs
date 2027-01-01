defmodule DispatchCore.MixProject do
  use Mix.Project

  def project do
    [
      app: :dispatch_core,
      version: "0.1.0",
      elixir: "~> 1.19",
      # The conformance vectors' reader, which the formal tests load
      # (formal/vectors/sync_reader.sh), and the model-replay harness
      # (test/support/formal_link.ex, a byte-identical copy that link.py
      # checks), which test_helper.exs loads: neither is a test file, and
      # neither is compiled into this app's build, where another app's copy
      # would redefine it. Jason only decodes the committed model sequences.
      test_ignore_filters: [
        "test/formal/formal_vectors.ex",
        &String.starts_with?(&1, "test/support/")
      ],
      deps: [{:jason, "~> 1.4", only: :test}] ++ specification()
    ] ++ umbrella_paths()
  end

  # The machine of the written specification (priv/spec) that a test holds the code
  # to. A copy of this app without its sibling still builds, and skips that test.
  defp specification do
    if File.dir?(Path.expand("../proof_bank_core", __DIR__)),
      do: [{:proof_bank_core, in_umbrella: true, only: :test}],
      else: []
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
