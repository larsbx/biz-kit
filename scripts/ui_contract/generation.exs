defmodule BizKit.UI.Generation do
  @moduledoc """
  Pure packaging of generated application proposals. Source observations,
  catalog and canonical hash functions are host-trusted inputs. No artifact
  storage, code execution, proof acceptance, grants or catalog publication.
  """
  alias BizKit.UI.{Composition, GeneratedAgent}
  @hex ~r/\A[0-9a-f]{64}\z/
  @git ~r/\A[0-9a-f]{40}\z/
  @max_artifact 1_048_576
  @max_items 64

  def build(request, bytes, source, catalog, scope, hash)
      when is_map(request) and is_binary(bytes) and is_map(catalog) and is_function(hash, 1) do
    with true <- exact?(request, [:agent, :workspace, :proof_candidate]),
         true <- byte_size(bytes) in 1..@max_artifact,
         artifact = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower),
         true <- source?(source, artifact, scope),
         {:ok, agent} <- GeneratedAgent.candidate(request.agent, scope, hash),
         true <- agent.definition["artifact_digest"] == artifact,
         id = agent.definition["component_id"],
         false <- Map.has_key?(catalog, id),
         true <- bounded_proof?(request.proof_candidate),
         {:ok, blueprint} <- ProofBankCore.compile(request.proof_candidate),
         true <- blueprint.capabilities == [],
         draft = %{scope: scope, renderer: :agent_panel, effect: :offline_only,
                   inputs: %{"task" => :task_ref}, outputs: %{"candidate" => :agent_candidate_ref}},
         {:ok, plan} <- Composition.compile(request.workspace, Map.put(catalog, id, draft), scope),
         true <- contains?(plan.layout, id),
         {:ok, catalog_digest} <- digest(catalog, hash),
         body = %{version: 1, scope: scope, source: source, artifact_digest: artifact,
                  agent: agent, blueprint: blueprint, workspace: request.workspace,
                  plan: plan, catalog_digest: catalog_digest,
                  verification_state: :unverified, activation_state: :inert},
         {:ok, commitment} <- digest(body, hash) do
      {:ok, %{body: body, digest: commitment}}
    else
      _ -> {:error, :invalid_generation_candidate}
    end
  end
  def build(_, _, _, _, _, _), do: {:error, :invalid_generation_candidate}

  @doc """
  Rebuild against current trusted source/catalog and exact bytes. Match
  independently supplied checking receipts to every compiled obligation.
  Receipts are locators, not proof validation or publication authority.
  """
  def review_packet(package, request, bytes, source, catalog, scope, hash, receipts, policy)
      when is_map(package) and is_list(receipts) and is_map(policy) do
    with {:ok, ^package} <- build(request, bytes, source, catalog, scope, hash),
         true <- policy?(policy),
         true <- length(receipts) == length(package.body.blueprint.obligations),
         true <- Enum.all?(receipts, &receipt_shape?(&1, package, policy)),
         true <- unique?(Enum.map(receipts, & &1.obligation_id)),
         true <- unique?(Enum.map(receipts, & &1.evidence_digest)),
         true <- Enum.all?(package.body.blueprint.obligations, fn o ->
           Enum.any?(receipts, &(&1.obligation_id == o.id and &1.method == o.method))
         end) do
      {:ok, %{candidate_digest: package.digest, checking_receipts: Enum.sort_by(receipts, & &1.obligation_id),
              verification_state: :unverified, activation_state: :inert,
              status: :ready_for_independent_review}}
    else
      _ -> {:error, :generation_review_unavailable}
    end
  end
  def review_packet(_, _, _, _, _, _, _, _, _), do: {:error, :generation_review_unavailable}

  defp source?(s, artifact, scope) do
    exact?(s, [:repository, :commit, :tree, :artifact_digest, :scope, :producer_id]) and
      is_binary(s.repository) and byte_size(s.repository) in 1..256 and
      match?({_, _, _}, scope) and s.scope === scope and s.artifact_digest === artifact and
      matches?(@git, s.commit) and matches?(@git, s.tree) and identifier?(s.producer_id)
  end

  defp bounded_proof?(p) when is_map(p) do
    Enum.all?([:answers, :requirements, :obligations, :capabilities], fn k ->
      is_list(p[k]) and length(p[k]) <= @max_items
    end)
  end
  defp bounded_proof?(_), do: false

  defp policy?(p) do
    exact?(p, [:checker_id, :profile_digest, :policy_digest]) and identifier?(p.checker_id) and
      matches?(@hex, p.profile_digest) and matches?(@hex, p.policy_digest)
  end

  defp receipt_shape?(r, package, policy) do
    exact?(r, [:candidate_digest, :scope, :obligation_id, :method, :checker_id,
               :profile_digest, :policy_digest, :evidence_digest, :result]) and
      r.candidate_digest === package.digest and r.scope === package.body.scope and
      r.checker_id === policy.checker_id and r.checker_id != package.body.source.producer_id and
      r.profile_digest === policy.profile_digest and r.policy_digest === policy.policy_digest and
      matches?(@hex, r.evidence_digest) and identifier?(r.obligation_id) and
      r.method in [:lean, :quint, :conformance, :manual] and r.result === :pass
  end

  defp contains?(%{kind: :component, component: id}, id), do: true
  defp contains?(%{children: children}, id), do: Enum.any?(children, &contains?(&1, id))
  defp contains?(_, _), do: false
  defp exact?(m, keys), do: is_map(m) and MapSet.new(Map.keys(m)) == MapSet.new(keys)
  defp unique?(xs), do: length(xs) == length(Enum.uniq(xs))
  defp matches?(regex, v), do: is_binary(v) and Regex.match?(regex, v)
  defp identifier?(v), do: matches?(~r/\A[A-Za-z0-9][A-Za-z0-9._:-]{0,127}\z/, v)

  defp digest(value, hash) do
    case hash.(value) do
      <<_::256>> = d -> {:ok, d}
      _ -> :error
    end
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end
end
