defmodule TaskHost.Web.AssistantBrowserTest do
  @moduledoc """
  Real browser acceptance for the Operations assistant: the chat tile on the
  Operations page, a checked answer with a task table, a section opened
  beside it, and a prefill handed to the project page. The model is
  scripted; everything else is the real host and ledger.

  `mix test test/task_host/web/assistant_browser_test.exs --include browser`
  (needs Node, Playwright and Chromium). Set `ASSISTANT_SCREENSHOT` to a path
  to keep a screenshot of the answered chat.
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal
  alias CoopSubstrate.Log
  alias TaskHost.AssistantTest.Scripted

  @moduletag :browser
  @moduletag timeout: 180_000
  @script Path.expand("../../browser/assistant.cjs", __DIR__)

  test "the chat answers in its tile, opens a section and hands over a prefill" do
    providers!()
    w = world()
    person = Principal.new_id()
    bind([{"https://idp.test", "sub-assistant", person}])
    device = member("operator")
    grant = grant!(w, "TaskOperatorGrantedV1", device, person, "project-1")
    create!(w, grant, "release", "project-1", device)
    late!(w, grant, device)
    other_grant = grant!(w, "TaskOperatorGrantedV1", device, person, "project-2")
    create!(w, other_grant, "release", "project-2", device)

    put!(:operations, %{
      "schema_version" => 1,
      "title" => "Operations",
      "time_zone" => "Etc/UTC",
      "workspaces" => [
        %{
          "id" => "desk",
          "label" => "Desk",
          "category" => "general",
          "chapter_id" => w.chapter,
          "tenant_id" => tenant(),
          "project_id" => "project-1"
        },
        %{
          "id" => "other",
          "label" => "Other",
          "category" => "general",
          "chapter_id" => w.chapter,
          "tenant_id" => tenant(),
          "project_id" => "project-2"
        }
      ]
    })

    program =
      ~s|root = Reply([Text("One task needs a decision."), | <>
        ~s|Metric("Past due", "1", null, [TaskRow("late-1", "Chase late invoice", "inbox", "yesterday")]), | <>
        ~s|TaskTable("Open work", [TaskRow("release", "Task release", "inbox")]), | <>
        ~s|OpenSection("Show past-due work", "overdue"), | <>
        ~s|Prefill("Cancel it", "release", "cancel", "Duplicate of another task")])|

    agent =
      Scripted.start(
        [
          {:ok,
           %{
             "stop_reason" => "tool_use",
             "content" => [
               %{
                 "type" => "tool_use",
                 "id" => "tu1",
                 "name" => "get_operations_view",
                 "input" => %{}
               }
             ]
           }},
          {:ok,
           %{"stop_reason" => "end_turn", "content" => [%{"type" => "text", "text" => program}]}},
          # The page's "Ask the assistant" on the late task.
          {:ok,
           %{
             "stop_reason" => "end_turn",
             "content" => [
               %{"type" => "text", "text" => ~s|root = Reply([Text("It is a day late.")])|}
             ]
           }}
        ] ++
          Enum.flat_map(2..4, fn round ->
            [
              {:ok,
               %{
                 "stop_reason" => "tool_use",
                 "content" => [
                   %{
                     "type" => "tool_use",
                     "id" => "tu-#{round}",
                     "name" => "get_operations_view",
                     "input" => %{}
                   }
                 ]
               }},
              {:ok,
               %{
                 "stop_reason" => "end_turn",
                 "content" => [%{"type" => "text", "text" => program}]
               }}
            ]
          end)
      )

    put!(:assistant, %{model: {Scripted, %{script: agent}}})
    base = serve!()
    head = Log.head()

    port = browser!(base)
    assert %{"stage" => "done"} = read!(port)
    assert_exit!(port)
    assert Log.head() == head
    assert [_, _, asked, _, _, _, _, _, _] = Scripted.requests(agent)
    assert List.last(asked["messages"])["content"] =~ "Where does late-1"
  end

  defp late!(w, grant, device) do
    append!(
      event(w, device, "TaskCreatedV1", %{
        "tenant_id" => tenant(),
        "project_id" => "project-1",
        "principal_id" => grant.payload["principal_id"],
        "authorization_event_id" => grant.event_id,
        "lifecycle_version" => 1,
        "task_id" => "late-1",
        "title" => "Chase late invoice",
        "timing" => %{
          "schedule" => nil,
          "due_ms" => System.system_time(:millisecond) - 86_400_000
        }
      })
    )
  end

  defp put!(key, value) do
    previous = Application.fetch_env(:task_host, key)
    Application.put_env(:task_host, key, value)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:task_host, key, v)
        :error -> Application.delete_env(:task_host, key)
      end
    end)
  end

  defp browser!(base) do
    node = System.find_executable("node") || flunk("node is required")

    global =
      case System.find_executable("npm") do
        nil -> nil
        npm -> System.cmd(npm, ["root", "-g"]) |> elem(0) |> String.trim()
      end

    node_path =
      [System.get_env("NODE_PATH"), global] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(":")

    port =
      Port.open({:spawn_executable, node}, [
        :binary,
        :exit_status,
        {:line, 1_000_000},
        {:env, [{~c"NODE_PATH", String.to_charlist(node_path)}]},
        args: [@script, base, System.get_env("ASSISTANT_SCREENSHOT", "")]
      ])

    on_exit(fn -> if Port.info(port), do: Port.close(port) end)
    port
  end

  defp read!(port) do
    receive do
      {^port, {:data, {:eol, line}}} ->
        case Jason.decode!(line) do
          %{"error" => error} -> flunk(error)
          message -> message
        end

      {^port, {:exit_status, status}} ->
        flunk("assistant browser exited early: #{status}")
    after
      90_000 -> flunk("assistant browser did not report within 90s")
    end
  end

  defp assert_exit!(port) do
    receive do
      {^port, {:exit_status, 0}} -> :ok
      {^port, {:exit_status, status}} -> flunk("assistant browser exited: #{status}")
    after
      15_000 -> flunk("assistant browser did not stop")
    end
  end
end
