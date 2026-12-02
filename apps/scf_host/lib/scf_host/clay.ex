defmodule ScfHost.Clay do
  @moduledoc """
  The host side of the HTML Clay view (`~/SCF/scf.htmlclay`).

  The page asks its local helper program (`scf-assistant`, written by
  `ScfHost.ReleaseTasks.setup/0`) over the HTML Clay wire, in structured
  mode. The helper relays the wire envelope here, `POST /clay/wire` with its
  own bearer token, and prints the one record this returns as its terminal
  JSON Lines record. Operations (contract `scf-view/1`):

  * `view` — `{layout}` → the validated layout and its rendered panels.
  * `chat` — `{messages, layout}` → the assistant's reply, the (possibly new)
    layout and its rendered panels. Opt-in: off unless `SCF_ASSISTANT=on`.

  The page applies the layout to itself at once and saves it into the file.
  HTML Clay keeps live sync off for a document that runs programs, so other
  open tabs show a new layout when reloaded. Panels are data rendered by
  `ScfHost.Layout`; nothing here returns markup or script. Only a local
  process may call: a request with an `Origin` header (a browser) is refused.
  """
  import Plug.Conn
  alias CoopSubstrate.Scf
  alias ScfHost.{Assistant, Auth, I18n, Layout, Reports}

  # The wire caps a request envelope at 1 MiB.
  @max_body 1_048_576

  def call(%{path_info: ["clay", "wire"]} = conn) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    cond do
      get_req_header(conn, "origin") != [] -> send_resp(conn, 403, "")
      conn.method != "POST" -> conn |> put_resp_header("allow", "POST") |> send_resp(405, "")
      true -> post(conn)
    end
    |> halt()
  end

  def call(conn), do: conn

  defp post(conn) do
    with {:ok, ctx} <- Auth.clay_context(conn),
         {:ok, raw, conn} <- read_body(conn, length: @max_body + 1, read_timeout: 15_000),
         true <- byte_size(raw) <= @max_body,
         {:ok, envelope} <- Jason.decode(raw) do
      record(conn, handle(envelope, ctx))
    else
      {:error, :authentication_required} -> send_resp(conn, 401, "")
      {:more, _, conn} -> send_resp(conn, 413, "")
      false -> send_resp(conn, 413, "")
      _ -> record(conn, error("invalid_request", "The request is not a wire envelope."))
    end
  end

  @doc "The terminal record for one wire envelope."
  def handle(%{"type" => "wire/describe"}, _ctx),
    do:
      result(%{
        "helperProtocol" => 1,
        "contract" => "scf-view/1",
        "operations" => ["view", "chat"]
      })

  def handle(%{"type" => "wire/request", "payload" => %{"op" => op} = p}, ctx)
      when op in ["view", "chat"] do
    with {:ok, book} <- Scf.book(ctx, Auth.server()),
         {:ok, layout} <- layout(p["layout"]) do
      run(op, p, book, ctx, layout)
    else
      {:error, :invalid_layout} = e -> failure(e, Layout.default())
      {:error, reason} -> error("book_unavailable", "The book cannot be read: #{inspect(reason)}")
    end
  end

  def handle(_, _), do: error("invalid_request", "Unsupported request.")

  defp run("view", _, book, _, layout),
    do: result(%{"layout" => layout, "view" => Layout.render(book, layout)})

  defp run("chat", p, book, ctx, layout) do
    if Auth.assistant_key() do
      llm = Application.get_env(:scf_host, :assistant_llm, ScfHost.Assistant.Anthropic)
      today = Reports.local_today(Scf.clock_ms())

      case Assistant.chat(book, ctx, p["messages"], layout, llm: llm, today: today) do
        {:ok, %{reply: reply, layout: new, changed: changed}} ->
          result(%{
            "reply" => reply,
            "changed" => changed,
            "layout" => new,
            "view" => Layout.render(book, new)
          })

        {:error, reason} ->
          failure({:error, reason}, layout)
      end
    else
      failure({:error, :assistant_disabled}, layout)
    end
  end

  defp layout(l) do
    case Layout.validate(l) do
      {:ok, l} -> {:ok, l}
      {:error, _} -> {:error, :invalid_layout}
    end
  end

  # Errors are explained in the view's language.
  defp failure({:error, reason}, layout) do
    l = I18n.parse(layout["lang"]) || :fr
    {code, key} = code(reason)
    error(code, I18n.t(l, key))
  end

  defp code(:invalid_layout), do: {"invalid_layout", :clay_invalid_layout}
  defp code(:assistant_disabled), do: {"assistant_disabled", :clay_assistant_disabled}
  defp code(:refusal), do: {"refused", :clay_refused}
  defp code(:invalid_messages), do: {"invalid_request", :clay_invalid_request}
  defp code(_), do: {"assistant_unavailable", :clay_assistant_unavailable}

  defp result(value), do: %{"type" => "result", "value" => value}
  defp error(code, message), do: %{"type" => "error", "code" => code, "message" => message}

  defp record(conn, record),
    do: conn |> put_resp_content_type("application/json") |> send_resp(200, Jason.encode!(record))
end
