defmodule ProofBankCore.Approvals do
  @moduledoc """
  Signed approval of written specifications, as a domain on the ledger
  (docs/architecture/2026-12-23-specification-approvals.md). Its own rules, A1-A6, are
  such a specification: priv/spec/approvals.json.

    * `SpecificationProposedV1` carries the document itself, in its one spelling
      (`DomainSpec.canonical/1`). Its digest, id and revision are read from it, never
      stated beside it.
    * `SpecificationDecidedV1` names a digest and moves it: `approve` or `reject` a
      proposal, `revoke` an approval, at the version the signer saw.

  Both are signed by a declared governance key. A document is parsed when it is
  proposed and not again: a later parser that refuses more leaves the ledger readable.

  `commands/5` gives a person what to sign; `approved/4` is what
  anything that acts on a specification asks first. It names nothing of the core, which
  it joins in the slot `:specifications`.
  """

  alias ProofBankCore.DomainSpec

  @proposed "SpecificationProposedV1"
  @decided "SpecificationDecidedV1"

  # The ledger keeps a document for good, and every node keeps it in memory.
  @max_bytes 65_536

  @moves %{
    "approve" => {:PROPOSED, :APPROVED},
    "reject" => {:PROPOSED, :REJECTED},
    "revoke" => {:APPROVED, :REVOKED}
  }

  @type digest :: String.t()
  @type record :: %{
          spec_id: String.t(),
          revision: pos_integer(),
          document: binary(),
          status: :PROPOSED | :APPROVED | :REJECTED | :REVOKED,
          version: non_neg_integer()
        }
  @type state :: %{{chapter :: String.t(), tenant :: String.t()} => %{digest() => record()}}
  @type command :: {type :: String.t(), payload :: map()}

  # -- the domain port ----------------------------------------------------------------

  def event_types do
    %{
      @proposed => spec(%{"tenant_id" => :string, "document" => :string}),
      @decided =>
        spec(%{
          "tenant_id" => :string,
          "digest" => :string,
          "action" => :string,
          "expected_version" => :int
        })
    }
  end

  defp spec(required),
    do: %{
      required_roles: ["governance"],
      disclosure_class: :own_data,
      stream: {:payload_field, "specifications", "tenant_id"},
      payload: %{required: required, optional: %{}}
    }

  def init, do: %{}

  @doc "`:ok` when the event may be appended to a gate holding `role_keys` and `specifications`."
  def check(env, view) do
    with :ok <- governance(env, view.role_keys),
         :ok <- well_formed(env),
         {:ok, _} <- admit(env, view.specifications),
         do: :ok
  end

  @doc "The approvals after an admitted event."
  def fold(env, view) do
    {:ok, state} = admit(env, view.specifications)
    state
  end

  defp governance(%{chapter_id: chapter, signers: [signer]}, role_keys) do
    if Map.get(role_keys[{chapter, "governance"}] || %{}, signer.key_id) == signer.pubkey,
      do: :ok,
      else: {:error, :specification_governance_not_declared}
  end

  defp governance(_, _), do: {:error, :specification_governance_not_declared}

  defp well_formed(%{type: @proposed, payload: %{"document" => document}}) do
    with true <- byte_size(document) <= @max_bytes || {:error, :specification_too_large},
         {:ok, spec} <- DomainSpec.parse(document),
         true <- DomainSpec.canonical(spec) == document || {:error, :specification_not_canonical} do
      :ok
    else
      {:error, {at, why}} -> {:error, {:malformed_specification, at, why}}
      refusal -> refusal
    end
  end

  defp well_formed(_), do: :ok

  defp admit(%{type: @proposed, chapter_id: chapter, payload: p}, state) do
    texts = texts(state, chapter, p["tenant_id"])
    {digest, %{spec_id: id, revision: revision} = proposal} = proposal(p["document"])
    same_spec = for {_, %{spec_id: ^id} = record} <- texts, do: record

    cond do
      Map.has_key?(texts, digest) ->
        {:error, :specification_already_proposed}

      Enum.any?(same_spec, &(&1.status == :PROPOSED)) ->
        {:error, :specification_proposal_open}

      Enum.any?(same_spec, &(&1.revision == revision)) ->
        {:error, :specification_revision_used}

      true ->
        {:ok, put(state, chapter, p["tenant_id"], digest, proposal)}
    end
  end

  defp admit(%{type: @decided, chapter_id: chapter, payload: p}, state) do
    texts = texts(state, chapter, p["tenant_id"])

    with {:ok, {from, to}} <- fetch(@moves, p["action"], :unknown_specification_action),
         {:ok, record} <- fetch(texts, p["digest"], :unknown_specification),
         true <- record.version == p["expected_version"] || {:error, :stale_version},
         true <- record.status == from || {:error, {:specification_is, record.status}},
         true <-
           (to != :APPROVED or current(texts, record.spec_id) == nil) ||
             {:error, :another_revision_approved} do
      record = %{record | status: to, version: record.version + 1}
      {:ok, put(state, chapter, p["tenant_id"], p["digest"], record)}
    end
  end

  # -- what a person signs --------------------------------------------------------------

  @doc "The command that proposes a parsed document."
  @spec propose(String.t(), DomainSpec.t()) :: command()
  def propose(tenant, spec),
    do: {@proposed, %{"tenant_id" => tenant, "document" => DomainSpec.canonical(spec)}}

  @doc """
  The commands that take `action` on `digest`, to be signed in order as one batch.

  Approving while another revision is approved revokes that one first, so that at no
  moment are two texts approved, or none. The text to read before is `DomainSpec.Text.render/1`
  of the document.
  """
  @spec commands(state(), String.t(), String.t(), digest(), String.t()) ::
          {:ok, [command()]} | {:error, term()}
  def commands(state, chapter, tenant, digest, action) do
    texts = texts(state, chapter, tenant)

    with {:ok, {from, to}} <- fetch(@moves, action, :unknown_specification_action),
         {:ok, record} <- fetch(texts, digest, :unknown_specification),
         true <- record.status == from || {:error, {:specification_is, record.status}} do
      replaced = if to == :APPROVED, do: current(texts, record.spec_id)
      revoke = if replaced, do: [decide(tenant, replaced, "revoke", texts[replaced].version)]
      {:ok, List.wrap(revoke) ++ [decide(tenant, digest, action, record.version)]}
    end
  end

  @doc "The command that takes `action` on `digest` as seen at `version`."
  @spec decide(String.t(), digest(), String.t(), non_neg_integer()) :: command()
  def decide(tenant, digest, action, version) do
    {@decided,
     %{
       "tenant_id" => tenant,
       "digest" => digest,
       "action" => action,
       "expected_version" => version
     }}
  end

  # -- what the ledger says ------------------------------------------------------------

  @doc "The approved document with this digest, or why it may not be acted on."
  @spec approved(state(), String.t(), String.t(), digest()) ::
          {:ok, DomainSpec.t()} | {:error, :unknown_specification | {:specification_is, atom()}}
  def approved(state, chapter, tenant, digest) do
    with {:ok, record} <- fetch(texts(state, chapter, tenant), digest, :unknown_specification) do
      if record.status == :APPROVED,
        do: {:ok, DomainSpec.read(record.document)},
        else: {:error, {:specification_is, record.status}}
    end
  end

  @doc "What a document is when it is first proposed, by its digest."
  @spec proposal(binary()) :: {digest(), record()}
  def proposal(document) do
    %{"id" => id, "revision" => revision} = spec = DomainSpec.read(document)

    {DomainSpec.digest(spec),
     %{spec_id: id, revision: revision, document: document, status: :PROPOSED, version: 0}}
  end

  @doc "A tenant's specifications by digest: every text ever proposed."
  @spec texts(state(), String.t(), String.t()) :: %{digest() => record()}
  def texts(state, chapter, tenant), do: Map.get(state, {chapter, tenant}, %{})

  # -- helpers -------------------------------------------------------------------------

  defp current(texts, spec_id) do
    Enum.find_value(texts, fn {digest, record} ->
      if record.spec_id == spec_id and record.status == :APPROVED, do: digest
    end)
  end

  defp put(state, chapter, tenant, digest, record) do
    texts = state |> texts(chapter, tenant) |> Map.put(digest, record)
    Map.put(state, {chapter, tenant}, texts)
  end

  defp fetch(map, key, missing) do
    with :error <- Map.fetch(map, key), do: {:error, missing}
  end
end
