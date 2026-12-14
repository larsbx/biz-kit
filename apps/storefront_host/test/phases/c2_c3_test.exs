defmodule StorefrontHost.Phases.C2C3Test do
  @moduledoc """
  The phase gates of ADR 2026-12-09 (owned software, membership and
  marketplace), run end to end through the host:

    C2 Biz-kit's own extension is listed, sold through one payment adapter
       and installed by a second home from its entitlement.
    C3 A member sells a generated extension to another member and a
       standalone product to a buyer with no Biz-kit; both entitlements
       verify offline; the buyer's host refuses a lock mismatch.
  """
  use ExUnit.Case, async: true

  alias EntitlementCore.Owner
  alias MembershipCore.Membership
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Demo, Marketplace, Verify}

  @today ~D[2026-12-14]
  @paid ~D[2027-12-31]

  defp market(seller, releases) do
    pair = Demo.keypair()
    {pair, Marketplace.new(Demo.store(pair, seller, releases), Membership.new(seller, @paid, 14))}
  end

  defp publish!(market, seller, release, forms) do
    {:ok, market} =
      Marketplace.publish(
        market,
        Demo.listing(seller, release, forms),
        Demo.manifest(release),
        Demo.host(seller),
        Demo.price(),
        @today
      )

    market
  end

  # The documents a buyer with no Biz-kit downloads: its entitlement and the
  # seller's published keys, as JSON text.
  defp files(market, doc),
    do:
      {Jason.encode!(doc),
       Jason.encode!(
         Map.new(StorefrontCore.keys(market.store), fn {k, v} -> {k, Base.encode64(v)} end)
       )}

  defp home(holder, pair), do: Owner.new(holder, %{Demo.key_id() => pair.public})

  test "C2: Biz-kit's own extension is sold and installed by a second home" do
    seller = "https://biz-kit.example/actor"
    {pair, market} = market(seller, ["school"])
    market = publish!(market, seller, "school", ["extension"])

    {_market, doc} = Marketplace.buy(market, "school", "Second Home", "c2-1", "tok", @today)
    {:ok, entitlement} = Receipt.decode(doc)
    lock = Demo.fingerprint("school")

    {:ok, :new, home} = Owner.accept(home("Second Home", pair), entitlement)
    assert {:ok, home} = Owner.install(home, {seller, "c2-1"}, lock)
    assert Owner.admit?(home, {seller, "school"})
  end

  describe "C3: member listings" do
    setup do
      seller = "https://acme.example/actor"
      {pair, market} = market(seller, ["clinic"])

      %{
        seller: seller,
        pair: pair,
        market: publish!(market, seller, "clinic", ["extension", "standalone"])
      }
    end

    test "a member sells a generated extension to another member, who installs it",
         %{seller: seller, pair: pair, market: market} do
      [page] = StorefrontCore.catalogue(market.store)
      assert {page.stage, page.unreviewed} == {0, true}

      {market, doc} = Marketplace.buy(market, "clinic", "Member Home", "c3-1", "tok", @today)
      {entitlement_json, keys_json} = files(market, doc)
      lock = Demo.fingerprint("clinic")
      assert Verify.verify(entitlement_json, keys_json, "Member Home", lock) == :ok

      {:ok, entitlement} = Receipt.decode(doc)
      {:ok, :new, home} = Owner.accept(home("Member Home", pair), entitlement)
      assert {:ok, home} = Owner.install(home, {seller, "c3-1"}, lock)
      assert Owner.admit?(home, {seller, "clinic"})
    end

    test "a buyer with no Biz-kit installs the standalone product and runs only it",
         %{seller: seller, pair: pair, market: market} do
      {market, doc} = Marketplace.buy(market, "clinic", "Plain Buyer", "c3-2", "tok", @today)
      {entitlement_json, keys_json} = files(market, doc)

      assert Verify.verify(entitlement_json, keys_json, "Plain Buyer", Demo.fingerprint("clinic")) ==
               :ok

      {:ok, package} =
        Marketplace.package(
          market,
          Demo.release("clinic"),
          Demo.manifest("clinic"),
          Demo.pins(),
          Demo.available(),
          @today
        )

      licence =
        PackageCore.issue_licence(
          package,
          "lic-1",
          "Plain Buyer",
          seller,
          @today,
          Demo.key_id(),
          Demo.signer(pair)
        )

      {:ok, entitlement} = Receipt.decode(doc)
      keys = %{Demo.key_id() => pair.public}

      assert {:ok, installed} =
               PackageCore.install(package, entitlement, licence, "Plain Buyer", keys)

      assert PackageCore.permits?(installed, {:run, "clinic"})
      refute PackageCore.permits?(installed, {:run, "school"})
    end

    test "the buyer's host refuses a lock mismatch", %{seller: seller, pair: pair, market: market} do
      {market, doc} = Marketplace.buy(market, "clinic", "Member Home", "c3-3", "tok", @today)
      {:ok, entitlement} = Receipt.decode(doc)
      {:ok, :new, home} = Owner.accept(home("Member Home", pair), entitlement)

      other = Demo.fingerprint("school")
      assert {:error, _, home} = Owner.install(home, {seller, "c3-3"}, other)
      refute Owner.admit?(home, {seller, "clinic"})

      {entitlement_json, keys_json} = files(market, doc)
      assert {:error, _} = Verify.verify(entitlement_json, keys_json, "Member Home", other)

      {:ok, package} =
        Marketplace.package(
          market,
          Demo.release("clinic"),
          Demo.manifest("clinic"),
          Demo.pins(),
          Demo.available(),
          @today
        )

      altered = %{package | manifest: Demo.manifest("school")}

      licence =
        PackageCore.issue_licence(
          package,
          "lic-2",
          "Member Home",
          seller,
          @today,
          Demo.key_id(),
          Demo.signer(pair)
        )

      assert {:error, :lock} =
               PackageCore.install(altered, entitlement, licence, "Member Home", %{
                 Demo.key_id() => pair.public
               })
    end
  end
end
