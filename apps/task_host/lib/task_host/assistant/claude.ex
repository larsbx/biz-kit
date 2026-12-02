defmodule TaskHost.Assistant.Claude do
  @moduledoc """
  The Claude Messages API behind the assistant's model port, over raw HTTP
  (Elixir has no official SDK). Server-side fallback routes a refused
  request by its refusal category; a refusal that remains arrives as
  `stop_reason: "refusal"`. The key comes from the host's configuration and
  never reaches the browser.
  """

  @behaviour TaskHost.Assistant.Model

  @url "https://api.anthropic.com/v1/messages"
  @version "2026-10-21"
  @beta "server-side-fallback-2026-07-01"

  @impl true
  def complete(request, config) do
    body =
      Map.merge(request, %{
        "model" => Map.get(config, :model, "claude-opus-5-5"),
        "max_tokens" => 16_000,
        "fallbacks" => "default",
        "output_config" => %{"effort" => Map.get(config, :effort, "medium")}
      })
      |> Map.update("tools", nil, &cache_last/1)
      |> Map.reject(fn {_, v} -> is_nil(v) end)

    options =
      [
        url: @url,
        json: body,
        headers: [
          {"x-api-key", config.api_key},
          {"anthropic-version", @version},
          {"anthropic-beta", @beta}
        ],
        receive_timeout: 120_000
      ] ++ Map.get(config, :req, [])

    case Req.post(options) do
      {:ok, %{status: 200, body: %{"stop_reason" => _, "content" => content} = reply}}
      when is_list(content) ->
        {:ok, reply}

      _ ->
        {:error, :model_unavailable}
    end
  end

  defp cache_last([_ | _] = tools),
    do: List.update_at(tools, -1, &Map.put(&1, "cache_control", %{"type" => "ephemeral"}))

  defp cache_last(tools), do: tools
end
