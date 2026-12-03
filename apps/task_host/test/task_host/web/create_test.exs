defmodule TaskHost.Web.CreateTest do
  @moduledoc """
  An operator adds a task directly (docs/architecture/2026-10-18-task-timing-and-suggestions.md,
  "Task creation": operators create tasks). Prepared for their session, signed
  by their device, refused before signing with the ledger's own reason.
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal
  alias CoopSubstrate.{Crypto, Log}

  @unscheduled %{"schedule" => nil, "due_ms" => nil}

  setup do
    providers!()
    w = world()
    person = Principal.new_id()
    device = member("operator")
    grant = grant!(w, "TaskOperatorGrantedV1", device, person, "project-1")
    bind([{"https://idp.test", "sub-person", person}])

    Map.merge(w, %{
      person: person,
      device: device,
      grant: grant,
      session: session!("second", "sub-person")
    })
  end

  defp prepare(w, body, device \\ nil) do
    path = "/api/v1/chapters/#{w.chapter}/tenants/#{tenant()}/projects/project-1/commands"
    post(path, w.session, Map.put(body, "key_id", (device || w.device).signer.key_id))
  end

  defp create(w, body) do
    with {201, held} <- prepare(w, Map.put(body, "action", "create")) do
      signature =
        held["signing_bytes"]
        |> Base.url_decode64!(padding: false)
        |> Crypto.sign(w.device.seed)
        |> Base.url_encode64(padding: false)

      post("/api/v1/commands/#{held["id"]}", w.session, %{"signature" => signature})
    end
  end

  defp post(path, cookie, body) do
    conn =
      call(
        :post,
        path,
        [{"content-type", "application/json"}, {"cookie", cookie}],
        Jason.encode!(body)
      )

    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp task(w, id), do: Log.gate().orchestration.tasks[{w.chapter, tenant(), "project-1", id}]

  test "an operator adds a task to the inbox", w do
    due = %{"schedule" => nil, "due_ms" => 1_800_000_000_000}

    assert {201, %{"global_seq" => _}} =
             create(w, %{
               "task_id" => "labels",
               "title" => "Order shipping labels",
               "timing" => due,
               "description" => "Two rolls"
             })

    t = task(w, "labels")

    assert {t.state, t.title, t.description, t.timing, t.version} ==
             {"inbox", "Order shipping labels", "Two rolls", due, 1}
  end

  test "the prepared command is exactly the create asked for", w do
    assert {201, held} =
             prepare(w, %{
               "action" => "create",
               "task_id" => "labels",
               "title" => "Order shipping labels",
               "timing" => @unscheduled
             })

    assert held["type"] == "TaskCreatedV1"

    assert held["payload"] == %{
             "tenant_id" => tenant(),
             "project_id" => "project-1",
             "task_id" => "labels",
             "title" => "Order shipping labels",
             "timing" => @unscheduled,
             "principal_id" => w.person,
             "authorization_event_id" => w.grant.event_id,
             "lifecycle_version" => 1
           }
  end

  test "refused before signing: a taken ID, a blank title", w do
    assert {201, _} =
             create(w, %{"task_id" => "labels", "title" => "One", "timing" => @unscheduled})

    assert {409, %{"error" => "task_already_recorded"}} =
             prepare(w, %{
               "action" => "create",
               "task_id" => "labels",
               "title" => "Two",
               "timing" => @unscheduled
             })

    assert {400, %{"error" => "empty_field"}} =
             prepare(w, %{
               "action" => "create",
               "task_id" => "other",
               "title" => "  ",
               "timing" => @unscheduled
             })
  end

  test "only a device under the person's operator grant may prepare one", w do
    stranger = member("operator")

    assert {403, %{"error" => "no_operator_grant"}} =
             prepare(
               w,
               %{
                 "action" => "create",
                 "task_id" => "labels",
                 "title" => "Labels",
                 "timing" => @unscheduled
               },
               stranger
             )

    assert task(w, "labels") == nil
  end

  test "malformed creates", w do
    for body <- [
          %{"task_id" => "labels", "title" => "Labels"},
          %{"task_id" => "labels", "timing" => @unscheduled},
          %{"title" => "Labels", "timing" => @unscheduled},
          %{
            "task_id" => "labels",
            "title" => "Labels",
            "timing" => @unscheduled,
            "description" => nil
          },
          %{"task_id" => "labels", "title" => 7, "timing" => @unscheduled},
          # A new task ID is one stream-key segment: never empty, never a path.
          %{"task_id" => "", "title" => "Labels", "timing" => @unscheduled},
          %{"task_id" => "a/b", "title" => "Labels", "timing" => @unscheduled},
          %{
            "task_id" => String.duplicate("x", 129),
            "title" => "Labels",
            "timing" => @unscheduled
          }
        ] do
      assert {400, %{"error" => "bad_action"}} = prepare(w, Map.put(body, "action", "create")),
             inspect(body)
    end
  end
end
