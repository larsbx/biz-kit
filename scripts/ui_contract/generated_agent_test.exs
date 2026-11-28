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

  defmodule Adapter do
    @behaviour AgentCore.ExecutionPort
    def launch(_, _, _), do: raise("preview must never launch")
    def poll(_), do: raise("preview must never poll")
    def cancel(_, _), do: raise("preview must never cancel")
  end

  test "reviewed definition binds real AgentCore preflight without returning runtime secrets" do
    manifest = %{"id" => "profile1", "version" => 1,
      "adapter_module" => Atom.to_string(Adapter),
      "parameters" => %{"capabilities" => %{"features" => ["text"],
        "data_classes" => ["internal"], "regions" => ["local"],
        "max_duration_ms" => 30_000, "max_output_bytes" => 4096}}}
    registry = %{"profile1" => %{id: "profile1", approved: true, adapter: Adapter, manifest: manifest}}
    profile_digest = hash(manifest)
    {:ok, c} = draft(%{@definition | "profile_digest" => Base.encode16(profile_digest, case: :lower)})
    req = %{"features" => ["text"], "data_classes" => ["internal"], "region" => "local",
      "max_duration_ms" => 30_000, "max_output_bytes" => 4096}
    run = %{run_id: "run1", intent_event_id: "intent1",
      ticket: %{"chapter_id" => "chapter", "tenant_id" => "tenant", "project_id" => "project",
        "task_id" => "task1", "task_version" => 1, "source_event_id" => "event1",
        "definition_digest" => String.duplicate("e", 64)},
      execution_profile_id: "profile1", execution_profile_digest: {:bytes, profile_digest},
      max_duration_ms: 30_000, max_output_bytes: 4096}
    preview = fn r, reg, requirements ->
      GeneratedAgent.preflight_preview(c, review(c), @scope, r, reg, requirements, &hash/1, &hash/1)
    end
    assert {:ok, %{effect: :offline_only, run_id: "run1", execution_profile_id: "profile1"}} = preview.(run, registry, req)
    for changed <- [put_in(run, [:ticket, "task_id"], "other"),
      %{run | execution_profile_digest: {:bytes, <<0::256>>}},
      %{run | execution_profile_id: "other"}] do
      assert {:error, :generated_agent_preflight_unavailable} = preview.(changed, registry, req)
    end
    assert {:error, :generated_agent_preflight_unavailable} = preview.(run, put_in(registry, ["profile1", :approved], false), req)
    assert {:error, :generated_agent_preflight_unavailable} = preview.(run, registry, %{req | "features" => ["tool_calls"]})
    assert {:error, :generated_agent_preflight_unavailable} = preview.(run, registry, %{req | "max_duration_ms" => 40_000})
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
