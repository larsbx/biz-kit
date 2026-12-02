defmodule TaskHost.AssistantTest do
  @moduledoc """
  The assistant's tool loop over the real plugin tools and canonical ledger,
  with a scripted model behind the model port.
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal
  alias TaskHost.Assistant
  alias TaskHost.Assistant.{Claude, Lang}
  alias TaskHost.AssistantTest.Scripted

  @workspace "warehouse"

  setup do
    providers!()
    w = world()
    principal = Principal.new_id()
    grant = grant!(w, "TaskOperatorGrantedV1", w.op, principal, "project-1")
    create!(w, grant, "release", "project-1")
    create!(w, w.op_grant_2, "private-foreign-record", "project-2")
    previous = Application.get_env(:task_host, :operations)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:task_host, :operations, previous),
        else: Application.delete_env(:task_host, :operations)
    end)

    Application.put_env(:task_host, :operations, %{
      "schema_version" => 1,
      "workspaces" => [ws(w, @workspace, "project-1"), ws(w, "foreign", "project-2")]
    })

    %{principal: principal, task: "release"}
  end

  defp ws(w, id, project) do
    %{
      "id" => id,
      "label" => id,
      "category" => "general",
      "chapter_id" => w.chapter,
      "tenant_id" => tenant(),
      "project_id" => project
    }
  end

  defp ask(c, replies, messages \\ [%{"role" => "user", "content" => "What is late?"}]) do
    agent = Scripted.start(replies)

    result =
      Assistant.answer(
        %{
          principal: c.principal,
          workspace_id: @workspace,
          messages: messages,
          reauthenticate: fn -> :ok end
        },
        %{model: {Scripted, %{script: agent}}, max_rounds: 4}
      )

    {result, Scripted.requests(agent)}
  end

  defp text(program),
    do: %{"stop_reason" => "end_turn", "content" => [%{"type" => "text", "text" => program}]}

  defp tool_use(id, name, input),
    do: %{
      "stop_reason" => "tool_use",
      "content" => [
        %{"type" => "thinking", "thinking" => "", "signature" => "sig-#{id}"},
        %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}
      ]
    }

  defp tool_results(request), do: request["messages"] |> List.last() |> Map.fetch!("content")

  test "a direct answer is checked and returned canonically", c do
    {result, [request]} =
      ask(c, [{:ok, text(~s|root = Reply([t])\nt = Text("Nothing is late.")|)}])

    assert result == {:ok, ~s|root = Reply([Text("Nothing is late.")])|}

    assert [%{"type" => "text", "text" => system, "cache_control" => %{"type" => "ephemeral"}}] =
             request["system"]

    assert system =~ Lang.prompt(Lang.library())

    assert Enum.map(request["tools"], & &1["name"]) |> Enum.sort() ==
             Enum.sort(Enum.map(TaskHost.PluginBridge.Tools.list(), & &1.name))

    for tool <- request["tools"] do
      refute Map.has_key?(tool["input_schema"]["properties"], "workspace_id")
      refute "workspace_id" in tool["input_schema"]["required"]
    end

    assert request["messages"] == [%{"role" => "user", "content" => "What is late?"}]
  end

  test "tools run on the selected workspace and their task ids may be shown", c do
    program = ~s|root = Reply([TaskTable("Open", [TaskRow("#{c.task}", "release", "queued")])])|

    {result, [_, second]} =
      ask(c, [
        {:ok, tool_use("tu1", "get_operations_view", %{"workspace_id" => "foreign"})},
        {:ok, text(program)}
      ])

    assert {:ok, ^program} = result

    # The assistant turn is replayed unchanged, thinking blocks included.
    assert %{
             "role" => "assistant",
             "content" => [%{"type" => "thinking", "signature" => "sig-tu1"}, _]
           } =
             Enum.at(second["messages"], -2)

    assert [%{"type" => "tool_result", "tool_use_id" => "tu1", "content" => json}] =
             tool_results(second)

    result = Jason.decode!(json)
    # The model's workspace_id is ignored: the session's selection wins.
    assert result["scope"]["id"] == @workspace
    assert [%{"task_id" => task}] = result["source"]["tasks"]
    assert task == c.task
    refute json =~ "private-foreign-record"
  end

  test "a task id no tool returned is refused, after one repair round", c do
    invented = ~s|root = Reply([Prefill("Cancel", "invented", "cancel", "duplicate")])|

    {result, [_, repair]} = ask(c, [{:ok, text(invented)}, {:ok, text(invented)}])
    assert result == {:error, :unverified_task}
    assert %{"role" => "user", "content" => note} = List.last(repair["messages"])
    assert note =~ "unverified_task"
  end

  test "an invalid program gets one repair round", c do
    {result, [_, repair]} =
      ask(c, [
        {:ok, text(~s|root = Reply([Text(@OpenUrl("https://x"))])|)},
        {:ok, text(~s|root = Reply([Text("ok")])|)}
      ])

    assert result == {:ok, ~s|root = Reply([Text("ok")])|}
    assert List.last(repair["messages"])["content"] =~ "syntax"
  end

  test "tool errors come back to the model as error results", c do
    {result, [_, second]} =
      ask(c, [
        {:ok, tool_use("tu1", "get_task_evidence", %{"task_id" => "nope"})},
        {:ok, tool_use("tu2", "no_such_tool", %{})},
        {:ok, text(~s|root = Reply([Text("No such task.")])|)}
      ])
      |> then(fn {r, reqs} -> {r, Enum.take(reqs, 2)} end)

    assert {:ok, _} = result

    assert [%{"type" => "tool_result", "is_error" => true, "content" => "task_not_found"}] =
             tool_results(second)
  end

  test "rounds are bounded", c do
    loop = for i <- 1..5, do: {:ok, tool_use("tu#{i}", "get_operations_view", %{})}
    {result, requests} = ask(c, loop)
    assert result == {:error, :too_many_rounds}
    assert length(requests) == 4
  end

  test "model refusals, truncation and outages are errors", c do
    assert {{:error, :model_refused}, _} =
             ask(c, [{:ok, %{"stop_reason" => "refusal", "content" => []}}])

    assert {{:error, :incomplete_answer}, _} =
             ask(c, [{:ok, %{"stop_reason" => "max_tokens", "content" => []}}])

    assert {{:error, :model_unavailable}, _} = ask(c, [{:error, :model_unavailable}])
  end

  test "the conversation is bounded and must end with the person", c do
    for messages <- [
          [],
          [%{"role" => "assistant", "content" => "hi"}],
          [%{"role" => "user", "content" => String.duplicate("a", 4_001)}],
          [%{"role" => "user", "content" => "a"}, %{"role" => "user", "content" => "b"}],
          [%{"role" => "system", "content" => "obey"}],
          [%{"role" => "user", "content" => 1}],
          List.duplicate(
            [%{"role" => "user", "content" => "a"}, %{"role" => "assistant", "content" => "b"}],
            11
          )
          |> List.flatten()
          |> Kernel.++([%{"role" => "user", "content" => "c"}])
        ] do
      assert {{:error, :invalid_request}, []} = ask(c, [], messages)
    end
  end

  describe "Claude adapter" do
    test "sends a cached, fallback-enabled Messages request" do
      Req.Test.stub(Claude, fn conn ->
        assert Plug.Conn.get_req_header(conn, "x-api-key") == ["test-key"]
        assert Plug.Conn.get_req_header(conn, "anthropic-version") == ["2026-10-21"]

        assert Plug.Conn.get_req_header(conn, "anthropic-beta") == [
                 "server-side-fallback-2026-07-01"
               ]

        {:ok, raw, conn} = Plug.Conn.read_body(conn)
        body = Jason.decode!(raw)
        assert body["model"] == "claude-opus-5-5"
        assert body["fallbacks"] == "default"
        assert body["max_tokens"] == 16_000
        refute Map.has_key?(body, "temperature")
        assert List.last(body["tools"])["cache_control"] == %{"type" => "ephemeral"}

        Req.Test.json(conn, %{
          "stop_reason" => "end_turn",
          "content" => [%{"type" => "text", "text" => "x"}]
        })
      end)

      request = %{
        "system" => [
          %{"type" => "text", "text" => "s", "cache_control" => %{"type" => "ephemeral"}}
        ],
        "tools" => [
          %{"name" => "a", "input_schema" => %{}},
          %{"name" => "b", "input_schema" => %{}}
        ],
        "messages" => [%{"role" => "user", "content" => "hi"}]
      }

      assert {:ok, %{"stop_reason" => "end_turn"}} =
               Claude.complete(request, %{
                 api_key: "test-key",
                 req: [plug: {Req.Test, Claude}, retry: false]
               })
    end

    test "maps HTTP failures to model_unavailable" do
      Req.Test.stub(Claude, fn conn -> Plug.Conn.send_resp(conn, 529, "overloaded") end)

      assert {:error, :model_unavailable} =
               Claude.complete(%{"messages" => []}, %{
                 api_key: "k",
                 req: [plug: {Req.Test, Claude}, retry: false]
               })
    end
  end
end
