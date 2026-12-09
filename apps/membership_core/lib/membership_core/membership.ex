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
      when is_binary(home) and home != "" and is_integer(grace_days) and grace_days >= 0,
      do: %__MODULE__{home: home, paid_through: paid_through, grace_days: grace_days}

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
  def renew(%__MODULE__{} = m, %Date{} = today, days) when is_integer(days) and days > 0,
    do: %{m | paid_through: Date.add(Enum.max([m.paid_through, today], Date), days)}
end
