defmodule CommerceCore.EatsbotCharacterizationTest do
  @moduledoc """
  `CommerceCore.Pricing` against the old eatsbot's recorded pricing behaviour: every
  basket in the characterization fixture must price to the same totals or be refused
  with the same error term (rebuild design, slice 1).

  The fixture is copied from larsbx/eatsbot at the commit below and pinned by its
  sha256; a changed copy fails here rather than silently moving the baseline.
  """
  use ExUnit.Case, async: true

  alias CommerceCore.Pricing

  @source "larsbx/eatsbot@15a201ee1279bffce09ab200609c2490f219af8c:eatsbot/test/fixtures/characterization/pricing.jsonl"
  @sha256 "f9fc2e50fe44d7afd20501dd4835c7eacb08bb2cc1ed9d1c16dac8639824b848"
  @path Path.expand("fixtures/eatsbot_characterization/pricing.jsonl", __DIR__)

  # Explicit tables, not `String.to_existing_atom/1`: whether an atom "exists"
  # depends on which modules happen to be loaded when this async test runs.
  @currencies Map.new(~w(USD EUR CLP JPY)a, &{Atom.to_string(&1), &1})
  @adjustments Map.new(~w(discount_total tax_total delivery_fee tip)a, &{Atom.to_string(&1), &1})

  # The one deliberate divergence (owner decision, 2026-12-14; #529): an order
  # discount larger than the merchandise subtotal is refused, never paid out,
  # where the old eatsbot priced it whenever the total stayed non-negative.
  # These are the recorded baskets it supersedes.
  @superseded 10

  test "the fixture is the pinned copy from #{@source}" do
    assert :crypto.hash(:sha256, File.read!(@path)) |> Base.encode16(case: :lower) == @sha256
  end

  test "CommerceCore.Pricing reproduces every recorded basket, refusals included, but one rule" do
    records = @path |> File.stream!() |> Enum.map(&:json.decode/1)
    assert length(records) == 314

    mismatches =
      for {%{"input" => input, "result" => recorded}, i} <- Enum.with_index(records),
          (actual = price(input)) != recorded,
          do: {i, input, recorded, actual}

    {superseded, other} = Enum.split_with(mismatches, &discount_exceeds_subtotal?/1)
    assert other == []
    assert length(superseded) == @superseded
  end

  # Recorded as priced, now refused, and its order discount is larger than the
  # subtotal the old eatsbot recorded.
  defp discount_exceeds_subtotal?(
         {_i, %{"adjustments" => %{"discount_total" => [_, discount]}},
          %{"ok" => %{"subtotal" => %{"minor" => subtotal}}},
          %{"error" => "discount_exceeds_subtotal"}}
       ),
       do: discount > subtotal

  defp discount_exceeds_subtotal?(_mismatch), do: false

  defp price(%{"currency" => currency, "lines" => lines, "adjustments" => adjustments}) do
    result =
      Pricing.price(
        Map.fetch!(@currencies, currency),
        Enum.map(lines, fn l ->
          %{
            unit_price: money(l["unit_price"]),
            quantity: l["quantity"],
            discount: money(l["discount"])
          }
        end),
        Map.new(adjustments, fn {k, v} -> {Map.fetch!(@adjustments, k), money(v)} end)
      )

    case result do
      {:ok, priced} ->
        %{
          "ok" => %{
            "lines" => Enum.map(priced.lines, &recorded_money(&1.subtotal)),
            "subtotal" => recorded_money(priced.subtotal),
            "total" => recorded_money(priced.total)
          }
        }

      {:error, reason} ->
        %{"error" => recorded_term(reason)}
    end
  end

  defp money([currency, minor]), do: Money.from_integer(minor, Map.fetch!(@currencies, currency))

  defp recorded_money(money) do
    {currency, minor, _exp, _rem} = Money.to_integer_exp(money)
    %{"currency" => Atom.to_string(currency), "minor" => minor}
  end

  # The fixture's encoding: atoms as strings, tuples as arrays.
  defp recorded_term(atom) when is_atom(atom), do: Atom.to_string(atom)
  defp recorded_term(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> recorded_term()
  defp recorded_term(list) when is_list(list), do: Enum.map(list, &recorded_term/1)
  defp recorded_term(other), do: other
end
