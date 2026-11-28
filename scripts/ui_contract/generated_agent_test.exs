ExUnit.start()
defmodule BizKit.UI.GeneratedAgentTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.{GeneratedAgent, AgentPilot, Composition}
  @scope {"chapter", "tenant", "project"}
  @definition %{"version" => 1, "component_id" => "agent.procurement",
    "scope" => ["chapter", "tenant", "project"], "task_id" => "task1",
    "artifact_digest" => String.duplicate("a", 64), "profile_id" => "profile1",
    "profile_digest" => String.duplicate("b", 64), "requested_features" => ["text"]}
  # Test-only hash; production must supply its canonical manifest hash.
  defp hash(d), do: :crypto.hash(:sha256, :erlang.term_to_binary(d, [:deterministic]))
  defp draft(d \\ @definition), do: GeneratedAgent.candidate(d, @scope, &hash/1)
  defp review(c), do: %{digest: c.digest, scope: @scope, status: :approved, purpose: :presentation_only}

  test "generated candidate cannot compose before exact independent presentation review" do
    assert {:ok, c} = draft()
    assert c.status == :draft
    assert {:error, :generated_agent_unavailable} = GeneratedAgent.catalog_entry(c, nil, @scope, &hash/1)
    assert {:ok, {id, entry}} = GeneratedAgent.catalog_entry(c, review(c), @scope, &hash/1)
    assert entry.effect == :offline_only
    assert entry.outputs == %{"candidate" => :agent_candidate_ref}
    reviewer = %{scope: @scope, renderer: :detail, effect: :offline_only,
      inputs: %{"candidate" => :agent_candidate_ref}, outputs: %{}}
    spec = %{version: 1, layout: %{kind: :grid, children: [
      %{kind: :component, id: "agent", component: id},
      %{kind: :component, id: "review", component: "review.candidate"}]},
      connections: [%{from: {"agent", "candidate"}, to: {"review", "candidate"}}]}
    assert {:ok, %{effect: :offline_only}} = Composition.compile(spec, %{id => entry, "review.candidate" => reviewer}, @scope)
    assert {:error, :invalid_workspace} = Composition.compile(spec, %{"review.candidate" => reviewer}, @scope)
  end

  test "artifact, profile, task, scope, and feature substitutions refuse old review" do
    {:ok, c} = draft()
    for {key, value} <- [{"artifact_digest", String.duplicate("c", 64)},
      {"profile_digest", String.duplicate("d", 64)}, {"profile_id", "other"},
      {"task_id", "other"}, {"requested_features", ["tool_calls"]},
      {"scope", ["chapter", "tenant", "other"]}] do
      changed = put_in(c, [:definition, key], value)
      assert {:error, :generated_agent_unavailable} =
        GeneratedAgent.catalog_entry(changed, review(c), @scope, &hash/1)
    end
    assert {:error, :generated_agent_unavailable} =
      GeneratedAgent.catalog_entry(c, %{review(c) | status: :revoked}, @scope, &hash/1)
    assert {:error, :generated_agent_unavailable} =
      GeneratedAgent.catalog_entry(c, %{review(c) | purpose: :execution}, @scope, &hash/1)
  end

  test "closed definition rejects self approval, code, grants, and arbitrary ports" do
    for key <- ~w(approved code grants endpoint adapter_module ports) do
      assert {:error, :invalid_generated_agent} = draft(Map.put(@definition, key, true))
    end
    assert {:error, :invalid_generated_agent} = draft(%{@definition | "requested_features" => ["text", "text"]})
    assert {:error, :invalid_generated_agent} = GeneratedAgent.candidate(@definition, @scope, fn _ -> "bad" end)
  end

  test "run intent descriptors correspond to actual TaskCore registry, with no authority inputs" do
    assert {:ok, r} = AgentPilot.command("TaskAgentRunRequestedV1")
    assert Enum.all?(r.fields, fn {_, f} -> f.mode == :context end)
    assert map_size(r.fields) == 16
    assert {:ok, c} = AgentPilot.command("TaskAgentRunCancelledV1")
    assert c.fields["reason"].mode == :input
    assert c.fields["expected_run_version"].mode == :context
    assert {:error, :unmapped_command} = AgentPilot.command("launch")
  end
end
