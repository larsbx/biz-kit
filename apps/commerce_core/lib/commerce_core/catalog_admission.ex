defmodule CommerceCore.CatalogAdmission do
  @moduledoc """
  Pure rules for a signed, product-neutral catalog (`CommerceCatalogProductPutV1`
  for group-buy sellers, `RestaurantCatalogProductPutV1` for restaurants).

  A host keeps `catalogs`, a map from its own scope key (for example
  `{chapter, merchant}`) to a `CommerceCore.Catalog`, and folds each admitted
  event with `put/4`. The merchant is the one bound to the event's signer,
  never one the payload names alone: `CatalogWire.decode/2` refuses a payload
  for any other merchant. Publication authority is the signer's grant, so a
  granted signer may publish.

  `offer_price/5` binds a fixed-price offer to the catalog: once a merchant
  has published, an offer must name a published product or variant SKU at
  exactly its current price in the offer's currency. Before the first
  publication an offer is unconstrained, so history admitted earlier replays
  unchanged.

  Discount rules are out of scope (#514).
  """

  alias CommerceCore.{Catalog, CatalogWire}

  @doc "Admit one product wire at the merchant's next revision."
  def put(catalogs, key, merchant, wire) when is_map(catalogs) do
    with {:ok, %{expected_version: expected, product: product}} <-
           CatalogWire.decode(wire, %{merchant: merchant, allow_publish: true}),
         {:ok, catalog} <- current(catalogs, key, merchant),
         {:ok, catalog} <- Catalog.put(catalog, merchant, expected, product) do
      {:ok, Map.put(catalogs, key, catalog)}
    end
  end

  @doc "The catalog revision under `key`; 0 before the first publication."
  def version(catalogs, key) do
    case catalogs do
      %{^key => %{version: version}} -> version
      _ -> 0
    end
  end

  @doc """
  The products under `key` as plain data for hosts that do not link this
  kernel's types, sorted by id, or `nil` before the first publication. Each
  price is an integer count of the currency's minor units, keyed by its code.
  """
  def products(catalogs, key) do
    case catalogs do
      %{^key => catalog} ->
        catalog.products |> Map.values() |> Enum.sort_by(& &1.id) |> Enum.map(&plain/1)

      _ ->
        nil
    end
  end

  defp plain(product) do
    %{
      id: product.id,
      sku: product.sku,
      name: Map.get(product, :name),
      tags: Map.get(product, :tags, []),
      visibility: product.visibility,
      variants: length(product.variants),
      modifier_groups: length(product.modifier_groups),
      prices:
        Map.new(product.prices, fn {code, money} -> {Atom.to_string(code), minor(money)} end)
    }
  end

  defp minor(money) do
    {_code, units, _exponent, _remainder} = Money.to_integer_exp(money)
    units
  end

  @doc "`:ok` when an offer at `unit_minor` agrees with the catalog under `key`."
  def offer_price(catalogs, key, sku, currency_code, unit_minor) do
    case catalogs do
      %{^key => catalog} -> bound_price(catalog, sku, currency_code, unit_minor)
      _ -> :ok
    end
  end

  defp current(catalogs, key, merchant) do
    case catalogs do
      %{^key => catalog} -> {:ok, catalog}
      _ -> Catalog.new(merchant)
    end
  end

  defp bound_price(_catalog, _sku, _currency_code, unit_minor) when not is_integer(unit_minor),
    do: {:error, :offer_price_not_catalog_price}

  defp bound_price(catalog, sku, currency_code, unit_minor) do
    with {:ok, product, variant} <- by_sku(catalog, sku),
         {:ok, currency} <- currency(currency_code),
         {:ok, quote} <- Catalog.quote(catalog, catalog.merchant, product, variant, currency) do
      if Money.equal?(quote.unit_price, Money.from_integer(unit_minor, currency)),
        do: :ok,
        else: {:error, :offer_price_not_catalog_price}
    end
  end

  defp by_sku(catalog, sku) do
    Enum.find_value(catalog.products, {:error, :unknown_catalog_sku}, fn {id, product} ->
      cond do
        product.sku == sku -> {:ok, id, nil}
        variant = Enum.find(product.variants, &(&1.sku == sku)) -> {:ok, id, variant.id}
        true -> nil
      end
    end)
  end

  defp currency(code) do
    case CatalogWire.currency(code) do
      {:ok, currency} -> {:ok, currency}
      :error -> {:error, :currency_not_offered}
    end
  end
end
