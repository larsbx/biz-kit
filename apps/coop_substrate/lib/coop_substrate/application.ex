defmodule CoopSubstrate.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias BizKit.Cluster.Singleton

  @max_restarts Application.compile_env(:coop_substrate, :supervisor_max_restarts, 3)

  @impl true
  def start(_type, _args) do
    # Crypto self-test gates boot (phase1a_plan step 3): a substrate that
    # cannot reproduce its own known-answer vectors must not run.
    case CoopSubstrate.SelfTest.run() do
      :ok ->
        # The appender and the in-memory stores are one per cluster
        # (docs/architecture/2026-10-19-cluster.md); every node runs the
        # event store client and the feed's notification group.
        # An installation from before the operational records gains them here.
        :ok = CoopSubstrate.Records.setup!()

        # Every node reads events and preflights commands, not only the one
        # holding the appender, which registers again when it starts.
        :ok = CoopSubstrate.Log.register_types!()

        children = [
          CoopSubstrate.EventStore,
          # Before the evidence quota, which rebuilds its charges from it.
          CoopSubstrate.Records,
          # Before Log, which notifies it after every append.
          CoopSubstrate.Feed,
          {Singleton, CoopSubstrate.Feed.Nonces},
          {Singleton, CoopSubstrate.Commands},
          {Singleton, CoopSubstrate.Enrolments},
          {Singleton, CoopSubstrate.ArtifactCustody.Quota},
          {Singleton, CoopSubstrate.Log}
        ]

        # After Log, whose gate it reads; only when configured.
        children = children ++ CoopSubstrate.Derivations.Scheduler.children()

        opts = [
          strategy: :one_for_one,
          name: CoopSubstrate.Supervisor,
          max_restarts: @max_restarts
        ]

        Supervisor.start_link(children, opts)

      {:error, reason} ->
        {:error, {:crypto_self_test_failed, reason}}
    end
  end
end
