defmodule LicenceCore.MixProject do
  use Mix.Project

  # No runtime dependencies, by design: verifying a licence needs nothing but
  # the certificate, the pinned keys and OTP's :crypto. A host supplies storage,
  # transport and the decision to install. Jason only decodes the committed
  # model sequences in the formal replay (test/support/formal_link.ex).
  def project do
    [
      app: :licence_core,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      deps: [{:jason, "~> 1.4", only: :test}]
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

  def application, do: [extra_applications: [:crypto]]
end
