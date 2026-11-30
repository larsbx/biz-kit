defmodule BizKit.UI.CommercePilot do
  @moduledoc "Offline shape of the existing catalog V1 wire; never grants publication."
  alias BizKit.UI.Value

  @id {:text, 1, 128}
  @positive {:integer, 1, 9_007_199_254_740_991}
  @price {:object, %{"currency" => {:enum, ~w(USD EUR CLP)}, "minor_units" => @positive}, %{}}
  @prices {:list, @price, 1, 16}
  @variant {:object, %{"id" => @id, "sku" => @id, "prices" => @prices}, %{}}
  @schema {:object, %{
    "schema" => {:literal, "bizkit.catalog.product.v1"}, "merchant" => @id,
    "expected_version" => {:integer, 0, 9_007_199_254_740_991},
    "id" => @id, "sku" => @id, "visibility" => {:enum, ~w(published hidden disabled)},
    "prices" => @prices, "variants" => {:list, @variant, 0, 64}, "tax_context" => @id
  }, %{}}

  def descriptor do
    %{version: 1, source: "bizkit.catalog.product.v1", effect: :offline_only,
      schema: @schema, context: ~w(schema merchant expected_version id),
      inputs: ~w(sku visibility prices variants tax_context)}
  end

  def shape?(wire) do
    Value.valid?(@schema, wire) and unique_prices?(wire["prices"]) and
      Enum.all?(wire["variants"], &unique_prices?(&1["prices"]))
  end

  defp unique_prices?(prices) do
    currencies = Enum.map(prices, & &1["currency"])
    length(currencies) == length(Enum.uniq(currencies))
  end

  # Call only with verified host context in a real host; no writer is invoked.
  def preview(wire, trusted) do
    if shape?(wire), do: CommerceCore.CatalogWire.decode(wire, trusted),
      else: {:error, :invalid_ui_shape}
  end
end
