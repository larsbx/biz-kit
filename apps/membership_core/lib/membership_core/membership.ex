defmodule MembershipCore.Membership do
  @moduledoc """
  A home's platform membership: the first day it is no longer paid for and the
  days of grace after that. Its status is a pure function of the day.
  """

  @enforce_keys [:home, :paid_through, :grace_days]
  defstruct @enforce_keys

  @type status :: :active | :grace | :lapsed
  @type t :: %__MODULE__{home: String.t(), paid_through: Date.t(), grace_days: non_neg_integer()}

  @spec new(String.t(), Date.t(), non_neg_integer()) :: t()
  def new(home, %Date{} = paid_through, grace_days)
      when is_binary(home) and home != "" and is_integer(grace_days) and grace_days >= 0 do
    beyond!(paid_through, grace_days)
    %__MODULE__{home: home, paid_through: paid_through, grace_days: grace_days}
  end

  def new(_home, _paid_through, _grace_days),
    do:
      raise(
        ArgumentError,
        "a membership is a home id, a paid-through date and non-negative grace days"
      )

  @doc "`:active` before the paid-through day, `:grace` for `grace_days` after it, then `:lapsed`."
  @spec status(t(), Date.t()) :: status()
  def status(%__MODULE__{} = m, %Date{} = today) do
    cond do
      Date.before?(today, m.paid_through) -> :active
      Date.before?(today, Date.add(m.paid_through, m.grace_days)) -> :grace
      true -> :lapsed
    end
  end

  @doc "A payment for `days` (G7): from the later of `today` and the paid-through day."
  @spec renew(t(), Date.t(), pos_integer()) :: t()
  def renew(%__MODULE__{} = m, %Date{} = today, days) when is_integer(days) and days > 0 do
    beyond!(Enum.max([m.paid_through, today], Date), days + m.grace_days)
    %{m | paid_through: Date.add(Enum.max([m.paid_through, today], Date), days)}
  end

  @last ~D[9999-12-31]

  @doc """
  Whether a membership paid through `through` with `grace` days of grace ends
  by #{@last}, the last day with a four-digit ISO 8601 date. Integer
  arithmetic on day numbers, never `Date.add/2`, which takes time in the
  size of its argument.
  """
  @spec fits?(Date.t(), integer()) :: boolean()
  def fits?(%Date{} = through, grace) when is_integer(grace) and grace >= 0,
    do: Date.to_gregorian_days(through) + grace <= Date.to_gregorian_days(@last)

  def fits?(_through, _grace), do: false

  defp beyond!(through, grace) do
    unless fits?(through, grace),
      do: raise(ArgumentError, "a membership must end by #{@last}, grace included")
  end
end
