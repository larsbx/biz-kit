defmodule TaskHost.Specifications do
  @moduledoc """
  The administrator's side of approving a specification, behind `mix specification`
  (docs/architecture/2026-12-23-specification-approvals.md).

  It takes from the server only documents and statuses. The digests, the text to read and
  the commands to expect are computed here, from the documents, and a batch is signed only
  if it is exactly those commands: a server that shows one text and asks for a signature
  on another gets none.
  """

  alias CoopSubstrate.Governance.Client
  alias ProofBankCore.{Approvals, DomainSpec}
  alias ProofBankCore.DomainSpec.Text

  @type place :: %{base: String.t(), chapter: String.t(), tenant: String.t()}
  @type plan :: %{
          text: String.t(),
          replaces: map() | nil,
          path: String.t(),
          params: map(),
          commands: [Approvals.command()]
        }

  @statuses Map.new(~w(PROPOSED APPROVED REJECTED REVOKED)a, &{Atom.to_string(&1), &1})

  @doc "The tenant's specifications as `Approvals` keeps them, digests recomputed."
  @spec fetch(place(), Client.signer()) :: {:ok, Approvals.state()} | {:error, term()}
  def fetch(place, signer) do
    with {:ok, rows} when is_list(rows) <- Client.get_signed(url(place, ""), signer),
         {:ok, texts} <- read(rows) do
      {:ok, %{{place.chapter, place.tenant} => texts}}
    else
      {:ok, _} -> {:error, :unreadable}
      error -> error
    end
  end

  # Not judged again: a parser that refuses more than the one that admitted a text must
  # not stop governance from revoking it. Only what is approved is (`shown/2`).
  defp read(rows) do
    texts =
      for %{"document" => document, "status" => status, "version" => version} <- rows,
          into: %{} do
        {digest, proposal} = Approvals.proposal(document)
        {digest, %{proposal | status: Map.fetch!(@statuses, status), version: version}}
      end

    if map_size(texts) == length(rows), do: {:ok, texts}, else: {:error, :unreadable}
  rescue
    _ -> {:error, :unreadable}
  catch
    _ -> {:error, :unreadable}
  end

  defp shown(document, "approve"), do: DomainSpec.parse(document)
  defp shown(document, _), do: {:ok, DomainSpec.read(document)}

  @doc "Proposing the document in `json`."
  @spec propose(place(), binary()) :: {:ok, plan()} | {:error, term()}
  def propose(place, json) do
    with {:ok, spec} <- DomainSpec.parse(json) do
      {:ok,
       %{
         text: Text.render(spec),
         replaces: nil,
         path: "",
         params: %{"document" => DomainSpec.canonical(spec)},
         commands: [Approvals.propose(place.tenant, spec)]
       }}
    end
  end

  @doc "Taking `action` on `digest`, as the fetched state has it."
  @spec decide(place(), Approvals.state(), String.t(), String.t()) ::
          {:ok, plan()} | {:error, term()}
  def decide(place, state, digest, action) do
    texts = Approvals.texts(state, place.chapter, place.tenant)

    with {:ok, commands} <-
           Approvals.commands(state, place.chapter, place.tenant, digest, action),
         {:ok, spec} <- shown(texts[digest].document, action) do
      {:ok,
       %{
         text: Text.render(spec),
         replaces:
           Enum.find_value(commands, fn {_, p} -> p["digest"] != digest && texts[p["digest"]] end),
         path: "/#{Client.segment(digest)}/#{Client.segment(action)}",
         params: %{},
         commands: commands
       }}
    end
  end

  @doc "Signs and submits a plan the person confirmed."
  @spec sign(place(), plan(), Client.signer()) :: {:ok, map()} | {:error, term()}
  def sign(place, plan, signer) do
    Client.sign_batch(url(place, plan.path), signer, &expected?(&1, place, plan), plan.params)
  end

  defp expected?(cores, place, plan) do
    Enum.map(cores, &{&1["type"], &1["payload"]}) == plan.commands and
      Enum.all?(cores, &(&1["chapter_id"] == place.chapter))
  end

  defp url(place, path) do
    "#{place.base}/api/v1/chapters/#{Client.segment(place.chapter)}" <>
      "/tenants/#{Client.segment(place.tenant)}/specifications" <> path
  end
end
