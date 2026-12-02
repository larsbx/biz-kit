defmodule TaskHost.Web.AssistantTest do
  @moduledoc """
  `POST /api/v1/assistant` through the real router: a signed-in person's
  conversation in, one checked program out as an OpenAI-style event stream
  (what OpenUI's `openAIAdapter` reads).
  """
  use ExUnit.Case, async: false

  import TaskHost.{IdentityFixtures, LedgerFixtures}

  alias BizKit.Identity.Principal
  alias CoopSubstrate.Log
  alias TaskHost.AssistantTest.Scripted

  @path "/api/v1/assistant"

  setup do
    providers!()
    w = world()
    person = Principal.new_id()
    bind([{"https://idp.test", "assistant-user", person}])
    device = member("operator")
    grant = grant!(w, "TaskOperatorGrantedV1", device, person, "project-1")
    create!(w, grant, "release", "project-1", device)
    operations = Application.get_env(:task_host, :operations)
    assistant = Application.get_env(:task_host, :assistant)

    on_exit(fn ->
      restore(:operations, operations)
      restore(:assistant, assistant)
    end)

    Application.put_env(:task_host, :operations, %{
      "schema_version" => 1,
      "workspaces" => [
        %{
          "id" => "warehouse",
          "label" => "Warehouse",
          "category" => "general",
          "chapter_id" => w.chapter,
          "tenant_id" => tenant(),
          "project_id" => "project-1"
        }
      ]
    })

    %{session: session!("second", "assistant-user")}
  end

  defp restore(key, nil), do: Application.delete_env(:task_host, key)
  defp restore(key, value), do: Application.put_env(:task_host, key, value)

  defp script(replies) do
    agent = Scripted.start(replies)
    Application.put_env(:task_host, :assistant, %{model: {Scripted, %{script: agent}}})
    agent
  end

  defp post(session, body, content_type \\ "application/json") do
    headers = [{"content-type", content_type} | if(session, do: [{"cookie", session}], else: [])]
    call(:post, @path, headers, Jason.encode!(body))
  end

  defp body(messages \\ [%{"role" => "user", "content" => "What is open?"}]),
    do: %{
      "workspace_id" => "warehouse",
      "messages" => messages,
      "threadId" => "t",
      "runId" => "r",
      "tools" => [],
      "context" => []
    }

  defp events(conn) do
    conn.resp_body
    |> String.split("\n\n", trim: true)
    |> Enum.map(fn "data: " <> data -> data end)
  end

  test "streams the checked program as one completion", c do
    script([
      {:ok,
       %{
         "stop_reason" => "end_turn",
         "content" => [%{"type" => "text", "text" => ~s|root = Reply([Text("Hi")])|}]
       }}
    ])

    head = Log.head()
    conn = post(c.session, body())
    assert conn.status == 200
    assert Plug.Conn.get_resp_header(conn, "content-type") == ["text/event-stream; charset=utf-8"]
    assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]

    assert [first, last, "[DONE]"] = events(conn)

    assert %{
             "choices" => [
               %{"delta" => %{"role" => "assistant", "content" => ~s|root = Reply([Text("Hi")])|}}
             ]
           } =
             Jason.decode!(first)

    assert %{
             "bizkit_answer" => %{
               "answer_id" => answer_id,
               "answer_scope" => %{"id" => "warehouse", "project_id" => "project-1"},
               "prefills" => []
             }
           } = Jason.decode!(first)

    assert answer_id =~ ~r/\A[0-9a-f]{32}\z/
    assert %{"choices" => [%{"delta" => %{}, "finish_reason" => "stop"}]} = Jason.decode!(last)
    # Answering records nothing.
    assert Log.head() == head
  end

  test "earlier turns reach the model as plain role and content", c do
    agent =
      script([
        {:ok,
         %{
           "stop_reason" => "end_turn",
           "content" => [%{"type" => "text", "text" => ~s|root = Reply([])|}]
         }}
      ])

    messages = [
      %{"role" => "user", "content" => "a", "id" => "m1"},
      %{"role" => "assistant", "content" => ~s|root = Reply([])|},
      %{"role" => "user", "content" => "b"}
    ]

    assert post(c.session, body(messages)).status == 200

    assert [
             %{
               "messages" => [
                 %{"role" => "user", "content" => "a"},
                 _,
                 %{"role" => "user", "content" => "b"}
               ]
             }
           ] =
             Scripted.requests(agent)
  end

  test "disabled until a model is configured", c do
    script([])
    assert call(:get, @path, []).status == 204
    Application.delete_env(:task_host, :assistant)
    assert call(:get, @path, []).status == 404
    assert post(c.session, body()).status == 404
  end

  test "anonymous, forged and cross-site requests are refused before the model", c do
    agent = script([])
    assert post(nil, body()).status == 401
    assert post("bizkit_session=forged", body()).status == 401
    assert post(c.session, body(), "text/plain").status == 400
    assert post(c.session, Map.delete(body(), "workspace_id")).status == 400
    assert post(c.session, %{body() | "workspace_id" => "unknown"}).status == 400
    assert post(c.session, body([%{"role" => "assistant", "content" => "x"}])).status == 400
    assert Scripted.requests(agent) == []
  end

  test "refused answers and outages are short codes", c do
    script([{:error, :model_unavailable}])
    conn = post(c.session, body())
    assert conn.status == 503
    assert Jason.decode!(conn.resp_body) == %{"error" => "assistant_unavailable"}

    bad =
      {:ok,
       %{"stop_reason" => "end_turn", "content" => [%{"type" => "text", "text" => "plain prose"}]}}

    script([bad, bad])
    conn = post(c.session, body())
    assert conn.status == 422
    assert Jason.decode!(conn.resp_body) == %{"error" => "answer_refused"}
  end

  test "the assistant has its own, tighter rate bucket" do
    assert TaskHost.Web.RateLimit.bucket(["api", "v1", "assistant"]) == :assistant
  end
end
