defmodule MembershipCoreTest do
  # Contract of membership_core (docs/architecture/2026-12-09-membership-core-gate.md):
  # one describe per rule G1-G7, each the rule the Quint model and the Lean twin
  # state for membership_core.gate.
  use ExUnit.Case, async: true

  alias MembershipCore.{Membership, Seller}

  @day ~D[2026-12-01]
  # Paid through @day + 2 (exclusive), one day of grace: active on days 0-1,
  # in grace on day 2, lapsed from day 3.
  defp membership, do: Membership.new("acme", Date.add(@day, 2), 1)
  defp on(n), do: Date.add(@day, n)
  defp seller, do: Seller.new(membership())

  defp published(ids) do
    Enum.reduce(ids, seller(), fn id, s ->
      {:ok, s} = Seller.publish(s, id, on(0))
      s
    end)
  end

  describe "status: active, then grace, then lapsed" do
    test "follows the paid-through day and the grace days" do
      assert Enum.map(0..4, &Membership.status(membership(), on(&1))) ==
               [:active, :active, :grace, :lapsed, :lapsed]
    end

    test "no grace days: lapsed the day payment ends" do
      m = Membership.new("acme", on(2), 0)
      assert Membership.status(m, on(1)) == :active
      assert Membership.status(m, on(2)) == :lapsed
    end

    test "a membership ends by 9999-12-31, grace included, checked without date arithmetic" do
      assert Membership.fits?(~D[9999-12-24], 7)
      refute Membership.fits?(~D[9999-12-24], 8)
      refute Membership.fits?(@day, 10 ** 30)
      assert_raise ArgumentError, fn -> Membership.new("acme", ~D[9999-12-31], 1) end
      assert_raise ArgumentError, fn -> Membership.new("acme", @day, 10 ** 30) end
      assert_raise ArgumentError, fn -> Membership.renew(membership(), @day, 10 ** 30) end
    end

    test "refuses a malformed membership" do
      assert_raise ArgumentError, fn -> Membership.new("", on(2), 1) end
      assert_raise ArgumentError, fn -> Membership.new("acme", on(2), -1) end
    end
  end

  describe "G1 local: a local command is admitted whatever the membership (M1)" do
    test "on every day, active, in grace and lapsed" do
      for n <- 0..10, command <- [:post_entry, :export, :restore, :run_extension] do
        assert MembershipCore.admit({:local, command}, membership(), on(n))
      end
    end

    test "even with no grace and long after lapse" do
      assert MembershipCore.admit({:local, :export}, Membership.new("acme", on(0), 0), on(3650))
    end
  end

  describe "G2 service: a network service is admitted iff the membership is active" do
    test "directory, relay and guidance follow the status" do
      for service <- [:directory, :relay, :guidance] do
        assert Enum.map(0..3, &MembershipCore.admit({:network, service}, membership(), on(&1))) ==
                 [true, true, false, false]
      end
    end

    test "an unknown request is refused, never admitted by default" do
      assert_raise FunctionClauseError, fn ->
        MembershipCore.admit({:network, :anything}, membership(), on(0))
      end

      # A bare atom is not a request; apply/3 keeps the type checker from
      # rejecting the call it is the point of this test to make.
      assert_raise FunctionClauseError, fn ->
        apply(MembershipCore, :admit, [:local, membership(), on(0)])
      end
    end
  end

  describe "G3 publish: publishing a listing needs an active membership (M2)" do
    test "an active home publishes" do
      assert {:ok, s} = Seller.publish(seller(), "l1", on(1))
      assert s.listings == %{"l1" => :published}
    end

    test "a home in grace or lapsed cannot publish, and nothing changes" do
      for n <- [2, 3] do
        assert {:error, :not_active, s} = Seller.publish(seller(), "l1", on(n))
        assert s == seller()
      end
    end

    test "a withdrawn listing can be published again once active" do
      s = published(["l1"])
      {s, ["l1"]} = Seller.sweep(s, on(3))
      s = Seller.renew(s, on(3), 2)
      assert {:ok, s} = Seller.publish(s, "l1", on(3))
      assert s.listings["l1"] == :published
    end
  end

  describe "G4 grace: listings stay up and sellable through the grace period (M2, B1)" do
    test "a sweep in grace keeps the listings, and anyone may buy them" do
      s = published(["l1", "l2"])
      assert {s, []} = Seller.sweep(s, on(2))
      assert s.listings == %{"l1" => :published, "l2" => :published}
      assert {:ok, s} = Seller.sell(s, "l1")
      assert MapSet.member?(s.sold, "l1")
    end

    test "a listing that was never published, or was withdrawn, does not sell" do
      assert {:error, :not_listed, _} = Seller.sell(seller(), "l1")
      {s, _} = Seller.sweep(published(["l1"]), on(3))
      assert {:error, :not_listed, ^s} = Seller.sell(s, "l1")
    end
  end

  describe "G5 withdraw: a sweep withdraws every listing of a lapsed home, and only then (M2)" do
    test "lapsed: every published listing is withdrawn, and reported for tombstones" do
      assert {s, ["l1", "l2"]} = Seller.sweep(published(["l2", "l1"]), on(3))
      assert s.listings == %{"l1" => :withdrawn, "l2" => :withdrawn}
    end

    test "active or in grace: nothing is withdrawn" do
      for n <- [0, 1, 2] do
        s = published(["l1"])
        assert {^s, []} = Seller.sweep(s, on(n))
      end
    end

    test "a second sweep withdraws nothing more" do
      {s, _} = Seller.sweep(published(["l1"]), on(3))
      assert {^s, []} = Seller.sweep(s, on(4))
    end
  end

  describe "G6 sales: no membership change, sweep or lapse undoes a sale (M2, S4)" do
    test "a sale survives lapse, sweep and renewal" do
      {:ok, s} = Seller.sell(published(["l1"]), "l1")
      {s, ["l1"]} = Seller.sweep(s, on(5))
      s = Seller.renew(s, on(5), 2)
      {s, []} = Seller.sweep(s, on(5))
      assert s.sold == MapSet.new(["l1"])
    end
  end

  describe "G7 renew: paying extends from the later of today and the paid-through day" do
    test "renewing while active extends the paid-through day" do
      assert Membership.renew(membership(), on(1), 2).paid_through == on(4)
    end

    test "renewing after a lapse starts from today" do
      assert Membership.renew(membership(), on(5), 2).paid_through == on(7)
    end

    test "a renewed home is active again" do
      s = Seller.renew(seller(), on(5), 2)
      assert Membership.status(s.membership, on(5)) == :active
    end
  end
end
