defmodule PackageCore.MixProject do
  use Mix.Project

  # Pure: standalone packaging and offline install for a buyer with no
  # Biz-kit. It bundles entitlement_core (offline entitlement verification,
  # with licence_core's canonical encoding) and biz_kit_extension's release
  # lock, neither of which needs a service. Jason only decodes the committed
  # model sequences in the formal replay.
  def project do
    [
      app: :package_core,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      # The model-replay harness (test/support/formal_link.ex, a byte-identical
      # copy that link.py checks) is loaded by test_helper.exs, never compiled
      # into this app's build: an umbrella app that depends on this one would
      # otherwise put BizKit.FormalLink on the code path of every app compiled
      # after it, and each other copy would be a redefinition.
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support/keys.ex"], else: ["lib"]),
      test_ignore_filters: [&String.starts_with?(&1, "test/support/")],
      deps: [
        {:biz_kit_extension, in_umbrella: true},
        {:entitlement_core, in_umbrella: true},
        {:jason, "~> 1.4", only: :test}
      ]
    ] ++ umbrella_paths()
  end

  # In the biz-kit umbrella all apps share one _build, deps, config and lock.
  # A source package copied or fetched into an unrelated Mix host must not
  # refer to ../../mix.lock or another project's config/dependency directory.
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

  def application, do: []
end
