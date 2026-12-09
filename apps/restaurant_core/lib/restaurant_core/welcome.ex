defmodule RestaurantCore.Welcome do
  @moduledoc """
  The welcome ladder: how a restaurant wins a customer without discounting
  its menu. Pure. A signed-in customer's first three paid visits to a
  merchant each carry one gift the customer picks from the items the
  merchant tagged for that rung:

    1. one `top_tier` item, free;
    2. one `entree` at half price (the merchant keeps the odd minor unit);
    3. one `dessert`, free.

  A visit is a placed order that has not been cancelled. A gift rides on a
  paid order (at least one non-gift line), is one unit, and is signed as its
  own line marked `"gift" => true` at the gift price with no discount, so
  totals stay what the customer pays. Guests (`guest:` principals) carry no
  identity to count visits by and get no gift. Skipping the gift still uses
  the visit.
  """

  @ladder [{"top_tier", :free}, {"entree", :half}, {"dessert", :free}]
  @tags Enum.map(@ladder, &elem(&1, 0))

  @doc "The tags a menu item may carry."
  def tags, do: @tags

  @doc "The rung a customer with `visits` prior visits is on, or nil once climbed."
  def rung(visits) when is_integer(visits) and visits >= 0, do: Enum.at(@ladder, visits)

  @doc "What the customer pays for a gift of an item priced `price`."
  def price(price, :free) when is_integer(price), do: 0
  def price(price, :half) when is_integer(price), do: price - div(price, 2)

  @doc "Whether `principal` can climb the ladder."
  def eligible?("guest:" <> _), do: false
  def eligible?(principal), do: is_binary(principal) and principal != ""

  @doc "Whether an item carries `tag`."
  def tagged?(item, tag), do: tag in Map.get(item, "tags", [])

  @doc "The items a customer on `rung` may pick from."
  def choices(items, {tag, _}), do: Enum.filter(items, &tagged?(&1, tag))
  def choices(_, nil), do: []

  @doc """
  Whether the signed gift lines of an order are the ladder's: `:ok`, or the
  refusal. `items` maps item ids to signed menu items; `visits` counts the
  principal's prior visits to the merchant.
  """
  def check(lines, items, principal, visits) do
    case Enum.split_with(lines, &gift?/1) do
      {[], _} -> :ok
      {[_, _ | _], _} -> {:error, :one_welcome_gift}
      {[_], []} -> {:error, :welcome_gift_needs_paid_order}
      {[gift], _paid} -> gift(gift, items, principal, visits)
    end
  end

  defp gift(line, items, principal, visits) do
    with true <- eligible?(principal) or {:error, :welcome_gift_needs_sign_in},
         {tag, kind} when is_binary(tag) <- rung(visits) || {:error, :welcome_ladder_climbed},
         %{} = item <- items[line["item_id"]] || {:error, :welcome_gift_not_offered},
         true <- tagged?(item, tag) or {:error, :welcome_gift_not_offered},
         true <-
           (line["name"] == item["name"] and line["quantity"] == 1 and
              line["unit_minor"] == price(item["price_minor"], kind) and
              line["discount_minor"] == 0) or {:error, :menu_line_mismatch} do
      :ok
    end
  end

  @doc "Whether a signed line is a gift."
  def gift?(line), do: Map.get(line, "gift") == true
end
