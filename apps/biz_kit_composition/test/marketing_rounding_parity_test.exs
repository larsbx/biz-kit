defmodule BizKit.MarketingRoundingParityTest do
  @moduledoc """
  Eatsbot R1 (#176): `MarketingCore.Redemption.commission_minor/2` equals the
  retired `EatsbotCore.Marketing.Attribution.commission/2`,

      def commission(%Money{} = amount, rate),
        do: amount |> Money.mult!(rate) |> Money.round()

  (biz-kit `c76dcd8a`, apps/eatsbot_core/lib/marketing/attribution.ex), run
  here verbatim on the same ex_money, for every amount and every rate a ppm
  integer expresses. Rates finer than 10⁻⁶ have no ppm form and are outside
  the domain: the replacement refuses them rather than rounding the rate.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MarketingCore.Redemption

  @currencies [:USD, :EUR, :CLP, :JPY, :KWD]

  # The legacy rule, verbatim.
  defp legacy(%Money{} = amount, rate), do: amount |> Money.mult!(rate) |> Money.round()

  defp legacy_minor(amount_minor, ppm, currency) do
    amount_minor
    |> Money.from_integer(currency)
    |> legacy(Decimal.new(1, ppm, -6))
    |> Money.to_integer_exp()
    |> elem(1)
  end

  defp parity(amount_minor, ppm, currency),
    do:
      Redemption.commission_minor(amount_minor, ppm) == legacy_minor(amount_minor, ppm, currency)

  test "the retired test vectors still hold" do
    assert Redemption.commission_minor(12_345, 50_000) == 617
    # USD 10.10 at 7.5% is 0.7575, rounded to 0.76.
    assert Redemption.commission_minor(1010, 75_000) == 76
  end

  test "exhaustively on small amounts at every half-way rate and its neighbours" do
    rates = for r <- [0, 1, 50_000, 125_000, 250_000, 500_000, 999_999, 1_000_000], do: r

    for currency <- [:USD, :CLP], amount <- 0..2_000, ppm <- rates do
      assert parity(amount, ppm, currency), "#{currency} #{amount} at #{ppm} ppm"
    end
  end

  property "agrees for every amount and ppm rate" do
    check all(
            currency <- member_of(@currencies),
            amount <- integer(0..1_000_000_000_000),
            ppm <- integer(0..1_000_000),
            max_runs: 2_000
          ) do
      assert parity(amount, ppm, currency)
    end
  end

  # ppm = 10⁶ / 2k, so amount · ppm is a half-unit tie iff amount ≡ k (mod 2k).
  defp tie(k, n), do: {2 * k * n + k, div(1_000_000, 2 * k)}

  property "agrees on exact half-unit ties, where half up and half even differ" do
    check all(
            currency <- member_of(@currencies),
            k <- member_of([1, 2, 4, 10, 25, 50]),
            n <- integer(0..10_000_000),
            max_runs: 2_000
          ) do
      {amount, ppm} = tie(k, n)
      assert rem(amount * ppm, 1_000_000) == 500_000
      assert parity(amount, ppm, currency)
    end
  end

  test "negative control: half-up rounding, the rule replaced, breaks parity on ties" do
    half_up = fn m, ppm -> div(m * ppm + 500_000, 1_000_000) end
    {amount, ppm} = tie(1, 0)

    assert {half_up.(amount, ppm), legacy_minor(amount, ppm, :CLP)} == {1, 0}
    assert Redemption.commission_minor(amount, ppm) == 0
  end
end
