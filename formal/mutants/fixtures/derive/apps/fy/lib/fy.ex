defmodule Fy.Hook do
  @moduledoc "A macro: it defines code, so derive.py reads none of the lib that holds it."
  defmacro __before_compile__(_env), do: nil
end

defmodule Fy.Helper do
  @moduledoc "A reference to Module in a function: it may change another module as that compiles."
  def set(m), do: Module.put_attribute(m, :x, 5)
end

defmodule Fy do
  @moduledoc "A body with statements other than def, defp, `@name value`, alias, import, require and defmodule."
  @before_compile Fy.Hook
  limit = 7
  @limit limit
  for v <- [7], do: @x(v)
  defstruct limit: 10
  defdelegate set(m), to: Fy.Helper
  use GenServer
  Module.put_attribute(__MODULE__, :put, 4)

  defmodule Nested do
    Module.put_attribute(Fy, :x, 5)
  end

  def run(n), do: n > @limit
end

defimpl String.Chars, for: Fy do
  def to_string(_), do: "fy"
end

defmodule Fy.Err do
  defexception [:message]
end

defmodule Fy.Req do
  @moduledoc "require is read; Module reached through a quoted atom is referred to all the same."
  require Integer
  def odd(n), do: Integer.is_odd(n)
  def quoted(m), do: :"Elixir.Module".delete_attribute(m, :x)
end
