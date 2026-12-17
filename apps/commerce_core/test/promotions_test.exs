defmodule CommerceCore.PromotionsTest do
  use ExUnit.Case, async: true
  alias CommerceCore.Promotions

  defp line(q \\ 1), do: %{id: "L", item: "a", unit: 100, quantity: q, discount: 0}

  defp rule(id, kind, opts \\ %{}) do
    Map.merge(
      %{id: id, kind: kind, currency: "USD", priority: 0, starts: 0, ends: 10, coupon: nil},
      opts
    )
  end

  test "fees cannot finance excessive cart discounts" do
    lines = [%{unit_price: Money.new!(:USD, 100), quantity: 1, discount: Money.zero(:USD)}]

    adjustments = %{
      discount_total: Money.new!(:USD, 110),
      delivery_fee: Money.new!(:USD, 20),
      tax_total: Money.zero(:USD),
      tip: Money.zero(:USD)
    }

    assert {:error, :discount_exceeds_subtotal} =
             CommerceCore.Pricing.price(:USD, lines, adjustments)
  end

  test "historical fixed per-item menu value remains mandatory" do
    l = %{line(3) | discount: 21}
    assert {:ok, %{lines: [%{discount: 21, net: 279}], merchandise: 279}} =
             Promotions.quote("USD", [l], [], 0, [])
  end

  test "best, ordered, tie, coupon, validity and threshold" do
    rules = [
      rule("b", {:fixed, "a", 20}),
      rule("a", {:percent, "a", 2000}),
      rule("c", {:threshold, 70, 90}, %{coupon: "YES"})
    ]

    assert {:ok, %{lines: [%{net: 80, applied: [{"a", 20}]}], merchandise: 0}} =
             Promotions.quote("USD", [line()], rules, 0, ["YES"])

    assert {:ok, %{merchandise: 60}} =
             Promotions.quote("USD", [line()], rules, 0, ["YES"], :ordered)

    assert {:ok, %{merchandise: 80}} = Promotions.quote("USD", [line()], rules, 0, [])
    assert {:ok, %{merchandise: 100}} = Promotions.quote("USD", [line()], rules, 10, ["YES"])
  end

  test "same SKU buy two get one, quantities and rounding" do
    r = rule("a", {:buy_get, "a", 2, 1})
    assert {:ok, %{merchandise: 400}} = Promotions.quote("USD", [line(6)], [r], 0, [])
    p = rule("p", {:percent, "a", 3333})
    assert {:ok, %{merchandise: 67}} = Promotions.quote("USD", [line()], [p], 0, [])
  end

  test "malformed, duplicate, cross currency and excessive historical amounts reject" do
    r = rule("a", {:fixed, "a", 20})
    for {ls, rs} <- [
          {[line()], [r, r]},
          {[line(), line()], [r]},
          {[line()], [%{r | currency: "JPY"}]},
          {[%{line() | discount: 101}], []},
          {[line()], [rule("p", {:percent, "a", 10001})]},
          {[line()], [rule("p", {:buy_get, "a", 0, 1})]},
          {[line()], [%{}]}
        ] do
      assert {:error, :invalid_promotion_input} = Promotions.quote("USD", ls, rs, 0, [])
    end
  end

  test "bounded exhaustive permutation and bounds controls" do
    for q <- 1..5, a <- 0..12, b <- 0..12, policy <- [:best, :ordered] do
      r = rule("a", {:fixed, "a", a * 20})
      s = rule("b", {:threshold, b * 10, b * 50})
      assert {:ok, result} = Promotions.quote("USD", [line(q)], [r, s], 0, [], policy)
      assert {:ok, ^result} = Promotions.quote("USD", [line(q)], [s, r], 0, [], policy)
      assert result.merchandise >= 0
      assert result.cart_discount <= result.subtotal
      assert result.subtotal <= 100 * q
    end
  end
end
