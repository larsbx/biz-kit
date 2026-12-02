defmodule TaskHost.Web.AssistantController do
  @moduledoc """
  `POST /api/v1/assistant` (docs/architecture/2026-12-02-operations-assistant.md):
  the Operations chat's one endpoint. A signed-in person's conversation and
  selected workspace in; out, the checked program as an OpenAI-style event
  stream, which OpenUI's `openAIAdapter` reads. The program is complete and
  checked before its first byte is sent, so the browser never renders a
  program the gate would refuse.

  Disabled (404) until `config :task_host, :assistant` names a model. The
  body must be `application/json`, which a cross-site form cannot send.
  """

  use Phoenix.Controller, formats: [:json]

  import Plug.Conn
  require Logger

  alias BizKit.Identity
  alias TaskHost.Assistant
  alias TaskHost.Web.{AuthController, Requests}

  @doc "Whether this host answers at all, so the page can hide the chat tile."
  def show(conn, _params) do
    case config() do
      {:ok, _} -> send_resp(conn, 204, "")
      {:error, :disabled} -> send_resp(conn, 404, "")
    end
  end

  def create(conn, _params) do
    conn =
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
      |> put_resp_header("x-content-type-options", "nosniff")

    with {:ok, config} <- config(),
         {:ok, principal, session} <- authenticated(conn),
         {:ok, body} <- Requests.json_body(conn),
         {:ok, workspace} <- workspace(body["workspace_id"]),
         {:ok, messages} <- messages(body["messages"]) do
      input = %{
        principal: principal,
        workspace_id: workspace,
        messages: messages,
        reauthenticate: fn -> current(session, principal) end
      }

      with {:ok, program} <- Assistant.answer(input, config),
           # A session ended while answering must not release the answer.
           :ok <- current(session, principal) do
        stream(conn, program)
      else
        {:error, reason} -> refuse(conn, reason)
      end
    else
      {:error, reason} -> refuse(conn, reason)
    end
  end

  defp config do
    case Application.get_env(:task_host, :assistant) do
      %{model: {module, model_config}} = config when is_atom(module) and is_map(model_config) ->
        {:ok, config}

      _ ->
        {:error, :disabled}
    end
  end

  defp authenticated(conn) do
    case AuthController.principal(conn) do
      {:ok, principal, session} -> {:ok, principal, session}
      _ -> {:error, :unauthorized}
    end
  end

  defp current(session, principal) do
    case Identity.session(session) do
      {:ok, %{principal: ^principal}} -> :ok
      _ -> {:error, :unauthorized}
    end
  end

  defp workspace(id) when is_binary(id) do
    case Application.get_env(:task_host, :operations) do
      %{"workspaces" => workspaces} when is_list(workspaces) ->
        if Enum.any?(workspaces, &match?(%{"id" => ^id}, &1)),
          do: {:ok, id},
          else: {:error, :bad_request}

      _ ->
        {:error, :bad_request}
    end
  end

  defp workspace(_), do: {:error, :bad_request}

  # OpenUI sends role and content, and may add client fields; only those two pass.
  defp messages(list) when is_list(list) do
    if Enum.all?(list, &is_map/1),
      do: {:ok, Enum.map(list, &Map.take(&1, ["role", "content"]))},
      else: {:error, :bad_request}
  end

  defp messages(_), do: {:error, :bad_request}

  defp stream(conn, program) do
    events = [
      %{
        "choices" => [%{"index" => 0, "delta" => %{"role" => "assistant", "content" => program}}]
      },
      %{"choices" => [%{"index" => 0, "delta" => %{}, "finish_reason" => "stop"}]}
    ]

    body = Enum.map_join(events, &"data: #{Jason.encode!(&1)}\n\n") <> "data: [DONE]\n\n"

    conn
    |> put_resp_content_type("text/event-stream")
    |> send_resp(200, body)
  end

  defp refuse(conn, reason) do
    {status, code} =
      case reason do
        :disabled -> {404, "not_found"}
        :unauthorized -> {401, "unauthorized"}
        r when r in [:bad_request, :invalid_request] -> {400, "bad_request"}
        :model_unavailable -> {503, "assistant_unavailable"}
        _ -> {422, "answer_refused"}
      end

    if status == 422, do: Logger.info("assistant answer refused: #{reason}")
    conn |> put_status(status) |> json(%{error: code})
  end
end
