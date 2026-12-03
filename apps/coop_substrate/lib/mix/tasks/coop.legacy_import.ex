defmodule Mix.Tasks.Coop.LegacyImport do
  @shortdoc "Import a legacy SpruceGoose database's hierarchy and tasks onto the ledger"
  @moduledoc """
  SpruceGoose handover M2 (`CoopSubstrate.LegacyImport`):

      mix coop.legacy_import --database-url postgres://… --chapter C --tenant T --out REPORT.json [--yes]

  Reads a restored, frozen dump of Mama's database (read only), then signs
  with the governance key in `HARNESS_KEYS_DIR` and appends, for each project
  that already has an eligible owner, its roadmaps and workflows, and each
  of its tasks' baseline with the attested legacy state. Projects without an
  owner are refused: assign owners first (`mix coop.owner.backfill`).

  Writes every project's and task's disposition, and both heads, to the new
  file `REPORT.json`; an existing file is never overwritten. Re-running
  appends only what is missing. Compare the result with
  `scripts/sprucegoose-mama-readonly.sql`'s counts (M0).
  """
  use Mix.Task

  alias CoopSubstrate.{DatabaseUrl, LegacyImport}
  alias CoopSubstrate.Harness.Ops

  @usage "usage: mix coop.legacy_import --database-url URL --chapter C --tenant T --out REPORT.json [--yes]"

  @impl true
  def run(args) do
    {opts, [], []} =
      OptionParser.parse(args,
        strict: [
          database_url: :string,
          chapter: :string,
          tenant: :string,
          out: :string,
          yes: :boolean
        ]
      )

    with {:ok, conn_opts} <- DatabaseUrl.to_postgrex(opts[:database_url]),
         [chapter, tenant, out] when is_binary(chapter) and is_binary(tenant) and is_binary(out) <-
           [opts[:chapter], opts[:tenant], opts[:out]] do
      if File.exists?(out), do: Mix.raise("#{out} exists; a report is never overwritten")
      Mix.Task.run("app.start")
      {:ok, signer} = Ops.load_signer("governance")

      Mix.shell().info("""
      Import #{conn_opts[:database]} on #{conn_opts[:hostname]} into chapter #{chapter}, tenant #{tenant},
      signed by governance key #{signer.key_id}. Use a restored, frozen dump, not the live database.
      """)

      unless opts[:yes] || Mix.shell().yes?("Sign and append?"),
        do: Mix.raise("nothing was signed")

      case LegacyImport.run(conn_opts, chapter, tenant, signer) do
        {:ok, report} ->
          File.write!(out, JSON.encode!(report), [:exclusive])
          Mix.shell().info("report: #{out}")

          for kind <- ~w(projects tasks) do
            counts = report[kind] |> Enum.frequencies_by(& &1["disposition"]) |> Enum.sort()

            Mix.shell().info(
              "#{kind}: " <> Enum.map_join(counts, ", ", fn {d, n} -> "#{n} #{d}" end)
            )
          end

        {:error, reason} ->
          Mix.raise("not imported: #{inspect(reason)}")
      end
    else
      _ -> Mix.raise(@usage)
    end
  end
end
