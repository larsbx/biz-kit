defmodule TaskHost.Web.ChatModelBrowserTest do
  @moduledoc """
  The model-to-code link for formal/tla/OperationsChat.tla. The real
  Operations page follows every path of
  test/fixtures/formal/operations_chat.paths.json, which together take every
  edge of TLC's state graph, with the page's state equal to the model's after
  each step. Each mutant of operations.js must make the replay diverge, so
  the replay is shown to depend on the rules it checks.

  `mix test test/task_host/web/chat_model_browser_test.exs --include browser`
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal

  @moduletag :browser
  @moduletag timeout: 900_000
  @script Path.expand("../../browser/chat_model.cjs", __DIR__)
  @paths Path.expand("../../fixtures/formal/operations_chat.paths.json", __DIR__)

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
    assert %{"stage" => "done", "paths" => paths, "steps" => steps} = replay(c, "")
    doc = @paths |> File.read!() |> Jason.decode!()
    assert paths == length(doc["paths"])
    assert steps == doc["paths"] |> Enum.map(&length/1) |> Enum.sum()
  end

  for mutant <- ~w(lookup early collapse) do
    @mutant mutant
    test "mutant #{mutant} diverges from the model", c do
      assert %{"stage" => "diverged", "where" => where} = replay(c, @mutant)
      assert where =~ "path"
    end
  end

  # Runs the driver, answering its requests to break or restore the
  # operations endpoint, until it reports.
  defp replay(c, mutant) do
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
        args: [@script, c.base, @paths | if(mutant == "", do: [], else: [mutant])]
      ])

    on_exit(fn -> if Port.info(port), do: Port.close(port) end)
    loop(port, c.config)
  end

  defp loop(port, config) do
    receive do
      {^port, {:data, {:eol, line}}} ->
        case Jason.decode!(line) do
          %{"stage" => "break"} ->
            Application.put_env(:task_host, :operations, %{"schema_version" => 0})
            Port.command(port, "ok\n")
            loop(port, config)

          %{"stage" => "fix"} ->
            Application.put_env(:task_host, :operations, config)
            Port.command(port, "ok\n")
            loop(port, config)

          result ->
            result
        end

      {^port, {:exit_status, status}} ->
        flunk("chat model replay exited without a result: #{status}")
    after
      300_000 -> flunk("chat model replay did not finish in 5 minutes")
    end
  end
end
