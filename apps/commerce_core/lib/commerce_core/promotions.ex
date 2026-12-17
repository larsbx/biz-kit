defmodule CommerceCore.Promotions do
  @moduledoc """
  Pure unsigned promotion quote in integer minor units. Historical line discounts
  are mandatory inputs; new offers never replace or modify signed menu history.
  The caller must supply authenticated, merchant-scoped rules and evaluation time.
  No redemption, persistence, payment, or authority is conferred.
  """

  @doc """
  Lines: unique binary id, item, unit, quantity, discount (existing line total).
  Rules: unique binary id, currency, priority, starts, ends, coupon (nil or code),
  and kind. Kinds are {:fixed, item, minor}, {:percent, item, bps},
  {:buy_get, item, x, y} (same-line same-SKU free units), {:threshold, minimum, minor}.
  Policies are :best or :ordered; cart threshold uses frozen post-line subtotal.
  """
  def quote(currency, lines, rules, time, coupons, policy \\ :best)

  def quote(currency, lines, rules, time, coupons, policy)
      when is_binary(currency) and is_list(lines) and is_list(rules) and
             is_integer(time) and is_list(coupons) and policy in [:best, :ordered] do
    if lines != [] and Enum.all?(lines, &valid_line?/1) and unique?(lines) and
         Enum.all?(rules, &valid_rule?/1) and unique?(rules) and
         Enum.all?(coupons, &is_binary/1) and Enum.all?(rules, &(&1.currency == currency)) do
      active =
        rules
        |> Enum.filter(fn r ->
          r.starts <= time and time < r.ends and (is_nil(r.coupon) or r.coupon in coupons)
        end)
        |> Enum.sort_by(&{&1.priority, &1.id})

      priced =
        lines
        |> Enum.sort_by(& &1.id)
        |> Enum.map(fn l ->
          balance = l.unit * l.quantity - l.discount
          {net, applied} = select(balance, active, &line_offer(&1, l, &2), policy)
          %{id: l.id, discount: l.unit * l.quantity - net, net: net, applied: applied}
        end)

      subtotal = Enum.sum(Enum.map(priced, & &1.net))
      {net, applied} = select(subtotal, active, &cart_offer(&1, subtotal, &2), policy)

      {:ok, %{lines: priced, subtotal: subtotal, cart_discount: subtotal - net,
              merchandise: net, cart_applied: applied}}
    else
      {:error, :invalid_promotion_input}
    end
  end

  def quote(_, _, _, _, _, _), do: {:error, :invalid_promotion_input}

  defp nat?(n), do: is_integer(n) and n >= 0
  defp pos?(n), do: is_integer(n) and n > 0
  defp unique?(xs), do: length(xs) == MapSet.size(MapSet.new(xs, & &1.id))

  defp valid_line?(%{id: id, item: item, unit: u, quantity: q, discount: d}),
    do: is_binary(id) and is_binary(item) and nat?(u) and pos?(q) and nat?(d) and d <= u * q

  defp valid_line?(_), do: false

  defp valid_rule?(%{id: id, currency: c, priority: p, starts: s, ends: e, coupon: code, kind: k}),
    do: is_binary(id) and is_binary(c) and is_integer(p) and is_integer(s) and
      is_integer(e) and s < e and (is_nil(code) or is_binary(code)) and valid_kind?(k)

  defp valid_rule?(_), do: false

  defp valid_kind?({:fixed, item, a}), do: is_binary(item) and nat?(a)
  defp valid_kind?({:percent, item, b}), do: is_binary(item) and nat?(b) and b <= 10_000
  defp valid_kind?({:buy_get, item, x, y}), do: is_binary(item) and pos?(x) and pos?(y)
  defp valid_kind?({:threshold, t, a}), do: nat?(t) and nat?(a)
  defp valid_kind?(_), do: false

  defp line_offer(%{kind: {:fixed, item, a}}, %{item: item, quantity: q}, _), do: a * q
  defp line_offer(%{kind: {:percent, item, b}}, %{item: item}, balance),
    do: div(balance * b, 10_000)

  defp line_offer(%{kind: {:buy_get, item, x, y}}, %{item: item, quantity: q, unit: u}, _),
    do: div(q, x + y) * y * u

  defp line_offer(_, _, _), do: 0

  defp cart_offer(%{kind: {:threshold, t, a}}, subtotal, _) when subtotal >= t, do: a
  defp cart_offer(_, _, _), do: 0

  defp select(balance, rules, offer, :best) do
    {id, amount} =
      Enum.reduce(rules, {nil, 0}, fn r, {_, best} = acc ->
        d = min(balance, offer.(r, balance))
        if d > best, do: {r.id, d}, else: acc
      end)

    {balance - amount, if(amount == 0, do: [], else: [{id, amount}])}
  end

  defp select(balance, rules, offer, :ordered) do
    {remaining, applied} =
      Enum.reduce(rules, {balance, []}, fn r, {net, acc} ->
        d = min(net, offer.(r, net))
        {net - d, if(d == 0, do: acc, else: [{r.id, d} | acc])}
      end)

    {remaining, Enum.reverse(applied)}
  end
end
