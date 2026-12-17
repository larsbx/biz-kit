defmodule RestaurantCore.Menu do
  @moduledoc """
  The signed pickup menu wire format. Amounts are opaque integer minor units.
  A publication replaces the whole menu at the next revision. An item may
  carry welcome-ladder `tags` (`RestaurantCore.Welcome`).

  A merchant may instead keep its menu in a product-neutral catalog
  (`RestaurantCatalogProductPutV1`). `catalog?/1` is what a restaurant
  catalog holds after every product: each product is named, carries only
  welcome tags, has one price and no variants or modifiers, and all prices
  share one currency. `from_catalog/2` reads its published products as menu
  items.
  """

  alias RestaurantCore.Welcome

  def valid?(currency, items) when is_binary(currency) and is_list(items) do
    Regex.match?(~r/\A[A-Z]{3}\z/, currency) and length(items) <= 200 and
      Enum.all?(items, &item?/1) and unique?(items, "id") and unique?(items, "sku")
  end

  def valid?(_, _), do: false

  @doc "Whether plain catalog products (`CommerceCore.CatalogAdmission.products/2`) form a restaurant menu."
  def catalog?([_ | _] = products) do
    Enum.all?(products, &product?/1) and
      length(Enum.uniq_by(products, &Map.keys(&1.prices))) == 1
  end

  def catalog?(_), do: false

  defp product?(%{prices: prices, name: name, tags: tags} = p) when map_size(prices) == 1 do
    [price] = Map.values(prices)

    p.variants == 0 and p.modifier_groups == 0 and identifier?(p.id) and identifier?(p.sku) and
      is_binary(name) and tags?(tags) and Regex.match?(~r/\A[A-Z]{3}\z/, hd(Map.keys(prices))) and
      price in 1..100_000_000
  end

  defp product?(_), do: false

  @doc "A restaurant catalog at `revision` as a menu: its published products as items."
  def from_catalog(revision, [%{prices: prices} | _] = products) do
    %{
      revision: revision,
      currency: hd(Map.keys(prices)),
      items:
        for %{visibility: :published} = p <- products do
          %{
            "id" => p.id,
            "sku" => p.sku,
            "name" => p.name,
            "price_minor" => hd(Map.values(p.prices)),
            "tags" => p.tags
          }
        end
    }
  end

  defp item?(%{"id" => id, "sku" => sku, "name" => name, "price_minor" => price} = item) do
    discount = Map.get(item, "discount_minor", 0)

    Map.keys(item) -- ~w(id sku name price_minor discount_minor tags) == [] and
      tags?(Map.get(item, "tags", [])) and
      identifier?(id) and identifier?(sku) and is_binary(name) and byte_size(name) in 1..160 and
      String.valid?(name) and String.trim(name) != "" and
      is_integer(price) and price in 1..100_000_000 and
      is_integer(discount) and discount in 0..price
  end

  defp item?(_), do: false

  defp tags?(tags),
    do: is_list(tags) and tags -- Welcome.tags() == [] and Enum.uniq(tags) == tags

  defp identifier?(id),
    do: is_binary(id) and byte_size(id) in 1..64 and Regex.match?(~r/\A[A-Za-z0-9_.-]+\z/, id)

  defp unique?(items, key), do: length(Enum.uniq_by(items, & &1[key])) == length(items)
end
