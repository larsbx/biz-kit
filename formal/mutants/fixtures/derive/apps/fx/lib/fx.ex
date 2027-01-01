defmodule Fx do
  @moduledoc "A fixture for derive.py: one node of each kind its rules name, in the scope of apply/2."
  alias Fx.Rules, as: R

  @limit 9_007_199_254_740_991
  @words ~w(a1 b2)a
  @kind :item
  @unread 7

  def apply(state, command) when is_map(state) and not is_nil(command) do
    case command do
      %{op: :add, n: n} -> add(state, n)
      %{op: :take, id: id} -> state |> take(id)
      %{op: :scale, xs: xs} -> scale(xs)
      %{op: :pick, xs: xs} -> Fx.Pick.pick(state, xs)
      _ -> {:error, :invalid_command}
    end
  end

  def unreached(x), do: x + @unread

  defp add(state, n) when n >= 0 and n <= @limit do
    cond do
      n > 10 -> {:error, :too_many}
      n == 0 or !state.open -> {:ok, %{state | count: state.count, open: state.last}}
      state.open && n < 5 || n === 7 -> {:ok, state}
      true -> {:ok, %{state | total: state.total + n * 2 - 1, last: nil, open: false}}
    end
  end

  defp take(state, id) do
    with true <- R.token?(id),
         {:ok, items} <- Map.fetch(state, :items),
         %{id: ^id, tag: _, kind: @kind, last: _last} <- List.last(items) do
      {:ok, %{state | items: Enum.reject(items, &check/1), seen: hd(items).id, words: @words}}
    else
      _ -> {:error, :unknown}
    end
  end

  defp check(item), do: is_nil(item) or item.id in [1, 2] or item.tag <> "" == "a"

  defp scale(xs) do
    ys =
      xs
      |> Enum.map(&(&1 * 3))
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&Integer.to_string/1)
      |> Enum.map(&:string.trim/1)
      |> :lists.reverse()

    {:ok, ys, [else: 0]}
  end
end

defmodule Fx.Pick do
  @moduledoc """
  Calls Elixir resolves through an alias, two imports and Kernel written out; a parenthesized chain
  operand; is_nil/1 under `!`; a chain written over two lines.
  """
  alias Enum, as: E
  import Enum, only: [filter: 2]
  import Fx.Rules, only: [short?: 1]

  def pick(state, xs) do
    ys = filter(xs, &is_nil/1)

    if (state.open and short?(state.tag)) and state.count < 9 do
      {:ok, Kernel.hd(ys), E.filter(ys, &is_nil/1)}
    else
      !is_nil(state.last) or
        state.count == 1
    end
  end
end
