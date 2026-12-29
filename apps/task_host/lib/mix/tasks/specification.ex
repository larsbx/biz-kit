defmodule Mix.Tasks.Specification do
  @shortdoc "Propose, approve, reject, revoke or list a tenant's written specifications"
  @moduledoc """
  Governance's decisions on `domain-spec.v1` documents
  (docs/architecture/2026-12-23-specification-approvals.md):

      mix specification list    --chapter C --tenant T
      mix specification propose FILE.json --chapter C --tenant T
      mix specification approve DIGEST --chapter C --tenant T
      mix specification reject  DIGEST --chapter C --tenant T
      mix specification revoke  DIGEST --chapter C --tenant T

  Shows the text and asks before signing with the governance key in `HARNESS_KEYS_DIR`,
  which never leaves this machine. Approving while another revision is approved revokes
  that one in the same batch, and says so first.

  `--server` defaults to `$BIZKIT_URL`, then the task host on this machine. `--yes` skips
  the question, not the checks. Does not start the application.
  """
  use Mix.Task

  alias CoopSubstrate.Governance.Client
  alias CoopSubstrate.Harness.Ops
  alias ProofBankCore.Approvals
  alias TaskHost.Specifications

  @usage "usage: mix specification list | propose FILE | approve|reject|revoke DIGEST " <>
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
    with {:ok, state} <- Specifications.fetch(place, signer) do
      rows =
        state
        |> Approvals.texts(place.chapter, place.tenant)
        |> Enum.sort_by(fn {_, r} -> {r.spec_id, r.revision} end)
        |> Enum.map(fn {digest, r} ->
          "#{r.status}  #{r.spec_id} revision #{r.revision}  #{digest}"
        end)

      {:ok, if(rows == [], do: "no specifications", else: Enum.join(rows, "\n"))}
    end
  end

  defp command(["propose", file], place, signer, opts) do
    with {:ok, json} <- File.read(file),
         {:ok, plan} <- Specifications.propose(place, json),
         do: confirm("propose", place, plan, signer, opts)
  end

  defp command([action, digest], place, signer, opts) when action in ~w(approve reject revoke) do
    with {:ok, state} <- Specifications.fetch(place, signer),
         {:ok, plan} <- Specifications.decide(place, state, digest, action),
         do: confirm(action, place, plan, signer, opts)
  end

  defp command(_, _, _, _), do: Mix.raise(@usage)

  defp confirm(action, place, plan, signer, opts) do
    Mix.shell().info(plan.text)

    if plan.replaces,
      do: Mix.shell().info("This also revokes the approved revision #{plan.replaces.revision}.")

    question =
      "#{action} this text for #{place.chapter}/#{place.tenant}, signed by #{signer.key_id}?"

    if opts[:yes] || Mix.shell().yes?(question) do
      with {:ok, %{"events" => events}} <- Specifications.sign(place, plan, signer),
           do: {:ok, "#{action}: #{length(events)} signed event(s)"}
    else
      {:ok, "nothing was signed"}
    end
  end
end
