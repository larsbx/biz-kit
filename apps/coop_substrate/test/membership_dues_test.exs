defmodule CoopSubstrate.MembershipDuesTest do
  @moduledoc """
  Platform membership dues live on the cooperative's Log
  (docs/architecture/2026-12-22-membership-through-the-cooperative.md): a
  steward-signed `MembershipDuesPaid` extends a membership's paid-through day
  from the later of the payment day and the day already paid through (G7),
  and is refused at the append gate for an unknown or terminal membership.
  Lifecycle events keep the dues; dues never change the lifecycle state.
  """

  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.Log
  alias CoopSubstrate.Projections.Membership

  @chapter "chapter-genesis"
  @entity "E-carrier-1"
  @member "M-ada"

  setup do
    steward = new_member("steward")
    member = new_member("member")

    {:ok, _} =
      Log.append(
        signed_event(steward, "EntityRegistered", %{
          "entity_id" => @entity,
          "class" => "carriers_coop"
        })
      )

    {:ok, _} =
      Log.append(signed_event(member, "MemberRegistered", registration_payload(@member, member)))

    %{steward: steward, member: member}
  end

  defp ids, do: %{"member_id" => @member, "entity_id" => @entity}

  defp confirm!(%{steward: steward, member: member}) do
    {:ok, _} =
      Log.append(
        signed_event(steward, "MembershipInvited", Map.put(ids(), "class", "carriers_coop"))
      )

    {:ok, _} = Log.append(signed_event(member, "MembershipProbationStarted", ids()))
    {:ok, _} = Log.append(multi_signed_event([member, steward], "MembershipConfirmed", ids()))
    :ok
  end

  defp dues(steward, paid_on, days, grace \\ 14) do
    signed_event(
      steward,
      "MembershipDuesPaid",
      Map.merge(ids(), %{"paid_on" => paid_on, "days" => days, "grace_days" => grace})
    )
  end

  defp record do
    {:ok, state} = Log.replay(Membership)
    Membership.membership(state, @chapter, @member, @entity)
  end

  defp assert_rejected(envelope, reason) do
    head = Log.head()
    assert {:error, {:reject, _index, ^reason}} = Log.append(envelope)
    assert Log.head() == head
  end

  test "a payment sets the paid-through day and grace, and leaves the state alone", ctx do
    :ok = confirm!(ctx)
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-10", 365))

    assert %{state: :member, paid_through: ~D[2027-01-10], grace_days: 14} = record()
  end

  test "G7: a payment extends from the later of the payment day and the paid-through day", ctx do
    :ok = confirm!(ctx)
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-10", 30))
    # Paid early: extends from the paid-through day.
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-20", 30))
    assert %{paid_through: ~D[2026-03-11]} = record()
    # Paid after lapsing: extends from the payment day.
    {:ok, _} = Log.append(dues(ctx.steward, "2026-06-01", 30, 7))
    assert %{paid_through: ~D[2026-07-01], grace_days: 7} = record()
  end

  test "lifecycle events keep the dues", ctx do
    :ok = confirm!(ctx)
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-10", 365))
    {:ok, _} = Log.append(signed_event(ctx.member, "HardshipDeclared", ids()))

    assert %{state: :hardship, paid_through: ~D[2027-01-10], grace_days: 14} = record()
  end

  test "dues need a membership record", ctx do
    assert_rejected(dues(ctx.steward, "2026-01-10", 30), {:no_membership, @member, @entity})
  end

  test "dues are refused once the membership has ended", ctx do
    :ok = confirm!(ctx)
    {:ok, _} = Log.append(signed_event(ctx.member, "MembershipDeparted", ids()))

    assert_rejected(dues(ctx.steward, "2026-01-10", 30), {:membership_ended, :departed})
  end

  test "dues must name a real day, a positive period and non-negative grace", ctx do
    :ok = confirm!(ctx)

    for {paid_on, days, grace} <- [
          {"2026-02-30", 30, 0},
          {"soon", 30, 0},
          {"2026-01-10", 0, 0},
          {"2026-01-10", 30, -1}
        ] do
      assert_rejected(dues(ctx.steward, paid_on, days, grace), :malformed_dues)
    end
  end

  test "oversized dues are refused at the gate, quickly, and never folded", ctx do
    :ok = confirm!(ctx)

    for {days, grace} <- [{10 ** 18, 0}, {30, 10 ** 18}, {2 ** 63 - 1, 2 ** 63 - 1}] do
      assert_rejected(dues(ctx.steward, "2026-01-10", days, grace), :dues_out_of_range)
    end

    assert %{paid_through: nil, grace_days: nil} = record()
  end

  test "dues may run to 9999-12-31, grace included, and no further", ctx do
    :ok = confirm!(ctx)
    last = Date.diff(~D[9999-12-31], ~D[2026-01-10])
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-10", last - 7, 7))
    assert %{paid_through: ~D[9999-12-24], grace_days: 7} = record()

    # G7 extends from the paid-through day, so even one more day overruns.
    assert_rejected(dues(ctx.steward, "2026-01-10", 1, 7), :dues_out_of_range)
    assert %{paid_through: ~D[9999-12-24]} = record()
  end

  test "only a steward records dues", ctx do
    :ok = confirm!(ctx)
    payload = Map.merge(ids(), %{"paid_on" => "2026-01-10", "days" => 30, "grace_days" => 0})

    # A member-signed payment is not even a well-formed envelope of this type.
    assert_raise MatchError, ~r/roles_mismatch/, fn ->
      signed_event(ctx.member, "MembershipDuesPaid", payload)
    end

    assert %{paid_through: nil, grace_days: nil} = record()
  end

  test "the entity's records, one per member, are what a home's membership is derived from",
       ctx do
    :ok = confirm!(ctx)
    {:ok, _} = Log.append(dues(ctx.steward, "2026-01-10", 365))
    {:ok, state} = Log.replay(Membership)

    assert [
             %{
               member_id: @member,
               state: :member,
               class: "carriers_coop",
               paid_through: ~D[2027-01-10],
               grace_days: 14
             }
           ] = Membership.entity_memberships(state, @chapter, @entity)

    assert Membership.entity_memberships(state, @chapter, "E-unknown") == []
  end
end
