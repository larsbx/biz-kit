defmodule StorefrontHost.MixProject do
  use Mix.Project

  # A host for the public storefront: it seeds one truthful listing, serves
  # StorefrontCore.Web with Bandit, in memory or durably from a directory
  # (StorefrontHost.Durable), and verifies a bought entitlement offline. Payments go through PaymentPort.TestAdapter only:
  # no card is ever charged.
  def project do
    [
      app: :storefront_host,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: [
        {:storefront_core, in_umbrella: true},
        {:membership_core, in_umbrella: true},
        {:package_core, in_umbrella: true},
        {:guidance_core, in_umbrella: true},
        {:licence_core, in_umbrella: true},
        {:plug, "~> 1.18"},
        {:bandit, "~> 1.14"},
        {:jason, "~> 1.4"},
        {:stream_data, "~> 1.1", only: :test}
      ]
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

  def application, do: [extra_applications: [:logger, :crypto, :inets]]
end
