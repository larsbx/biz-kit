defmodule BizKit.UI.ScfPilot do
  @moduledoc "Offline journal candidate mapping; no posting, period or ledger authority."
  alias BizKit.UI.Value
  @text {:text, 1, 128}
  @line {:object, %{"side" => {:enum, ~w(debit credit)}, "account" => @text,
                   "currency" => {:literal, "DZD"}, "centimes" => :decimal_integer}, %{}}
  @schema {:object, %{"id" => @text, "journal" => @text, "date" => @text,
                     "piece" => @text, "lines" => {:list, @line, 2, 256}},
                    %{"label" => {:text, 0, 2048}}}

  def descriptor, do: %{source: "ScfCore.Entry.new/1", effect: :offline_only, schema: @schema}

  def preview(wire) do
    with true <- Value.valid?(@schema, wire),
         {:ok, date} <- Date.from_iso8601(wire["date"]),
         {:ok, lines} <- lines(wire["lines"]) do
      ScfCore.Entry.new(%{id: wire["id"], journal: wire["journal"], date: date,
                         piece: wire["piece"], label: Map.get(wire, "label", ""), lines: lines})
    else
      _ -> {:error, :invalid_ui_entry}
    end
  end

  defp lines(rows) do
    Enum.reduce_while(rows, {:ok, []}, fn row, {:ok, acc} ->
      case Value.decode_integer(row["centimes"]) do
        {:ok, n} when n > 0 ->
          side = if row["side"] == "debit", do: :debit, else: :credit
          {:cont, {:ok, [{side, row["account"], n} | acc]}}
        _ -> {:halt, {:error, :invalid_amount}}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end
end
