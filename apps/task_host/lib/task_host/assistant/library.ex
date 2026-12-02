defmodule TaskHost.Assistant.Library do
  @moduledoc """
  The assistant's closed component library: the decoded form of
  `priv/assistant/library.json`, which the browser's OpenUI library is built
  from too. A prop's type is a string, an identifier (as the plugin tools
  accept them), an optional type, an enumeration of strings, or a list of
  named components.
  """

  @type type ::
          :string
          | :identifier
          | {:optional, type}
          | {:enum, [String.t()]}
          | {:list, [String.t()]}
  @type t :: %{
          root: String.t(),
          order: [String.t()],
          components: %{String.t() => %{description: String.t(), props: [{String.t(), type}]}}
        }

  @doc "Validates a decoded library document."
  @spec load(term) :: {:ok, t} | {:error, :invalid_library}
  def load(%{"version" => 1, "root" => root, "components" => [_ | _] = components}) do
    with {:ok, parsed} <- map_all(components, &component/1),
         names = Enum.map(parsed, &elem(&1, 0)),
         true <- length(Enum.uniq(names)) == length(names),
         library = %{root: root, order: names, components: Map.new(parsed)},
         true <- Map.has_key?(library.components, root),
         true <- Enum.all?(parsed, fn {_, c} -> refs_known?(c.props, library) end) do
      {:ok, library}
    else
      _ -> {:error, :invalid_library}
    end
  end

  def load(_), do: {:error, :invalid_library}

  defp component(%{"name" => name, "description" => d, "props" => props})
       when is_binary(name) and is_binary(d) and is_list(props) do
    with true <- Regex.match?(~r/\A[A-Z][A-Za-z0-9]*\z/, name),
         {:ok, props} <- map_all(props, &prop/1),
         true <- length(Enum.uniq_by(props, &elem(&1, 0))) == length(props) do
      {:ok, {name, %{description: d, props: props}}}
    else
      _ -> :error
    end
  end

  defp component(_), do: :error

  defp prop(%{"name" => name, "type" => type}) when is_binary(name) do
    case type(type) do
      {:ok, t} -> {:ok, {name, t}}
      :error -> :error
    end
  end

  defp prop(_), do: :error

  defp type("string"), do: {:ok, :string}
  defp type("identifier"), do: {:ok, :identifier}

  defp type(%{"optional" => t}) do
    case type(t) do
      {:ok, {:optional, _}} -> :error
      {:ok, inner} -> {:ok, {:optional, inner}}
      :error -> :error
    end
  end

  defp type(%{"enum" => [_ | _] = values}),
    do: if(Enum.all?(values, &is_binary/1), do: {:ok, {:enum, values}}, else: :error)

  defp type(%{"list" => [_ | _] = names}),
    do: if(Enum.all?(names, &is_binary/1), do: {:ok, {:list, names}}, else: :error)

  defp type(_), do: :error

  defp refs_known?(props, library) do
    Enum.all?(props, fn
      {_, {:list, names}} -> Enum.all?(names, &Map.has_key?(library.components, &1))
      {_, {:optional, {:list, names}}} -> Enum.all?(names, &Map.has_key?(library.components, &1))
      _ -> true
    end)
  end

  defp map_all(items, fun) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        _ -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      :error -> :error
    end
  end
end
