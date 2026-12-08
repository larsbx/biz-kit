defmodule TaskHost.Formal.ChatPlacementReplayTest do
  @moduledoc """
  The model-to-code link for task_host.chat_placement
  (formal/tla/OperationsChat.tla; formal/link/links.json). The generic driver
  formal/link/browser_replay.cjs clicks through every path of
  test/fixtures/formal/chat_placement.sequences.json (all edges of TLC's state
  graph) on the real Operations page, with test/browser/operations_chat.adapter.cjs,
  and the page's state must equal the model's after each step. The host side
  here serves the page and breaks or restores the operations read on request.
  Mutants: `python3 -I formal/link/link.py mutants task_host.chat_placement`.

  `mix test test/task_host/formal/chat_placement_replay_test.exs --include browser`
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.FormalLink
  alias BizKit.Identity.Principal

  @moduletag :browser
  @moduletag timeout: 900_000
  @driver Path.expand("../../../../../formal/link/browser_replay.cjs", __DIR__)
  @adapter Path.expand("../../browser/operations_chat.adapter.cjs", __DIR__)
  @sequences Path.expand("../../fixtures/formal/chat_placement.sequences.json", __DIR__)

  setup do
    providers!()
    w = world()
    person = Principal.new_id()
    bind([{"https://idp.test", "sub-chat-model", person}])
    device = member("operator")
    grant = grant!(w, "TaskOperatorGrantedV1", device, person, "project-1")
    create!(w, grant, "release", "project-1", device)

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

    config = %{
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
        }
      ]
    }

    for {key, value} <- [
          operations: config,
          assistant: %{model: {TaskHost.AssistantTest.Constant, %{}}}
        ] do
      previous = Application.fetch_env(:task_host, key)
      Application.put_env(:task_host, key, value)

      on_exit(fn ->
        case previous do
          {:ok, v} -> Application.put_env(:task_host, key, v)
          :error -> Application.delete_env(:task_host, key)
        end
      end)
    end

    %{config: config, base: serve!()}
  end

  test "the page follows every edge of the model", c do
    doc = FormalLink.sequences(@sequences)
    assert %{"stage" => "done", "paths" => paths, "steps" => steps} = replay(c)
    assert paths == length(doc["paths"])
    assert steps == doc["paths"] |> Enum.map(&length/1) |> Enum.sum()
    assert steps >= doc["edges"]
  end

  defp replay(c) do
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
        args: [@driver, @adapter, c.base, @sequences]
      ])

    on_exit(fn -> if Port.info(port), do: Port.close(port) end)
    serve_host(port, c.config)
  end

  # Answers the driver's requests to break or restore the operations read.
  defp serve_host(port, config) do
    receive do
      {^port, {:data, {:eol, line}}} ->
        case Jason.decode!(line) do
          %{"stage" => "break"} ->
            Application.put_env(:task_host, :operations, %{"schema_version" => 0})
            Port.command(port, "ok\n")
            serve_host(port, config)

          %{"stage" => "fix"} ->
            Application.put_env(:task_host, :operations, config)
            Port.command(port, "ok\n")
            serve_host(port, config)

          %{"stage" => "diverged"} = result ->
            flunk("the page diverged from the model at #{result["where"]}: #{result["error"]}")

          result ->
            result
        end

      {^port, {:exit_status, status}} ->
        flunk("browser replay exited without a result: #{status}")
    after
      300_000 -> flunk("browser replay did not finish in 5 minutes")
    end
  end
end
