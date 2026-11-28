ExUnit.start()
defmodule BizKit.UI.ScfPilotTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.ScfPilot
  @n 9_007_199_254_740_993
  @wire %{"id" => "entry", "journal" => "AC", "date" => "2026-11-28", "piece" => "doc",
    "lines" => [%{"side" => "debit", "account" => "512", "currency" => "DZD", "centimes" => "9007199254740993"},
                %{"side" => "credit", "account" => "401", "currency" => "DZD", "centimes" => "9007199254740993"}]}

  test "exact decimal centimes beyond JavaScript safe integer preserve balanced candidate" do
    assert {:ok, entry} = ScfPilot.preview(@wire)
    assert ScfCore.Entry.total(entry, :debit) == @n
    assert ScfCore.Entry.total(entry, :credit) == @n
    assert ScfCore.Entry.new(Map.from_struct(entry)) == {:ok, entry}
  end

  test "domain entry admission remains authoritative" do
    [a, b] = @wire["lines"]
    assert {:error, errors} = ScfPilot.preview(%{@wire | "lines" => [a, %{b | "centimes" => "1"}]})
    assert {:unbalanced, @n, 1} in errors
    for invalid <- [%{b | "centimes" => "1.0"}, %{b | "centimes" => "0"},
                    %{b | "centimes" => 1}, %{b | "currency" => "USD"}] do
      assert {:error, _} = ScfPilot.preview(%{@wire | "lines" => [a, invalid]})
    end
    assert {:error, _} = ScfPilot.preview(Map.delete(@wire, "piece"))
  end
end
