defmodule CoopSubstrate.ReleaseTasks do
  @moduledoc """
  Release steps for the ledger, shared by every release that carries it
  (docs/deploy.md). Run explicitly by an operator, never on boot.
  """

  alias CoopSubstrate.{Log, RestaurantKeyAudit}
  alias CoopSubstrate.HistoryArchive.LedgerReader

  @event_stores [CoopSubstrate.EventStore, CoopSubstrate.Records]

  @doc """
  Create the ledger's event store database if it is missing and initialize
  both stores. Idempotent: an existing database or schema is left as is. Only
  Postgrex starts; no application does.
  """
  @spec init_event_stores() :: :ok
  def init_event_stores do
    Application.load(:coop_substrate)
    {:ok, _} = Application.ensure_all_started(:postgrex)

    for store <- @event_stores do
      config = EventStore.Config.parsed(store, :coop_substrate)
      # Each raises on failure.
      EventStore.Tasks.Create.exec(config, quiet: true)
      EventStore.Tasks.Init.exec(config, quiet: true)
    end

    :ok
  end

  @doc """
  Audit the ledger's chapter key history (`CoopSubstrate.RestaurantKeyAudit`)
  at its stored head, read-only and without the appender: only EventStore's
  read client starts, in read-only sessions, and a running node's client is
  reused instead (docs/architecture/restaurant-key-collision-audit.md).

  Prints the report as JSON and returns `{:ok, report}` when every open
  finding is accepted, so with no `accept:` when none is open. Otherwise it
  raises after printing. It raises without printing when the ledger cannot be
  read or does not verify at that head, `as_of` is malformed, or `accept:` is
  not a list of acceptable IDs. It never halts, so under `rpc` a raise ends
  only the calling VM.

  Options:

    * `as_of: "SEQ:HEX"` audits exactly that prefix: the global sequence and
      the hex global hash, joined by a colon (`"0:"` for an empty ledger).
      Build it from a report's `as_of` fields or from a head captured from
      the appender; the `as_of` map itself is refused.
    * `accept: ["EVENT_ID/RULE", ...]` accepts those findings by their `id`
      (`RestaurantKeyAudit.accept/2`): only open findings that dispatchers
      alone hold open, once each seed is retired off the ledger.
    * `puts:` replaces `IO.puts/1`.
  """
  @spec audit_keys(keyword()) :: {:ok, map()}
  def audit_keys(opts \\ []) do
    Application.load(:coop_substrate)
    puts = Keyword.get(opts, :puts, &IO.puts/1)

    read = fn ->
      with {:ok, head} <- ledger_head(opts[:as_of]),
           {:ok, report} <- RestaurantKeyAudit.scan(head),
           do: RestaurantKeyAudit.accept(report, Keyword.get(opts, :accept, []))
    end

    case LedgerReader.run(read) do
      {:ok, %{open_count: open, accepted_count: accepted} = report} ->
        puts.(Jason.encode!(report, pretty: true))

        if open > accepted do
          raise "key audit: #{open} open finding(s) of #{report.violation_count}, " <>
                  "#{accepted} accepted"
        end

        {:ok, report}

      {:error, reason} ->
        raise "key audit refused: #{inspect(reason)}"
    end
  end

  defp ledger_head(nil), do: Log.stored_head()

  defp ledger_head(as_of) when is_binary(as_of) do
    with [seq, hex] <- String.split(as_of, ":"),
         {seq, ""} <- Integer.parse(seq),
         {:ok, hash} <- Base.decode16(hex, case: :mixed) do
      {:ok, %{global_seq: seq, global_hash: if(hash != "", do: hash)}}
    else
      _ -> {:error, :invalid_ledger_head}
    end
  end

  defp ledger_head(_as_of), do: {:error, :invalid_ledger_head}
end
