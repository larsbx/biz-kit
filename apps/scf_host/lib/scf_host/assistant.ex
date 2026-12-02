defmodule ScfHost.Assistant do
  @moduledoc """
  The accountant's chat: Claude answers questions about the book and changes
  the HTML Clay view, never the ledger.

  * Tools: the MCP server's read-only tools (`ScfHost.MCP.Tools`, those with
    `readOnlyHint`), run on the signed book, and `set_layout`, whose input is
    a whole layout checked by `ScfHost.Layout.validate/1`. A refused layout
    goes back as an `is_error` tool result so the model can correct it. No
    tool writes to the ledger.
  * Figures in the view are computed by `ScfHost.Layout.render/2`, not by the
    model; its prose answers quote tool results.
  * Data leaves the machine: each turn sends the messages, the current layout
    and every tool result to the Claude API. The assistant is therefore off
    unless the operator opts in (`SCF_ASSISTANT=on` with an API key).
  * A manual tool loop, bounded to six model calls: every assistant turn is
    appended verbatim (thinking blocks included), and `stop_reason` is checked
    for `refusal` and `max_tokens` before any tool runs.
  """
  alias ScfHost.{Layout, MCP.Tools, Reports}

  @model "claude-opus-5-5"
  @max_steps 6
  @max_history 20
  @max_text 4_000
  @max_tool_result 200_000

  @system """
  You are the assistant inside an Algerian SCF accounting console (Système Comptable Financier, Loi 07-11). The accountant sees a view made of panels and chats with you in a box pinned under it.

  You can do two things:
  1. Answer questions about the book. Read figures only with the scf_* tools and quote them; never estimate or invent an amount. Amounts in tool results are integer centimes of DZD (100 = 1 DA); write them as the view does (1 234,56 DA in French, 1 234,56 د.ج in Arabic, DZD 1,234.56 in English).
  2. Change the view with set_layout. Send the complete new layout: every panel to keep, in order, with its id unchanged; new panels get new short ids. Panel types: journal, grand_livre (needs compte: an account or class), balance (balance générale), tcr (compte de résultat), bilan (at au, or the window end), tva (G50 TVA position, usually by mois). Use du/au or mois for windows; null means the open exercice. Width half pairs two panels side by side when columns is 2; journal, grand_livre and balance are wide tables and always take the full row. lang switches the whole view (fr, ar right-to-left, en).

  You cannot post, reverse or close anything; if asked, say that writes are done in the console's forms. Reply in the language the accountant writes in, briefly: one or two sentences after a layout change.
  """

  defmodule LLM do
    @moduledoc "Sends one Messages API request body; returns the decoded response."
    @callback request(body :: map, opts :: keyword) :: {:ok, map} | {:error, term}
  end

  @doc """
  One chat turn. `messages` are the visible conversation,
  `[%{"role" => "user" | "assistant", "text" => String.t()}]`, ending with the
  accountant's message. Returns the reply and the (validated) layout.
  """
  def chat(book, ctx, messages, layout, opts \\ []) do
    llm = Keyword.get(opts, :llm, ScfHost.Assistant.Anthropic)
    today = Keyword.get(opts, :today, Date.utc_today())

    with {:ok, layout} <- Layout.validate(layout),
         {:ok, history} <- history(messages) do
      context = %{
        "current_layout" => layout,
        "today" => Date.to_iso8601(today),
        "entity" => book.entity_id,
        "open_exercice" => book.open_year
      }

      [last | earlier] = Enum.reverse(history)

      last = %{
        last
        | "content" =>
            last["content"] ++
              [%{"type" => "text", "text" => "[view] " <> Jason.encode!(context)}]
      }

      loop(
        Enum.reverse([last | earlier]),
        %{book: book, ctx: ctx, llm: llm, opts: opts, layout: layout, original: layout},
        0
      )
    else
      {:error, :invalid_messages} = error -> error
      {:error, _} -> {:error, :invalid_layout}
    end
  end

  defp history(messages) when is_list(messages) and messages != [] do
    valid? =
      Enum.all?(messages, fn
        %{"role" => r, "text" => t} when r in ["user", "assistant"] and is_binary(t) -> true
        _ -> false
      end)

    if valid? and List.last(messages)["role"] == "user" do
      turns =
        messages
        |> Enum.take(-@max_history)
        |> Enum.drop_while(&(&1["role"] != "user"))
        |> Enum.map(
          &%{
            "role" => &1["role"],
            "content" => [%{"type" => "text", "text" => String.slice(&1["text"], 0, @max_text)}]
          }
        )

      {:ok, merge_roles(turns)}
    else
      {:error, :invalid_messages}
    end
  end

  defp history(_), do: {:error, :invalid_messages}

  # Consecutive same-role turns are merged: the API expects alternation.
  defp merge_roles(turns) do
    turns
    |> Enum.chunk_by(& &1["role"])
    |> Enum.map(fn [first | _] = same ->
      %{first | "content" => Enum.flat_map(same, & &1["content"])}
    end)
  end

  defp loop(_, _, step) when step >= @max_steps, do: {:error, :too_many_steps}

  defp loop(messages, s, step) do
    case s.llm.request(body(messages), s.opts) do
      {:ok, %{"stop_reason" => "refusal"}} ->
        {:error, :refusal}

      {:ok, %{"stop_reason" => "max_tokens"}} ->
        {:error, :max_tokens}

      {:ok, %{"stop_reason" => "tool_use", "content" => content}} ->
        {results, s} = run_tools(content, s)

        messages =
          messages ++
            [
              %{"role" => "assistant", "content" => content},
              %{"role" => "user", "content" => results}
            ]

        loop(messages, s, step + 1)

      {:ok, %{"stop_reason" => "pause_turn", "content" => content}} ->
        loop(messages ++ [%{"role" => "assistant", "content" => content}], s, step + 1)

      {:ok, %{"content" => content}} ->
        reply =
          for(%{"type" => "text", "text" => t} <- content, do: t)
          |> Enum.join("\n")
          |> String.trim()

        {:ok, %{reply: reply, layout: s.layout, changed: s.layout != s.original}}

      {:error, reason} ->
        {:error, {:llm, reason}}
    end
  end

  defp run_tools(content, s) do
    for %{"type" => "tool_use", "id" => id, "name" => name, "input" => input} <- content,
        reduce: {[], s} do
      {acc, s} ->
        {result, s} = run_tool(name, input, s)
        {acc ++ [Map.put(result, "tool_use_id", id) |> Map.put("type", "tool_result")], s}
    end
  end

  defp run_tool("set_layout", input, s) do
    case Layout.validate(input) do
      {:ok, layout} ->
        {%{"content" => "ok: the view now shows this layout"}, %{s | layout: layout}}

      {:error, reason} ->
        {%{"content" => "layout refused: " <> describe(reason), "is_error" => true}, s}
    end
  end

  defp run_tool(name, input, s) do
    if name in read_tool_names() and is_map(input) do
      case Tools.call(name, input, s.ctx, s.book) do
        {:ok, value} -> {%{"content" => bounded(Jason.encode!(value))}, s}
        {:error, reason} -> {%{"content" => Tools.explain(reason), "is_error" => true}, s}
      end
    else
      {%{"content" => "unknown tool: #{name}", "is_error" => true}, s}
    end
  end

  defp bounded(json) when byte_size(json) <= @max_tool_result, do: json

  defp bounded(json),
    do:
      binary_part(json, 0, @max_tool_result) <>
        "…[truncated: narrow the window or filter, then ask again]"

  defp describe({:panel, i, field}), do: "panel #{i}: invalid #{field}"
  defp describe(reason), do: to_string(reason)

  defp body(messages),
    do: %{
      "model" => @model,
      "max_tokens" => 16_000,
      "system" => @system,
      "output_config" => %{"effort" => "medium"},
      "fallbacks" => "default",
      "cache_control" => %{"type" => "ephemeral"},
      "tools" => tools(),
      "messages" => messages
    }

  @doc "The tools offered to the model: the book's read-only tools and set_layout."
  def tools do
    read =
      for t <- Tools.list(),
          t.annotations[:readOnlyHint] == true,
          do: %{
            "name" => t.name,
            "description" => t.description,
            "input_schema" => Reports.to_json(t.inputSchema)
          }

    read ++
      [
        %{
          "name" => "set_layout",
          "description" =>
            "Replace the accountant's view with this complete layout. It is validated; on error, fix the named field and call again.",
          "strict" => true,
          "input_schema" => Layout.schema()
        }
      ]
  end

  defp read_tool_names,
    do: for(t <- Tools.list(), t.annotations[:readOnlyHint] == true, do: t.name)
