defmodule CoopSubstrate.Halaqa.BuzzBridge do
  @moduledoc """
  Fail-closed boundary between signed Buzz collaboration events and the
  Halaqa/SANAD+ effect pipeline.

  This module is deliberately transport-neutral. Buzz supplies the signed
  collaboration input; this boundary derives a deterministic certificate and
  requires a durable pre-effect append before an adapter may execute.

  Silence is not permission: a fact that is absent or malformed refuses the
  proposal. Evidence, revocation and period facts that are merely unknown are
  reported as `:evidence_unresolved`, `:revocation_unresolved` and
  `:delegation_period_unresolved`, apart from facts known to fail
  (`:insufficient_evidence`, `:delegation_revoked`, `:delegation_not_in_force`).

  A delegation serves only the author it names (`to`), in the circle it was
  given for (`halaqa_id`), while `not_before <= now < expires_at`. Times are
  whole Unix seconds and `policy.now` is the caller's trusted clock, so
  resolution stays pure.

  A circle's policy says whether its members decide an effect together
  (`policy.consultation` is `"required"` or `"none"`). If they do, or if the
  proposal names an option anyway, the option must be open under
  `CoopSubstrate.Halaqa.Consultation`, and must name exactly this effect. The
  course is computed here, never read from the proposal, and again at commitment.

  A certificate records the facts the approval relied on, and its
  `resolution_hash` covers them. The hash is unkeyed: it detects a certificate
  whose fields no longer agree, not one forged as a whole.
  """

  alias CoopSubstrate.Canonical
  alias CoopSubstrate.Halaqa.Consultation

  # What the approval relied on, apart from the delegation itself.
  @claim [
    :author,
    :halaqa_id,
    :charter_hash,
    :epoch,
    :capability,
    :tool_sort,
    :evidence_grade
  ]

  @type certificate :: %{
          effect_id: String.t(),
          effect: map(),
          effect_hash: binary(),
          resolution_hash: binary(),
          author: String.t(),
          halaqa_id: String.t(),
          charter_hash: String.t(),
          epoch: integer(),
          capability: String.t(),
          tool_sort: String.t(),
          evidence_grade: integer(),
          min_evidence: integer(),
          delegation_id: String.t(),
          decision: map() | nil
        }

  @spec resolve(map()) :: {:admitted, certificate(), map()} | {:refused, atom(), map()}
  def resolve(input) when is_map(input) do
    with :ok <- validate(input),
         {:ok, decision} <- decided(input["option"], input["effect"], input),
         {:ok, certificate} <- certify(input, decision) do
      {:admitted, certificate, admitted_card(certificate)}
    else
      {:error, reason} -> {:refused, reason, refusal_card(input, reason)}
    end
  end

  @spec verify_effect(certificate(), map()) :: :ok | {:error, :effect_hash_mismatch}
  def verify_effect(certificate, effect) do
    if Canonical.hash!(effect) == certificate.effect_hash,
      do: :ok,
      else: {:error, :effect_hash_mismatch}
  end

  @doc """
  Check authority again, append the authorization commitment, then invoke the adapter.

  `authority` receives the delegation ID and returns the current
  `%{"delegation" => _, "policy" => _}`, with the current `"consultation"` where
  the members decide. It is read once, immediately before the append, and must
  still authorize everything the certificate records, so a delegation narrowed,
  expired or revoked after `resolve/1`, or an objection that arrived since,
  blocks the effect. The appended record carries the decision as it stood then.
  Closing the window between that read and the append is the ledger's
  job: `append` must reject a commitment whose authority changed in between.
  """
  @spec commit_and_execute(
          certificate(),
          (String.t() -> map() | term()),
          (map() -> term()),
          (map() -> term())
        ) :: term()
  def commit_and_execute(certificate, authority, append, execute)
      when is_function(authority, 1) and is_function(append, 1) and is_function(execute, 1) do
    with :ok <- verify_effect(certificate, certificate.effect),
         :ok <- verify_resolution(certificate),
         current = authority.(certificate.delegation_id),
         :ok <- reauthorize(certificate, current),
         {:ok, decision} <- decided(certificate.decision["option"], certificate.effect, current),
         :ok <- append.(%{kind: :pre_effect, certificate: certificate, decision: decision}) do
      execute.(certificate.effect)
    end
  end

  defp verify_resolution(certificate) do
    if resolution_hash(certificate) == {:ok, certificate.resolution_hash},
      do: :ok,
      else: {:error, :resolution_hash_mismatch}
  end

  defp reauthorize(certificate, %{"delegation" => %{} = delegation} = current) do
    if same_text?(certificate.delegation_id, delegation["id"]),
      do: authorize(facts(certificate, @claim), delegation, policy(current)),
      else: {:error, :delegation_mismatch}
  end

  defp reauthorize(_certificate, _current), do: {:error, :missing_delegation}

  # What the circle decided about this effect, from its current records. An option
  # is checked whenever one is named, so a circle that stops requiring
  # consultation does not release an effect its members were deciding.
  defp decided(option, effect, current) do
    case {policy(current)["consultation"], option} do
      {"none", nil} -> {:ok, nil}
      {"required", nil} -> {:error, :decision_missing}
      {mode, option} when mode in ["none", "required"] -> decide(option, effect, current)
      _ -> {:error, :consultation_unresolved}
    end
  end

  defp decide(option, effect, current) do
    with {:ok, decision} <- Consultation.decide(current["consultation"], option) do
      if current["consultation"]["inquiry"]["options"][option]["effect"] === effect,
        do: {:ok, decision},
        else: {:error, :decision_effect_mismatch}
    end
  end

  @doc "Reserve one effect identity, rejecting same-id/different-byte replay."
  @spec reserve(certificate(), map()) :: {:execute | :duplicate, map()} | {:error, atom()}
  def reserve(certificate, state) do
    case Map.fetch(state, certificate.effect_id) do
      :error -> {:execute, Map.put(state, certificate.effect_id, certificate.effect_hash)}
      {:ok, hash} when hash == certificate.effect_hash -> {:duplicate, state}
      {:ok, _other} -> {:error, :idempotency_conflict}
    end
  end

  @doc "Rebuild a disposable Buzz view without modifying canonical ledger input."
  def rebuild_projection(ledger, cards),
    do: %{ledger: ledger, cards: Enum.sort_by(cards, & &1["event_id"])}

  @spec delegate(map(), map()) :: {:ok, map()} | {:error, atom()}
  def delegate(input, child) do
    delegation = input["delegation"] || %{}
    child_class = child["class"]
    child_purpose = child["purpose"] || delegation["purpose"]

    cond do
      delegation["may_delegate"] != true ->
        {:error, :delegation_not_permitted}

      child_class not in (delegation["recipient_classes"] || []) ->
        {:error, :recipient_class_not_allowed}

      not is_integer(delegation["remaining_depth"]) or delegation["remaining_depth"] <= 0 ->
        {:error, :delegation_depth_exhausted}

      not purpose_within?(child_purpose, delegation["purpose"]) ->
        {:error, :purpose_amplification}

      true ->
        {:ok,
         %{
           "class" => child_class,
           "purpose" => child_purpose,
           "remaining_depth" => delegation["remaining_depth"] - 1,
           "parent_delegation_id" => delegation["id"]
         }}
    end
  end

  @spec apply_revocation([certificate()], String.t()) :: [certificate()]
  def apply_revocation(committed, _delegation_id), do: committed

  @spec invoke(map()) :: {:ok, map()} | {:error, atom()}
  def invoke(%{"orchestrator" => actor, "target" => actor}),
    do: {:error, :actor_separation_required}

  def invoke(
        %{"orchestrator" => orchestrator, "target" => target, "signatures" => signatures} =
          invocation
      )
      when orchestrator != target and is_list(signatures) and length(signatures) >= 2,
      do: {:ok, invocation}

  def invoke(_), do: {:error, :independent_signatures_required}

  defp validate(input) do
    with :ok <- identity(input),
         :ok <- authorize(input, input["delegation"], policy(input)),
         do: complete(input)
  end

  # Whether the delegation and policy authorize the claim. Checked at resolution
  # against the proposal, and at commitment against the certificate.
  defp authorize(claim, delegation, policy) do
    with :ok <- standing(claim, delegation, policy), do: scope(claim, delegation, policy)
  end

  defp policy(%{"policy" => %{} = policy}), do: policy
  defp policy(_), do: %{}

  # Who proposes, and under whose delegation.
  defp identity(input) do
    cond do
      input["author_signature_valid"] != true ->
        {:error, :invalid_author_signature}

      input["member"] != true ->
        {:error, :not_member}

      not is_map(input["delegation"]) ->
        {:error, :missing_delegation}

      not match?(%{"attestation" => %{"type" => "TypedAttestation"}}, input) ->
        {:error, :invalid_attestation}

      true ->
        :ok
    end
  end

  # The delegation is the author's, and in force here and now.
  defp standing(claim, delegation, policy) do
    cond do
      not same_text?(claim["author"], delegation["to"]) ->
        {:error, :delegate_mismatch}

      delegation["active"] != true ->
        {:error, :inactive_delegation}

      delegation["revoked"] == true ->
        {:error, :delegation_revoked}

      delegation["revoked"] != false ->
        {:error, :revocation_unresolved}

      context_mismatch?(claim, policy) ->
        {:error, :context_mismatch}

      not same_text?(claim["halaqa_id"], delegation["halaqa_id"]) ->
        {:error, :delegation_context_mismatch}

      not Enum.all?(period(delegation, policy), &is_integer/1) ->
        {:error, :delegation_period_unresolved}

      not in_force?(period(delegation, policy)) ->
        {:error, :delegation_not_in_force}

      true ->
        :ok
    end
  end

  # What the delegation and policy allow.
  defp scope(claim, delegation, policy) do
    cond do
      not listed?(claim["capability"], delegation["capabilities"]) ->
        {:error, :capability_not_delegated}

      not (is_integer(claim["evidence_grade"]) and is_integer(policy["min_evidence"])) ->
        {:error, :evidence_unresolved}

      claim["evidence_grade"] < policy["min_evidence"] ->
        {:error, :insufficient_evidence}

      not listed?(claim["tool_sort"], policy["allowed_tools"]) ->
        {:error, :tool_not_allowed}

      not listed?(claim["tool_sort"], delegation["tools"]) ->
        {:error, :tool_not_delegated}

      not listed?(delegation["delegate_class"], delegation["recipient_classes"]) ->
        {:error, :recipient_class_not_allowed}

      delegation["basis"] not in ["constitutive", "inherited"] ->
        {:error, :unknown_delegation_basis}

      delegation["basis"] == "constitutive" and not text?(delegation["office_ref"]) ->
        {:error, :missing_office_provenance}

      delegation["basis"] == "inherited" and
          not purpose_within?(delegation["purpose"], delegation["parent_purpose"]) ->
        {:error, :purpose_amplification}

      true ->
        :ok
    end
  end

  defp complete(input) do
    if text?(input["event_id"]) and text?(input["delegation"]["id"]) and is_map(input["effect"]),
      do: :ok,
      else: {:error, :incomplete_proposal}
  end

  defp context_mismatch?(claim, policy) do
    not (text?(claim["halaqa_id"]) and text?(claim["charter_hash"]) and
           is_integer(claim["epoch"]) and
           claim["charter_hash"] == policy["current_charter_hash"] and
           claim["epoch"] === policy["current_epoch"])
  end

  defp period(delegation, policy),
    do: [delegation["not_before"], policy["now"], delegation["expires_at"]]

  defp in_force?([not_before, now, expires_at]), do: not_before <= now and now < expires_at

  defp certify(input, decision) do
    claim = Map.new(@claim, &{&1, input[Atom.to_string(&1)]})

    with {:ok, effect_hash} <- Canonical.hash(input["effect"]),
         certificate =
           Map.merge(claim, %{
             effect_id: input["event_id"],
             effect: input["effect"],
             effect_hash: effect_hash,
             min_evidence: input["policy"]["min_evidence"],
             delegation_id: input["delegation"]["id"],
             decision: decision
           }),
         {:ok, resolution_hash} <- resolution_hash(certificate) do
      {:ok, Map.put(certificate, :resolution_hash, resolution_hash)}
    else
      {:error, _} -> {:error, :unencodable_proposal}
    end
  end

  defp resolution_hash(certificate) do
    certificate
    |> facts([:effect_id, :min_evidence, :delegation_id, :decision | @claim])
    |> Map.put("effect_hash", {:bytes, certificate.effect_hash})
    |> Canonical.hash()
  end

  defp facts(certificate, fields),
    do: Map.new(fields, &{Atom.to_string(&1), Map.fetch!(certificate, &1)})

  defp admitted_card(certificate) do
    %{
      "kind" => "admitted",
      "event_id" => certificate.effect_id,
      "halaqa_id" => certificate.halaqa_id,
      "resolution_hash" => Base.encode16(certificate.resolution_hash, case: :lower),
      "effect_hash" => Base.encode16(certificate.effect_hash, case: :lower)
    }
  end

  defp refusal_card(input, reason) do
    %{
      "kind" => "refused",
      "event_id" => input["event_id"],
      "halaqa_id" => input["halaqa_id"],
      "reason" => Atom.to_string(reason)
    }
  end

  defp purpose_within?(same, same), do: text?(same)

  defp purpose_within?(child, parent) when is_binary(child) and is_binary(parent) do
    case String.split(parent, "*", parts: 2) do
      [prefix, ""] -> String.starts_with?(child, prefix)
      _ -> false
    end
  end

  defp purpose_within?(_, _), do: false
  defp listed?(value, allowed), do: text?(value) and is_list(allowed) and value in allowed
  defp same_text?(left, right), do: text?(left) and left == right
  defp text?(value), do: is_binary(value) and value != ""
end
