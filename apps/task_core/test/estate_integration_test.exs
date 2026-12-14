defmodule TaskCore.EstateIntegrationTest do
  use ExUnit.Case, async: true

  alias TaskCore.{Blueprint, TaskLifecycle, Workflow}
  alias TaskCore.Blueprint.ReadinessContract

  @root Path.expand("../priv/estate_integration", __DIR__)

  defp bytes(name), do: File.read!(Path.join(@root, name))
  defp json(name), do: :json.decode(bytes(name))
  defp hash(name), do: :crypto.hash(:sha256, bytes(name))
  defp hex(name), do: Base.encode16(hash(name), case: :lower)

  defp plan do
    doc = json("blueprint.json")
    {:ok, normal} = Blueprint.normalize(doc)
    {:ok, workflow} = Blueprint.workflow(normal, "master", "integration-v1")
    ids = Map.new(workflow["tasks"], &{&1["id"], "fixture-" <> &1["id"]})

    {:ok, tasks} =
      Workflow.plan(normal, "master", "integration-v1", ids, {TaskLifecycle, 1})

    {normal, workflow, tasks}
  end

  test "retained bytes, source SOP and all milestone edges agree with upstream programme" do
    pin = json("source-pin.json")
    assert pin["repository"] == "larsbx/estate-governance"

    for {name, spec} <- pin["files"] do
      assert spec["sha256"] == hex(name)
      assert spec["path"] == "policy/integration/" <> name
    end

    {normal, workflow, tasks} = plan()
    assert normal["project"]["key"] == "estate-integration"
    source = Map.new(json("programme.json")["tasks"], &{&1["id"], &1})
    assert MapSet.new(Map.keys(source)) == MapSet.new(Enum.map(tasks, & &1["id"]))
    assert length(tasks) == 12

    Enum.reduce(tasks, MapSet.new(), fn task, seen ->
      row = source[task["id"]]
      deps = Enum.sort(Enum.map(row["depends_on"], &("fixture-" <> &1)))
      assert task["predecessor_ids"] == deps
      assert MapSet.subset?(MapSet.new(deps), seen)
      assert task["state"] == "inbox"
      assert row["status"] == "planned"

      assert task["definition_of_done"] ==
               Enum.map(row["checks"], &%{"id" => &1["id"], "description" => &1["claim"]})

      assert task["artifact_requirements"] == ~w(evidence_protocol programme workflow_manifest)
      MapSet.put(seen, task["task_id"])
    end)

    contract = workflow["readiness_contract"]
    assert contract["sop_digest"] == hex("SOP.md")

    assert contract["input_digests"] == %{
             "programme" => hex("programme.json"),
             "evidence_protocol" => hex("evidence-protocol.md")
           }

    bound = ReadinessContract.bind(contract, {:bytes, hash("blueprint.json")})

    payload = %{
      "sop_digest" => {:bytes, hash("SOP.md")},
      "sop_version" => "1.0.0",
      "artifact_requirements" => %{
        "programme" => {:bytes, hash("programme.json")},
        "evidence_protocol" => {:bytes, hash("evidence-protocol.md")},
        "workflow_manifest" => {:bytes, hash("blueprint.json")}
      }
    }

    assert :ok == ReadinessContract.check(bound, payload)

    for key <- Map.keys(payload["artifact_requirements"]) do
      changed = put_in(payload, ["artifact_requirements", key], {:bytes, <<0::256>>})
      assert {:error, :blueprint_readiness_contract_mismatch} = ReadinessContract.check(bound, changed)
    end
  end

  test "unknown, cyclic or incomplete readiness dependencies cannot normalize" do
    doc = json("blueprint.json")
    tasks = ["roadmaps", Access.at(0), "workflows", Access.at(0), "tasks"]

    assert {:error, _} =
             Blueprint.normalize(update_in(doc, tasks ++ [Access.at(0), "depends_on"], fn _ ->
               ["unknown-milestone"]
             end))

    assert {:error, _} =
             Blueprint.normalize(update_in(doc, tasks ++ [Access.at(0), "depends_on"], fn _ ->
               ["rollout"]
             end))

    assert {:error, _} =
             Blueprint.normalize(update_in(doc, tasks ++ [Access.at(0), "artifact_requirements"], fn _ ->
               ["programme", "workflow_manifest"]
             end))
  end
end
