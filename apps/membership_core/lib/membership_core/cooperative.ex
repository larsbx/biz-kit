defmodule MembershipCore.Cooperative do
  @moduledoc """
  Platform membership through the cooperative
  (docs/architecture/2026-12-22-membership-through-the-cooperative.md).

  A home is a business entity in a cooperative chapter. Its membership is
  derived from that entity's membership records on the cooperative's signed
  Log (`CoopSubstrate.Projections.Membership.entity_memberships/3`), and no
  host sets or renews it. A record is

      %{state: atom(), paid_through: Date.t() | nil, grace_days: non_neg_integer() | nil}

    C1 Only a confirmed `:member` whose dues are recorded counts.
    C2 With no such record the home is lapsed on every day.
    C3 Over several members of the entity, the status on each day is the
       best of theirs.

  The result is an ordinary `MembershipCore.Membership`, so `admit/3`, the
  `Seller` rules and their models decide exactly as before (C4).
  """

  alias MembershipCore.Membership

  # Before any day a host will ask about: a membership paid through it, with
  # no grace, is lapsed on every such day.
  @never ~D[0000-01-01]

  @type record :: %{
          required(:state) => atom(),
          required(:paid_through) => Date.t() | nil,
          required(:grace_days) => non_neg_integer() | nil,
          optional(atom()) => term()
        }

  @doc "The membership of `home` that its entity's cooperative `records` grant (C1-C3)."
  @spec membership(String.t(), [record()]) :: Membership.t()
  def membership(home, records) when is_binary(home) and is_list(records) do
    case for %{state: :member, paid_through: %Date{} = through, grace_days: grace} <- records,
             is_integer(grace) and grace >= 0,
             do: {through, grace_end!(through, grace)} do
      [] ->
        none(home)

      paid ->
        # C3: active until the latest paid-through day, in grace until the
        # latest end of grace; exactly the best status on every day.
        {throughs, grace_ends} = Enum.unzip(paid)
        through = Enum.max(throughs, Date)
        Membership.new(home, through, Date.diff(Enum.max(grace_ends, Date), through))
    end
  end

  # The cooperative's Log admits no dues past 9999-12-31; a record that claims
  # them is refused before any date arithmetic, which takes time in its size.
  defp grace_end!(through, grace) do
    unless Membership.fits?(through, grace),
      do: raise(ArgumentError, "a membership record must end by 9999-12-31, grace included")

    Date.add(through, grace)
  end

  @doc "The membership of a home the cooperative does not vouch for: lapsed on every day (C2)."
  @spec none(String.t()) :: Membership.t()
  def none(home), do: Membership.new(home, @never, 0)
end
