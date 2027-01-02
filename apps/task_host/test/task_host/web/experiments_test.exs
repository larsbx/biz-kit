defmodule TaskHost.Web.ExperimentsTest do
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal
  alias CoopSubstrate.{Crypto, Log}

  setup do
    providers!()
    world = world()
    person = Principal.new_id()
    device = member("operator")
    grant = grant!(world, "TaskOperatorGrantedV1", device, person, "project-1")
    create!(world, grant, "pickup-trial", "project-1", device)
    bind([{"https://idp.test", "sub-person", person}])

    %{
      path: "/api/v1/chapters/#{world.chapter}/tenants/#{tenant()}/projects/project-1",
      session: session!("second", "sub-person"),
      device: device
    }
  end

  test "signed experiment commands work on an existing task and expose scoped results", world do
    assert {200, ordinary} = task_view(world)
    refute Map.has_key?(ordinary, "experiment")

    define = %{
      "action" => "define_experiment",
      "expected_experiment_revision" => 0,
      "reason" => "Compare pickup rates against the staffing budget.",
      "definition" => %{
        "hypotheses" => ["An extended pickup window improves the pickup rate."],
        "inputs" => %{"cost" => "USD cents"},
        "outputs" => %{"pickup_rate" => "basis points"},
        "objective" => %{"metric" => "pickup_rate", "direction" => "maximize"},
        "constraints" => %{
          "cost_cap" => %{
            "on" => "inputs",
            "metric" => "cost",
            "op" => "at_most",
            "limit" => 6000
          }
        }
      }
    }

    assert {201, held} = prepare(world, define)
    assert {201, stale} = prepare(world, define)
    assert {201, %{"event_id" => definition_event}} = submit(world, held)
    head = Log.head()
    assert {409, %{"error" => "stale_experiment_revision"}} = submit(world, stale)
    assert Log.head() == head

    record = fn id, time, cost, rate ->
      assert {201, held} =
               prepare(world, %{
                 "action" => "record_experiment_observation",
                 "experiment_revision" => 1,
                 "observation_id" => id,
                 "observation" => %{
                   "source" => "Pickup report",
                   "observed_at_ms" => time,
                   "inputs" => %{"cost" => cost},
                   "outputs" => %{"pickup_rate" => rate}
                 }
               })

      assert {201, %{"event_id" => event}} = submit(world, held)
      event
    end

    over_budget = record.("over-budget", 20, 6001, 9700)
    within_budget = record.("within-budget", 10, 6000, 9500)

    assert {200, updated} = task_view(world)

    assert %{"revision" => 1, "observation_count" => 2, "revisions" => [revision]} =
             updated["experiment"]

    assert %{
             "event_id" => ^definition_event,
             "best_observation_id" => "within-budget",
             "observations" => [
               %{"event_id" => ^within_budget, "violated_constraints" => []},
               %{"event_id" => ^over_budget, "violated_constraints" => ["cost_cap"]}
             ]
           } = revision

    assert Map.delete(updated, "experiment") == ordinary

    assert {200, %{"tasks" => [%{"experiment" => summary}]}} =
             request(:get, world.path <> "/tasks", [{"cookie", world.session}])

    assert summary == %{"revision" => 1, "observation_count" => 2}
    assert {401, _} = request(:get, world.path <> "/tasks/pickup-trial/view", [])
  end

  defp task_view(world),
    do: request(:get, world.path <> "/tasks/pickup-trial/view", [{"cookie", world.session}])

  defp prepare(world, body) do
    post(
      world,
      world.path <> "/commands",
      Map.merge(body, %{"task_id" => "pickup-trial", "key_id" => world.device.signer.key_id})
    )
  end

  defp submit(world, held) do
    signature =
      held["signing_bytes"]
      |> Base.url_decode64!(padding: false)
      |> Crypto.sign(world.device.seed)
      |> Base.url_encode64(padding: false)

    post(world, "/api/v1/commands/#{held["id"]}", %{"signature" => signature})
  end

  defp post(world, path, body) do
    request(
      :post,
      path,
      [{"content-type", "application/json"}, {"cookie", world.session}],
      Jason.encode!(body)
    )
  end

  defp request(method, path, headers, body \\ "") do
    conn = call(method, path, headers, body)
    {conn.status, Jason.decode!(conn.resp_body)}
  end
end
