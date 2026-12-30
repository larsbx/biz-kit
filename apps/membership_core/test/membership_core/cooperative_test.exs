defmodule MembershipCore.CooperativeTest do
  @moduledoc """
  C1-C4 of docs/architecture/2026-12-22-membership-through-the-cooperative.md:
  a home's platform membership is derived from its entity's membership
  records on the cooperative's Log, and from nothing else.
  """
  use ExUnit.Case, async: true

  alias MembershipCore.{Cooperative, Membership, Seller}

  @home "E-carrier-1"
  @day ~D[2026-06-01]
  @states [
    :invited,
    :probationary,
    :member,
    :in_cure,
    :hardship,
    :departed,
    :retired,
    :floor_exited,
    :deceased
  ]
  @statuses [:active, :grace, :lapsed]

  defp on(n), do: Date.add(@day, n)

  defp rec(state, through \\ on(10), grace \\ 5),
    do: %{state: state, paid_through: through, grace_days: grace}

  defp days, do: Enum.map(-40..40, &on/1)

  describe "C1 only a confirmed member with dues counts" do
    test "a paid-up member derives its dues" do
      assert Cooperative.membership(@home, [rec(:member)]) == Membership.new(@home, on(10), 5)
    end

    test "every other state is lapsed on every day, whatever its dues" do
      for state <- @states -- [:member], day <- days() do
        assert Membership.status(Cooperative.membership(@home, [rec(state)]), day) == :lapsed
      end
    end

    test "a member who has never paid is lapsed on every day" do
      for day <- days() do
        assert Membership.status(Cooperative.membership(@home, [rec(:member, nil, nil)]), day) ==
                 :lapsed
      end
    end
  end

  test "a record running past 9999-12-31 is refused, not computed" do
    assert_raise ArgumentError, fn ->
      Cooperative.membership(@home, [rec(:member, on(10), 10 ** 30)])
    end
  end

  describe "C2 no record, no membership" do
    test "an entity with no records is lapsed on every day" do
      for day <- days(), do: assert(Membership.status(Cooperative.none(@home), day) == :lapsed)
      assert Cooperative.membership(@home, []) == Cooperative.none(@home)
    end
  end

  describe "C3 several members: on every day the entity has the best of their statuses" do
    test "exhaustively over two records" do
      rank = &Enum.find_index(@statuses, fn s -> s == &1 end)
      ends = [nil, on(-5), on(0), on(5)]

      for s1 <- @states,
          s2 <- [:member, :hardship],
          t1 <- ends,
          t2 <- ends,
          g1 <- [0, 3],
          g2 <- [0, 7] do
        records = [rec(s1, t1, t1 && g1), rec(s2, t2, t2 && g2)]
        derived = Cooperative.membership(@home, records)

        for day <- Enum.map(-12..12, &on/1) do
          best =
            records
            |> Enum.map(&Membership.status(Cooperative.membership(@home, [&1]), day))
            |> Enum.min_by(rank)

          assert Membership.status(derived, day) == best,
                 "#{inspect(records)} on #{day}: #{Membership.status(derived, day)} != #{best}"
        end
      end
    end
  end

  describe "C4 the derived membership belongs to the home" do
    test "and feeds the one gate unchanged" do
      m = Cooperative.membership(@home, [rec(:member)])
      assert m.home == @home
      assert MembershipCore.admit({:network, :publish}, m, @day)
      refute MembershipCore.admit({:network, :publish}, Cooperative.none(@home), @day)
      assert MembershipCore.admit({:local, :export}, Cooperative.none(@home), @day)
    end
  end

  describe "C5 a seller adopts the cooperative's word, and only for itself" do
    test "listings and sales stay; the status follows the adopted membership" do
      {:ok, s} =
        Seller.publish(Seller.new(Cooperative.membership(@home, [rec(:member)])), "l1", @day)

      {:ok, s} = Seller.sell(s, "l1")

      departed = Seller.adopt(s, Cooperative.membership(@home, [rec(:departed)]))
      assert departed.listings == s.listings and departed.sold == s.sold
      assert {:error, :not_active, _} = Seller.publish(departed, "l2", @day)
      assert {_, ["l1"]} = Seller.sweep(departed, @day)
    end

    test "another home's membership is refused" do
      s = Seller.new(Cooperative.none(@home))

      assert_raise FunctionClauseError, fn ->
        Seller.adopt(s, Cooperative.membership("E-other", [rec(:member)]))
      end
    end
  end
end