end

defmodule ScfHost.Assistant.Anthropic do
  @moduledoc """
  `ScfHost.Assistant.LLM` over the Claude Messages API (raw HTTP: Elixir has
  no official SDK). Server-side refusal fallbacks are on (`fallbacks:
  "default"`). The key is the operator's (`ANTHROPIC_API_KEY`), never the page's.
  """
  @behaviour ScfHost.Assistant.LLM

  @url "https://api.anthropic.com/v1/messages"

  @impl true
  def request(body, opts) do
    key = Keyword.get(opts, :api_key) || ScfHost.Auth.assistant_key()

    if key in [nil, ""] do
      {:error, :assistant_not_configured}
    else
      Req.post(@url,
        json: body,
        headers: [
          {"x-api-key", key},
          {"anthropic-version", "2026-10-21"},
          {"anthropic-beta", "server-side-fallback-2026-07-01"}
        ],
        receive_timeout: 180_000,
        retry: :transient,
        max_retries: 2
      )
      |> case do
        {:ok, %{status: 200, body: %{} = response}} -> {:ok, response}
        {:ok, %{status: status, body: body}} -> {:error, {:http, status, error_type(body)}}
        {:error, exception} -> {:error, {:transport, Exception.message(exception)}}
      end
    end
  end

  defp error_type(%{"error" => %{"type" => type}}), do: type
  defp error_type(_), do: nil
end
