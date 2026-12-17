defmodule StorefrontHost.Phases.C1Test do
  @moduledoc """
  The C1 phase gate of ADR 2026-12-09 (owned software, membership and
  marketplace), run through `StorefrontHost.Home`:

    C1 A lapsed home passes the same local test suite as a member home; an
       advisor grant is issued, used and revoked.

  "The same local test suite" is taken literally: one script of local
  commands (licence check, accepting, installing and running a bought
  release, granting, revoking, on-site reads, export) is run on a member
  home and on a lapsed one, and every result and the final home, membership
  aside, must be equal (M1, H4). The script is also run over 200 random
  memberships and days, and the gate is shown to discriminate: the one
  network command differs.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias LicenceCore.{Certificate, Trust}
  alias MembershipCore.Membership
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Demo, Home, Marketplace}

  @home "Ada Shop"
  @seller "https://biz-kit.example/actor"
  @advisor "Bea Books"
  @licence_key "biz-kit-2026"
  @today ~D[2026-12-16]

  setup_all do
    vendor = Demo.keypair()
    pair = Demo.keypair()

    certificate =
      sign(
        %Certificate{
          id: "lic-1",
          licensee: @home,
          line: 1,
          issued_on: ~D[2026-12-01],
          key_id: @licence_key,
          signature: <<>>
        },
        vendor
      )

    market =
      Marketplace.new(
        Demo.store(pair, @seller, ["school"]),
        Membership.new(@seller, ~D[2027-12-31], 14)
      )

    {:ok, market} =
      Marketplace.publish(
        market,
        Demo.listing(@seller, "school", ["extension"]),
        Demo.manifest("school"),
        Demo.host(@seller),
        Demo.price(),
        @today
      )

    {_market, doc} = Marketplace.buy(market, "school", @home, "c1-1", "tok", @today)
    {:ok, entitlement} = Receipt.decode(doc)

    %{
      trust: Trust.new(%{@licence_key => vendor.public}),
      keys: %{Demo.key_id() => pair.public},
      certificate: certificate,
      entitlement: entitlement
    }
  end

  defp sign(certificate, pair),
    do: %{certificate | signature: Demo.signer(pair).(Certificate.payload(certificate))}

  defp member, do: Membership.new(@home, ~D[2027-12-31], 14)
  defp lapsed, do: Membership.new(@home, ~D[2026-01-01], 14)

  defp home(membership, ctx), do: Home.new(@home, membership, ctx.trust, ctx.keys)

  # The local suite: each step is a day and a local command.
  defp suite(ctx) do
    ref = {@seller, ctx.entitlement.id}
    lock = Demo.fingerprint("school")

    [
      {@today, {:verify_licence, ctx.certificate, 1}},
      {@today, {:verify_licence, ctx.certificate, 2}},
      {@today, {:verify_licence, %{ctx.certificate | licensee: "Mallory"}, 1}},
      {@today, {:accept, ctx.entitlement}},
      {@today, {:accept, ctx.entitlement}},
      {@today, {:install, ref, "sha256:wrong"}},
      {@today, {:install, ref, lock}},
      {@today, {:run, {@seller, "school"}}},
      {@today, {:run, {@seller, "clinic"}}},
      {@today, {:grant, @advisor, "ledger", ~D[2026-12-31]}},
      {@today, {:read, @advisor, "ledger"}},
      {@today, {:read, @advisor, "payroll"}},
      {~D[2026-12-20], {:revoke, @advisor}},
      {~D[2026-12-20], {:read, @advisor, "ledger"}},
      {~D[2026-12-21], :export}
    ]
  end

  defp run(home, steps) do
    Enum.map_reduce(steps, home, fn {day, command}, home ->
      {result, home} = Home.run(home, {:local, command}, day)
      {result, home}
    end)
  end

  defp without_membership(%Home{} = home), do: %{home | membership: nil}

  test "C1: a lapsed home passes the same local suite as a member home", ctx do
    {member_results, member_home} = run(home(member(), ctx), suite(ctx))
    {lapsed_results, lapsed_home} = run(home(lapsed(), ctx), suite(ctx))

    assert lapsed_results == member_results
    assert without_membership(lapsed_home) == without_membership(member_home)

    # The suite exercises real outcomes, not one constant answer.
    assert [:ok, {:error, :wrong_line}, {:error, :tampered} | _] = member_results
    assert {:ok, true} in member_results and {:ok, false} in member_results
  end

  test "C1: only the network command tells the two homes apart", ctx do
    {_, member_home} = run(home(member(), ctx), suite(ctx) |> Enum.take(10))
    {_, lapsed_home} = run(home(lapsed(), ctx), suite(ctx) |> Enum.take(10))

    assert {:ok, _} = Home.run(member_home, {:network, {:relay_read, @advisor, "ledger"}}, @today)

    assert {{:error, :not_member}, ^lapsed_home} =
             Home.run(lapsed_home, {:network, {:relay_read, @advisor, "ledger"}}, @today)
  end

  property "C1: the local suite's results never depend on the membership", ctx do
    check all(
            paid_offset <- integer(-400..400),
            grace <- integer(0..60),
            shift <- integer(0..30),
            max_runs: 200
          ) do
      steps = Enum.map(suite(ctx), fn {day, cmd} -> {Date.add(day, shift), cmd} end)
      other = Membership.new(@home, Date.add(@today, paid_offset), grace)

      {expected, expected_home} = run(home(member(), ctx), steps)
      {results, final} = run(home(other, ctx), steps)

      assert results == expected
      assert without_membership(final) == without_membership(expected_home)
    end
  end

  test "C1: an advisor grant is issued, used and revoked", ctx do
    home = home(member(), ctx)
    relay = fn home, day -> Home.run(home, {:network, {:relay_read, @advisor, "ledger"}}, day) end

    {{:error, :no_grant}, home} = relay.(home, @today)
    {:ok, home} = Home.run(home, {:local, {:grant, @advisor, "ledger", ~D[2026-12-31]}}, @today)
    {:ok, home} = relay.(home, ~D[2026-12-17])
    {:ok, home} = Home.run(home, {:local, {:read, @advisor, "ledger"}}, ~D[2026-12-18])
    {:ok, home} = Home.run(home, {:local, {:revoke, @advisor}}, ~D[2026-12-19])
    {{:error, :no_grant}, home} = relay.(home, ~D[2026-12-19])

    {{:error, :no_grant}, home} =
      Home.run(home, {:local, {:read, @advisor, "ledger"}}, ~D[2026-12-19])

    {{:ok, %{guidance: entries}}, _} = Home.run(home, {:local, :export}, ~D[2026-12-20])

    assert Enum.map(entries, &{&1.kind, &1.ok, &1.on}) == [
             {:read, false, @today},
             {:grant, true, @today},
             {:read, true, ~D[2026-12-17]},
             {:read, true, ~D[2026-12-18]},
             {:revoke, true, ~D[2026-12-19]},
             {:read, false, ~D[2026-12-19]},
             {:read, false, ~D[2026-12-19]}
           ]
  end

  test "C1: a lapsed home still grants and revokes; only the relay waits for renewal", ctx do
    home = home(lapsed(), ctx)
    {:ok, home} = Home.run(home, {:local, {:grant, @advisor, "ledger", ~D[2026-12-31]}}, @today)
    {:ok, home} = Home.run(home, {:local, {:read, @advisor, "ledger"}}, @today)

    {{:error, :not_member}, home} =
      Home.run(home, {:network, {:relay_read, @advisor, "ledger"}}, @today)

    home = Home.renew(home, @today, 365)
    assert {:ok, _} = Home.run(home, {:network, {:relay_read, @advisor, "ledger"}}, @today)
  end
end
