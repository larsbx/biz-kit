defmodule StorefrontHost.VendorMembershipTest do
  use ExUnit.Case, async: true
  alias StorefrontHost.{Demo, Feed, MemberCert, Peers, VendorMembership}

  @day ~D[2026-12-29]
  @actor "https://alpha.example/actor"
  @paid %{state: :member, paid_through: ~D[2027-01-01], grace_days: 2}

  setup do
    vendor = Demo.keypair()
    seller = Demo.keypair()
    fp = Feed.fingerprint(seller.public)
    registrations = %{@actor => {"North", "bakery", fp}}
    signer = %{key_id: "v", sign: Demo.signer(vendor), trust: %{"v" => vendor.public}}
    %{seller: seller, registrations: registrations, signer: signer}
  end

  defp issue(c, rows, day \\ @day) do
    VendorMembership.issue(@actor, c.registrations, %{memberships: rows}, day, c.signer)
  end

  test "neither another chapter, another entity, unpaid dues nor departure grants a certificate",
       c do
    for row <- [%{@paid | state: :departed}, %{@paid | paid_through: nil, grace_days: nil}] do
      rows = %{
        {"South", "a", "bakery"} => @paid,
        {"North", "a", "other"} => @paid,
        {"North", "a", "bakery"} => row
      }

      assert {:error, :not_member} = issue(c, rows)
    end

    assert {:error, :unregistered} = issue(%{c | registrations: %{}}, %{})
  end

  test "vendor v1 carries the best scoped dues through an actual signed feed", c do
    rows = %{
      {"North", "a", "bakery"} => @paid,
      {"North", "b", "bakery"} => %{@paid | paid_through: ~D[2026-12-31], grace_days: 6}
    }

    assert {:ok, %{"schema" => "biz-kit.member.v1", "grace_days" => 5} = cert} = issue(c, rows)
    assert {:error, :not_member} = issue(c, rows, ~D[2027-01-06])
    assert {:ok, _} = issue(c, rows, ~D[2027-01-05])
    keys = %{"demo-1" => Base.encode64(c.seller.public)}
    home = Peers.new("buyer", c.signer.trust)
    assert {:ok, h} = Peers.follow_member(home, @actor, "http://a", keys, cert, @day)

    feed =
      Feed.document(
        Demo.published(c.seller, @actor, "bakery"),
        @actor,
        1,
        Demo.signer(c.seller),
        cert
      )

    assert {:ok, h} = Peers.ingest(h, @actor, feed, @day)
    assert [_] = Peers.listings(h, ~D[2027-01-05])
    assert [] = Peers.listings(h, ~D[2027-01-06])

    assert {:error, :malformed} =
             MemberCert.verify(%{cert | "schema" => "biz-kit.member.v2"}, c.signer.trust)

    for pair <- [c.seller, Demo.keypair()] do
      assert {:error, :tampered} =
               issue(%{c | signer: %{c.signer | sign: Demo.signer(pair)}}, rows)
    end
  end
end
