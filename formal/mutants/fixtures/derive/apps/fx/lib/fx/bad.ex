defmodule Fx.Bad do
  @moduledoc "Each function holds a node no rule of derive.py names: as a surface, it stops the tool."

  def float(x), do: x * 1.5
  def divide(x), do: x / 2
  def negative, do: -1
  def quoted, do: :"an atom"
  def heredoc, do: """
  text
  """
  def interpolated(x), do: ~r/#{x}1/
  def guarded(x) do
    with {:ok, _} when x > 0 <- x, do: x
  end

  def dynamic(module), do: module.run(1)
  def halve(xs), do: Enum.map(xs, &(&1 / 2))
  def greet(x), do: "hi #{x}"
  def share(xs, x), do: Enum.map(xs, &(x / &1))
  def anon(f), do: f.(1)
  def comp(xs), do: for(x <- xs, do: x)
  def nope(n), do: Fx.Inc.nope(n)

  def me, do: __MODULE__
  def halves(xs), do: Enum.map(xs, &(div(&1, 2) / 2))
  def applied(f), do: apply(f, [1])
end

defmodule Fx.Bits do
  @moduledoc "Operators Elixir parses that no rule or structure row of derive.py names: as a surface, they stop it."
  import Bitwise

  def flip(n), do: ~~~n
  def xor(n), do: n ^^^ 5
end

defmodule Fx.Calls do
  @moduledoc "Operators not written as operators: Elixir resolves each to one, so as a surface each stops derive.py."

  def plus(n), do: n |> Kernel.+(1)
  def less(n), do: Kernel.<(n, 3)
  def both(a, b), do: Kernel.and(a, b)
  def inv(n), do: Kernel.not(n)
  def half(n), do: Kernel./(n, 2)
  def sum(xs), do: Enum.reduce(xs, 0, &+/2)
  def sum2(xs), do: Enum.reduce(xs, 0, &Kernel.+/2)
  def at, do: &@/1
  def at2, do: &Kernel.@/1
  @k Kernel
  def capk(xs), do: Enum.reduce(xs, 0, &@k.+/2)
  def pipek(b), do: b |> @k.not
  def le(n), do: :erlang."=<"(n, 3)
  def same(xs), do: Enum.sort(xs, &:erlang."=:="/2)
  def bits(a, b), do: Bitwise.band(a, b)
end

defmodule Fx.Attrs do
  @moduledoc "Module attributes a surface reads, however `@` is written, or read in another attribute's value."
  Kernel.@(lim(3))
  @base 1
  @pair [@base, 2]

  def over(n), do: n > @lim
  def pair, do: @pair
  def none, do: @none
end

defmodule Fx.Piped do
  @moduledoc "A call with no parentheses through a variable module, piped into: not a field access."
  def piped(m, n), do: n |> m.f
end

defmodule Fx.Inc do
  @moduledoc "A function an attribute's value calls when its module compiles."
  def inc(n), do: n + 1
end

defmodule Fx.Calc do
  @moduledoc "An attribute whose value calls a lib function: that function is in scope."
  @calc Fx.Inc.inc(5)

  def calc, do: @calc
end

defmodule Fx.Erl do
  @moduledoc "Calls to :erlang, which Elixir compiles operators, guards and inlined functions to: each stops derive.py."
  def both(a, b), do: :erlang.andalso(a, b)
  def first(xs), do: :erlang.hd(xs)
end

defmodule Fx.Dflt do
  @moduledoc "Defaults on a head without a body: a call at the shorter arity reaches every clause of the full one."
  def run(x), do: f(x)
  defp f(a, b \\ 1)
  defp f(a, b) when a > 0, do: a + b
  defp f(a, b), do: a - b
end

defmodule Fx.Val do
  @moduledoc "A module of the lib as a value: the code run through it is not followed, so each stops derive.py."
  @m Fx.Inc
  def capture(xs), do: Enum.map(xs, Function.capture(Fx.Inc, :inc, 1))
  def held(n), do: @m.inc(n)
end

defmodule Fx.Order do
  @moduledoc "A read sees the last definition before it in the file; before any, it is nil and stops derive.py."
  def early, do: @late
  @late 1
  @twice 1
  def first, do: @twice
  @twice 2
  def second, do: @twice
end
