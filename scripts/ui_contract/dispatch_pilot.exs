defmodule BizKit.UI.DispatchPilot do
  @moduledoc """
  Offline metadata mapping of three explicitly allowed OpenAPI read schemas.
  It does not fetch records, authorize access, or render consent controls.
  """
  alias DispatchWeb.Schemas.{Trip, TripList, LocationConsent}

  @allowed [Trip, TripList, LocationConsent]
  def descriptor(module) when module in @allowed do
    case shape(module.schema(), 0) do
      {:ok, fields} -> {:ok, %{source: module, version: 1, effect: :offline_only,
                              disclosure: :host_required, shape: fields}}
      error -> error
    end
  end
  def descriptor(_), do: {:error, :unmapped_schema}

  defp shape(_, d) when d > 8, do: {:error, :depth}
  defp shape(module, d) when module in @allowed, do: shape(module.schema(), d + 1)
  defp shape(%OpenApiSpex.Schema{} = s, d) do
    # Only the subset used by these closed read models is admitted.
    case s do
      %{type: :object, additionalProperties: false, properties: props, required: req}
          when is_map(props) and is_list(req) ->
        if MapSet.subset?(MapSet.new(req), MapSet.new(Map.keys(props))) and
             length(req) == length(Enum.uniq(req)) do
          Enum.reduce_while(props, {:ok, %{}}, fn {name, field}, {:ok, acc} ->
            case shape(field, d + 1) do
              {:ok, f} -> {:cont, {:ok, Map.put(acc, name, %{required: name in req, mode: :internal, shape: f})}}
              error -> {:halt, error}
            end
          end)
          |> case do
            {:ok, fields} -> {:ok, {:object, fields}}
            error -> error
          end
        else
          {:error, :invalid_required}
        end
      %{type: :array, items: item} ->
        with {:ok, f} <- shape(item, d + 1), do: {:ok, {:array, f}}
      %{allOf: [module], nullable: true} when module in @allowed ->
        with {:ok, f} <- shape(module, d + 1), do: {:ok, {:nullable, f}}
      %{type: :string, enum: values} when is_list(values) ->
        {:ok, {:enum, values}}
      %{type: :string, format: format} when format in [:uuid, :"date-time"] ->
        if s.nullable == true, do: {:ok, {:nullable, format}}, else: {:ok, format}
      _ -> {:error, :unsupported_schema}
    end
  end
  defp shape(_, _), do: {:error, :unsupported_schema}
end
