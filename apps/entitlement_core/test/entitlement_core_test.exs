defmodule EntitlementCoreTest do
  @moduledoc """
  Contract tests for rules E1-E7 of
  docs/architecture/2026-12-09-entitlement-core-delivery.md, written before
  the code. The model-to-code link is test/entitlement_core/formal/.
  """
  use ExUnit.Case, async: true

  alias EntitlementCore.{Entitlement, Owner, Shop}
  alias EntitlementCore.Test.Keys

  @today ~D[2026-12-09]
  @locks %{"r1" => String.duplicate("a", 64), "r2" => String.duplicate("b", 64)}

  setup do
    seller = Keys.keypair()
    rogue = Keys.keypair()
    shop = Shop.new("acme", @locks, "acme-1", Keys.signer(seller))
    owner = Owner.new("b1", %{"acme-1" => seller.public})
    %{seller: seller, rogue: rogue, shop: shop, owner: owner}
  end

  defp sell!(shop, id, holder, release) do
    {:ok, shop, entitlement} = Shop.sell(shop, id, holder, release, @today)
    {shop, entitlement}
  end

  describe "E1 sell" do
    test "a listed release under a fresh id is recorded in the seller's ledger", %{shop: shop} do
      {shop, e} = sell!(shop, "e1", "b1", "r1")

      assert Shop.sales(shop) == %{"e1" => %{holder: "b1", release: "r1"}}

      assert %Entitlement{id: "e1", holder: "b1", seller: "acme", release: "r1", key_id: "acme-1"} =
               e

      assert e.lock == @locks["r1"] and e.issued_on == @today
    end

    test "an id is used once, and only a listed release is sold", %{shop: shop} do
      {shop, _} = sell!(shop, "e1", "b1", "r1")
      assert {:error, :duplicate, ^shop} = Shop.sell(shop, "e1", "b2", "r2", @today)
      assert {:error, :unlisted, ^shop} = Shop.sell(shop, "e2", "b1", "r3", @today)

      {shop, true} = Shop.withdraw(shop, "r2")
      assert {:error, :unlisted, ^shop} = Shop.sell(shop, "e2", "b1", "r2", @today)
    end

    test "withdrawing an unlisted release changes nothing", %{shop: shop} do
      {shop, true} = Shop.withdraw(shop, "r1")
      assert {^shop, false} = Shop.withdraw(shop, "r1")
    end
  end

  describe "E2/E3 offline verification" do
    test "verify needs only the entitlement, the holder, the lock and the pinned keys",
         %{shop: shop, seller: seller} do
      {_, e} = sell!(shop, "e1", "b1", "r1")
      keys = %{"acme-1" => seller.public}

      assert EntitlementCore.verify(e, "b1", @locks["r1"], keys) == :ok
      assert EntitlementCore.verify(e, "b2", @locks["r1"], keys) == {:error, :wrong_holder}
      assert EntitlementCore.verify(e, "b1", @locks["r2"], keys) == {:error, :lock_mismatch}
      assert EntitlementCore.verify(e, "b1", @locks["r1"], %{}) == {:error, :forged}
      assert EntitlementCore.verify(:nope, "b1", @locks["r1"], keys) == {:error, :malformed}
    end

    test "the signature binds every field", %{shop: shop, seller: seller} do
      {_, e} = sell!(shop, "e1", "b1", "r1")
      keys = %{"acme-1" => seller.public}

      for altered <- [
            %{e | id: "e9"},
            %{e | holder: "b2"},
            %{e | seller: "beta"},
            %{e | release: "r2"},
            %{e | lock: @locks["r2"]},
            %{e | issued_on: Date.add(@today, 1)}
          ] do
        assert EntitlementCore.verify(altered, altered.holder, altered.lock, keys) ==
                 {:error, :tampered}
      end
    end

    test "a certificate signed by a key the home does not pin is refused",
         %{rogue: rogue, owner: owner} do
      forged = Keys.entitlement("e1", "b1", "r1", @locks["r1"], "acme-1", rogue)
      assert {:error, :tampered, ^owner} = Owner.accept(owner, forged)

      unpinned = Keys.entitlement("e1", "b1", "r1", @locks["r1"], "rogue-1", rogue)
      assert {:error, :forged, ^owner} = Owner.accept(owner, unpinned)
    end

    test "an entitlement is not a licence: the signing domains differ", %{shop: shop} do
      {_, e} = sell!(shop, "e1", "b1", "r1")
      assert "biz-kit.entitlement.v1" <> _ = Entitlement.payload(e)
    end
  end

  describe "E2/E4 accept" do
    test "a home records its own entitlement once", %{shop: shop, owner: owner} do
      {_, e} = sell!(shop, "e1", "b1", "r1")

      assert {:ok, :new, owner} = Owner.accept(owner, e)
      assert {:ok, :again, ^owner} = Owner.accept(owner, e)
      assert Owner.held(owner, "acme") == MapSet.new(["e1"])
    end

    test "the same id from two sellers is two entitlements", %{shop: shop, seller: seller} do
      other = Keys.keypair()
      beta = Shop.new("beta", @locks, "beta-1", Keys.signer(other))
      owner = Owner.new("b1", %{"acme-1" => seller.public, "beta-1" => other.public})
      {_, from_acme} = sell!(shop, "e1", "b1", "r1")
      {_, from_beta} = sell!(beta, "e1", "b1", "r2")

      {:ok, :new, owner} = Owner.accept(owner, from_acme)
      assert {:ok, :new, owner} = Owner.accept(owner, from_beta)
      assert {:ok, owner} = Owner.install(owner, {"beta", "e1"}, @locks["r2"])
      assert Owner.installed(owner) == MapSet.new([{"beta", "r2"}])
      assert Owner.held(owner, "acme") == MapSet.new(["e1"])
      assert Owner.held(owner, "beta") == MapSet.new(["e1"])
    end

    test "a home refuses another home's entitlement", %{shop: shop, owner: owner} do
      {_, e} = sell!(shop, "e1", "b2", "r1")
      assert {:error, :wrong_holder, ^owner} = Owner.accept(owner, e)
    end
  end

  describe "E5 install" do
    test "only from a held entitlement whose lock is the package's", %{shop: shop, owner: owner} do
      {_, e} = sell!(shop, "e1", "b1", "r1")

      assert {:error, :not_held, ^owner} = Owner.install(owner, {"acme", "e1"}, @locks["r1"])
      {:ok, :new, owner} = Owner.accept(owner, e)
      assert {:error, :lock_mismatch, ^owner} = Owner.install(owner, {"acme", "e1"}, @locks["r2"])
      assert {:ok, owner} = Owner.install(owner, {"acme", "e1"}, @locks["r1"])
      assert Owner.installed(owner) == MapSet.new([{"acme", "r1"}])
    end
  end

  describe "E6 kept" do
    test "an install is admitted for good, whatever the seller does",
         %{shop: shop, owner: owner} do
      {shop, e} = sell!(shop, "e1", "b1", "r1")
      {:ok, :new, owner} = Owner.accept(owner, e)
      {:ok, owner} = Owner.install(owner, {"acme", "e1"}, @locks["r1"])

      {_shop, true} = Shop.withdraw(shop, "r1")
      assert Owner.admit?(owner, {"acme", "r1"})
      refute Owner.admit?(owner, {"acme", "r2"})
    end

    test "nothing in the owner's API removes an install" do
      exports = Owner.__info__(:functions) |> Keyword.keys() |> Enum.reject(&(&1 == :__struct__))
      assert exports -- [:new, :accept, :install, :held, :installed, :admit?] == []
    end
  end

  describe "E7 reconcile" do
    test "by id, against the seller's sales to that holder", %{shop: shop, owner: owner} do
      {shop, e1} = sell!(shop, "e1", "b1", "r1")
      {shop, _e2} = sell!(shop, "e2", "b1", "r2")
      {shop, _e3} = sell!(shop, "e3", "b2", "r1")
      {:ok, :new, owner} = Owner.accept(owner, e1)

      assert EntitlementCore.reconcile(shop, owner) == %{
               matched: MapSet.new(["e1"]),
               unreceived: MapSet.new(["e2"]),
               unknown: MapSet.new()
             }
    end

    test "only against that seller: another seller's entitlements are not unknown",
         %{shop: shop, seller: seller} do
      other = Keys.keypair()
      beta = Shop.new("beta", @locks, "beta-1", Keys.signer(other))
      owner = Owner.new("b1", %{"acme-1" => seller.public, "beta-1" => other.public})
      {shop, from_acme} = sell!(shop, "e1", "b1", "r1")
      {beta, from_beta} = sell!(beta, "e7", "b1", "r2")
      {:ok, :new, owner} = Owner.accept(owner, from_acme)
      {:ok, :new, owner} = Owner.accept(owner, from_beta)

      for {s, id} <- [{shop, "e1"}, {beta, "e7"}] do
        assert EntitlementCore.reconcile(s, owner) == %{
                 matched: MapSet.new([id]),
                 unreceived: MapSet.new(),
                 unknown: MapSet.new()
               }
      end
    end
  end
end
