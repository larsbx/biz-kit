defmodule CoopSubstrate.Derivations.Scheduler do
  @moduledoc """
  Runs `CoopSubstrate.Derivations.Worker.run_once/2` every `interval_ms`
  (SpruceGoose handover M4), one per cluster under `BizKit.Cluster.Singleton`.

  Off unless configured:

      config :coop_substrate, :derivations, chapter: "…", interval_ms: 60_000

  (`COOP_DERIVATIONS_CHAPTER`, `COOP_DERIVATIONS_INTERVAL_MS` in
  `config/runtime.exs`).

  The key is loaded on every pass, not at start, so a key placed in
  `HARNESS_KEYS_DIR` after boot is picked up without a restart. A pass that
  fails (no key, a raise) is logged and the next one still runs: the ledger
  admits one outcome per permit, so a repeated or overlapping pass is safe and
  a skipped one only delays.
  """
  use GenServer
  require Logger

  alias CoopSubstrate.Derivations.Worker
  alias CoopSubstrate.Harness.Ops

  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "The configured child, or none."
  def children do
    case Application.get_env(:coop_substrate, :derivations) do
      nil -> []
      opts -> [{BizKit.Cluster.Singleton, {__MODULE__, opts}}]
    end
  end

  @impl true
  def init(opts) do
    state = %{
      chapter: Keyword.fetch!(opts, :chapter),
      interval: Keyword.get(opts, :interval_ms, 60_000),
      signer: Keyword.get(opts, :signer, fn -> Ops.load_signer("derivation_executor") end)
    }

    {:ok, state, {:continue, :tick}}
  end

  @impl true
  def handle_continue(:tick, state), do: tick(state)

  @impl true
  def handle_info(:tick, state), do: tick(state)

  defp tick(state) do
    pass(state)
    Process.send_after(self(), :tick, state.interval)
    {:noreply, state}
  end

  defp pass(%{chapter: chapter, signer: signer}) do
    case signer.() do
      {:ok, key} ->
        %{recorded: ids} = Worker.run_once(chapter, key)
        if ids != [], do: Logger.info("derivations: recorded #{inspect(ids)}")

      error ->
        Logger.warning("derivations: pass skipped, #{inspect(error)}")
    end
  rescue
    e -> Logger.error("derivations: pass failed, " <> Exception.format(:error, e, __STACKTRACE__))
  end
end
