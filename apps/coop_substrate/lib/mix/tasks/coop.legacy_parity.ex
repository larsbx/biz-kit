defmodule Mix.Tasks.Coop.LegacyParity do
  @shortdoc "Compare SpruceGoose's tasks with the ledger: coop.legacy_parity --database-url URL --chapter C --out FILE"
  @moduledoc """
  Dual-read parity, read-only (`CoopSubstrate.LegacyParity`):

      mix coop.legacy_parity --database-url postgres://… --chapter C --out report.json

  Compares the legacy database's `workflow_tasks` (with their todos and
  dependencies) with the ledger's tasks in chapter `C` that carry a
  `legacy_row_id`, and writes the report to the new file `FILE`: both heads,
  every row missing on either side, and every differing field with an empty
  `disposition` for the reviewer to fill in. Nothing is signed or written to
  either side. Starts the application, so the ledger is reachable.
  """

  use Mix.Task

  alias CoopSubstrate.{DatabaseUrl, LegacyParity}

  @usage "usage: mix coop.legacy_parity --database-url URL --chapter C --out FILE"

  @impl true
  def run(args) do
    {opts, _, _} =
      OptionParser.parse(args, strict: [database_url: :string, chapter: :string, out: :string])

    with {:ok, conn_opts} <- DatabaseUrl.to_postgrex(opts[:database_url]),
         chapter when is_binary(chapter) <- opts[:chapter],
         out when is_binary(out) <- opts[:out] do
      if File.exists?(out), do: Mix.raise("#{out} exists; a report is never overwritten")
      Mix.Task.run("app.start")

      case LegacyParity.report(conn_opts, chapter) do
        {:ok, report} ->
          File.write!(out, Jason.encode!(report, pretty: true))

          Mix.shell().info(
            "parity: #{report["matched"]} matched, " <>
              "#{length(report["missing_in_target"])} missing from the ledger, " <>
              "#{length(report["unexpected_in_target"])} unexpected, " <>
              "#{length(report["differences"])} differing fields; report in #{out}"
          )

        {:error, reason} ->
          Mix.raise("no report: #{inspect(reason)}")
      end
    else
      _ -> Mix.raise(@usage)
    end
  end
end
