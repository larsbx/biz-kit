defmodule BizKit.UI.InventoryPilot do
  @moduledoc """
  Offline mapping for InventoryCore.Wire receive V1. The wire decoder owns
  validation. No authorization or inventory application is performed.
  """
  alias BizKit.UI.FieldAlgebra

  @context %{"schema" => :string, "op" => :string, "id" => :string,
             "expected_version" => :int, "merchant" => :string, "item" => :string,
             "unit" => :string}
  @inputs %{"location" => :string, "quantity" => :positive_int}

  def rules do
    Map.merge(fields(@context, :context), fields(@inputs, :input))
  end

  def descriptor do
    %{version: 1, id: "inventory.receive", effect: :offline_only,
      fields: rules()}
  end

  def validate(%{version: 1, id: "inventory.receive", effect: :offline_only,
                 fields: fields} = d) when map_size(d) == 4,
    do: FieldAlgebra.check(fields, rules())

  def validate(_), do: false

  defp fields(types, mode) do
    Map.new(types, fn {name, type} ->
      {name, %{type: type, required: true, mode: mode}}
    end)
  end
end
