ExUnit.start()

defmodule BizKit.UI.GenerationTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.Generation
  @scope {"c", "t", "p"}
  @artifact "generated agent artifact; never evaluated"
  @artifact_digest Base.encode16(:crypto.hash(:sha256, @artifact), case: :lower)
  @source %{repository: "larsbx/biz-kit", commit: String.duplicate("a", 40),
            tree: String.duplicate("b", 40), artifact_digest: @artifact_digest,
            scope: @scope, producer_id: "generator"}
  @policy %{checker_id: "independent", profile_digest: String.duplicate("c", 64),
            policy_digest: String.duplicate("d", 64)}

  defp hash(d), do: :crypto.hash(:sha256, :erlang.term_to_binary(d, [:deterministic]))
  defp request do
    %{agent: %{"version" => 1, "component_id" => "agent.procurement", "scope" => ["c", "t", "p"],
       "task_id" => "task", "artifact_digest" => @artifact_digest, "profile_id" => "profile",
       "profile_digest" => String.duplicate("e", 64), "requested_features" => ["text"]},
      workspace: %{version: 1, layout: %{kind: :component, id: "agent", component: "agent.procurement"},
                   connections: []},
      proof_candidate: %{id: "application", revision: 1, title: "Procurement", idea: "Inert candidate",
        answers: [%{id: "a", question: "Boundary?", answer: "Review before purchase"}],
        requirements: [%{id: "r", statement: "No implicit authority", kind: :invariant, answer_ids: ["a"]}],
        obligations: [%{id: "o1", claim: "Inert composition", method: :lean, requirement_ids: ["r"]},
                      %{id: "o2", claim: "Decoder correspondence", method: :conformance, requirement_ids: ["r"]}],
        capabilities: []}}
  end

  defp build(r \\ request(), bytes \\ @artifact, source \\ @source, catalog \\ %{}),
    do: Generation.build(r, bytes, source, catalog, @scope, &hash/1)

  defp receipts(p) do
    Enum.map(p.body.blueprint.obligations, fn o ->
      Map.merge(@policy, %{candidate_digest: p.digest, scope: @scope, obligation_id: o.id,
        method: o.method, result: :pass, evidence_digest: Base.encode16(hash(o), case: :lower)})
    end)
  end

  defp packet(p, rs, policy \\ @policy, r \\ request(), bytes \\ @artifact, source \\ @source, catalog \\ %{}),
    do: Generation.review_packet(p, r, bytes, source, catalog, @scope, &hash/1, rs, policy)

  test "actual ProofBank blueprint and composable plan stay inert and unverified" do
    assert {:ok, p} = build()
    assert {:ok, ^p} = build()
    assert {:ok, blueprint} = ProofBankCore.compile(request().proof_candidate)
    assert p.body.blueprint == blueprint
    assert p.body.plan.effect == :offline_only
    assert p.body.agent.status == :draft
    assert {:ok, review} = packet(p, receipts(p))
    assert review.status == :ready_for_independent_review
    assert review.verification_state == :unverified and review.activation_state == :inert
  end

  test "source, bytes, scope, catalog and specification are committed" do
    {:ok, p} = build()
    rs = receipts(p)
    assert {:error, :invalid_generation_candidate} = build(request(), @artifact <> "changed")
    assert {:error, :invalid_generation_candidate} =
      build(request(), @artifact, %{@source | scope: {"c", "t", "other"}})
    assert {:error, :generation_review_unavailable} =
      packet(p, rs, @policy, request(), @artifact, %{@source | commit: String.duplicate("f", 40)})
    changed = put_in(request(), [:proof_candidate, :title], "Other")
    assert {:error, :generation_review_unavailable} = packet(p, rs, @policy, changed)
    assert {:error, :generation_review_unavailable} =
      packet(p, rs, @policy, request(), @artifact, @source, %{"unrelated" => %{}})
    assert {:error, :invalid_generation_candidate} = build(request(), @artifact, @source, %{"agent.procurement" => %{}})
  end

  test "exact obligation coverage and independent checker identity are required" do
    {:ok, p} = build()
    [a, b] = receipts(p)
    for bad <- [[], [a], [a, a], [%{a | method: :manual}, b],
                [%{a | result: :fail}, b], [%{a | candidate_digest: <<0::256>>}, b],
                [%{a | policy_digest: String.duplicate("f", 64)}, b],
                [%{a | evidence_digest: b.evidence_digest}, b]] do
      assert {:error, :generation_review_unavailable} = packet(p, bad)
    end
    self = %{@policy | checker_id: "generator"}
    assert {:error, :generation_review_unavailable} =
      packet(p, [%{a | checker_id: "generator"}, %{b | checker_id: "generator"}], self)
  end

  test "generated grants and missing proof coverage refuse" do
    r = request()
    assert {:error, :invalid_generation_candidate} =
      build(put_in(r, [:proof_candidate, :capabilities], ["purchase.write"]))
    assert {:error, :invalid_generation_candidate} =
      build(put_in(r, [:proof_candidate, :obligations], []))
    assert {:error, :invalid_generation_candidate} = build(Map.put(r, :approved, true))
  end
  test "custody reconstruction commits the full actual generation package using canonical encoding" do
    reader = fn
      "operator", @scope, "receipt" -> {:ok, @artifact}
      _, _, _ -> {:error, :no_grant}
    end
    hash = &BizKit.UI.GenerationCanonical.hash!/1
    assert {:ok, %{package: p, artifact_receipt: "receipt"}} =
      BizKit.UI.GenerationCustody.build_from(request(), @source, %{}, @scope, "operator", "receipt", reader, hash)
    assert {:ok, ^p} = Generation.build(request(), @artifact, @source, %{}, @scope, hash)
    assert {:error, :generation_custody_unavailable} =
      BizKit.UI.GenerationCustody.build_from(request(), @source, %{}, @scope, "agent", "receipt", reader, hash)
  end
  test "checking evidence is independently rehashed before forming inert review packet" do
    alias BizKit.UI.{GenerationCustody, GenerationCanonical}
    hash = &GenerationCanonical.hash!/1
    evidence = %{"r1" => "checker evidence one", "r2" => "checker evidence two"}
    read = fn
      "operator", @scope, "artifact" -> {:ok, @artifact}
      "operator", @scope, id -> Map.fetch(evidence, id)
      _, _, _ -> {:error, :no_grant}
    end
    assert {:ok, bound} = GenerationCustody.build_from(request(), @source, %{}, @scope, "operator", "artifact", read, hash)
    locators = %{"o1" => "r1", "o2" => "r2"}
    rs = Enum.map(receipts(bound.package), fn r ->
      bytes = evidence[locators[r.obligation_id]]
      %{r | evidence_digest: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)}
    end)
    review = fn reader, locs ->
      GenerationCustody.review_from(bound, request(), @source, %{}, @scope, "operator", reader, hash, rs, @policy, locs)
    end
    assert {:ok, %{packet: %{verification_state: :unverified, activation_state: :inert}}} = review.(read, locators)
    assert {:error, :generation_custody_unavailable} = review.(read, %{"o1" => "r2", "o2" => "r1"})
    assert {:error, :generation_custody_unavailable} = review.(read, %{"o1" => "r1"})
    assert {:error, :generation_custody_unavailable} = review.(read, %{"o1" => "r1", "o2" => "r1"})
    assert {:error, :generation_custody_unavailable} =
      review.(fn p, s, id -> if id == "r2", do: {:error, :no_grant}, else: read.(p, s, id) end, locators)
  end
end
