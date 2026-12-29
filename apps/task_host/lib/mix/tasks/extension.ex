defmodule Mix.Tasks.Extension do
  @shortdoc "List a tenant's extensions, or enable or disable one"
  @moduledoc """
  Governance's decision on which extension release runs for a tenant
  (docs/architecture/2026-12-23-extension-activation.md):

      mix extension list       --chapter C --tenant T
      mix extension enable  ID --chapter C --tenant T
      mix extension disable ID --chapter C --tenant T

  Enabling takes the release the server runs, whose specification must be approved
  (`mix specification`). Says what it does and asks before signing with the governance key
  in `HARNESS_KEYS_DIR`, which never leaves this machine.

  `--server` defaults to `$BIZKIT_URL`, then the task host on this machine. `--yes` skips
  the question, not the checks. Does not start the application.
  """
  use Mix.Task

  alias CoopSubstrate.Governance.Client
  alias CoopSubstrate.Harness.Ops
  alias TaskHost.Extensions

  @usage "usage: mix extension list | enable ID | disable ID " <>
           "--chapter C --tenant T [--server URL] [--yes]"

  @impl true
  def run(args) do
    Mix.Task.run("app.config")

    {opts, words, invalid} =
      OptionParser.parse(args,
        strict: [chapter: :string, tenant: :string, server: :string, yes: :boolean]
      )

    unless (invalid == [] and opts[:chapter]) && opts[:tenant], do: Mix.raise(@usage)

    place = %{
      base: opts[:server] || Client.default_server(),
      chapter: opts[:chapter],
      tenant: opts[:tenant]
    }

    with {:ok, signer} <- Ops.load_signer("governance"),
         {:ok, done} <- command(words, place, signer, opts) do
      Mix.shell().info(done)
    else
      {:error, reason} -> Mix.raise("nothing was recorded: #{inspect(reason)}")
    end
  end

  defp command(["list"], place, signer, _opts) do
    with {:ok, seen} <- Extensions.fetch(place, signer) do
      rows = Extensions.list(place, seen)
      {:ok, if(rows == [], do: "no extensions", else: Enum.join(rows, "\n"))}
    end
  end

  defp command([action, id], place, signer, opts) when action in ~w(enable disable) do
    with {:ok, seen} <- Extensions.fetch(place, signer),
         {:ok, plan} <- Extensions.decide(place, seen, id, action) do
      Mix.shell().info(plan.text)
      question = "Sign this for #{place.chapter}/#{place.tenant} with #{signer.key_id}?"

      if opts[:yes] || Mix.shell().yes?(question) do
        with {:ok, _} <- Extensions.sign(place, plan, signer), do: {:ok, "#{action}d #{id}"}
      else
        {:ok, "nothing was signed"}
      end
    end
  end

  defp command(_, _, _, _), do: Mix.raise(@usage)
end
