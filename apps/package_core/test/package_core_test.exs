defmodule PackageCoreTest do
  use ExUnit.Case, async: true

  # The contract of standalone packaging (decision
  # 2026-12-09-package-core-standalone, rules K1-K7): a self-contained
  # release a buyer with no Biz-kit installs from its entitlement and runtime
  # licence, offline, and may only run.

  alias PackageCore.{Installed, RuntimeLicence}
  alias PackageCore.Test.Keys

  setup do
    seller = Keys.keypair()
    package = Keys.package("school")
    keys = %{"acme-1" => seller.public}

    %{
      seller: seller,
      rogue: Keys.keypair(),
      package: package,
      keys: keys,
      entitlement: Keys.entitlement("e1", "b1", "school", "acme-1", seller),
      licence: Keys.licence("l1", "b1", package, "acme-1", seller)
    }
  end

  defp install(ctx, overrides \\ %{}) do
    ctx = Map.merge(ctx, overrides)
    PackageCore.install(ctx.package, ctx.entitlement, ctx.licence, "b1", ctx.keys)
  end

  describe "K1 build" do
    test "bundles exactly the pinned components with their digests", %{package: package} do
      assert Enum.map(package.pins, & &1["app"]) == ["licence_core", "task_core"]

      assert hd(package.pins)["sha256"] ==
               Base.encode16(:crypto.hash(:sha256, "licence_core beam bytes"), case: :lower)

      assert Map.keys(package.payloads) == ["licence_core", "task_core"]
    end

    test "is refused once the seller's membership has lapsed" do
      assert {:error, :lapsed} =
               PackageCore.build(
                 Keys.release("school"),
                 Keys.manifest("school"),
                 Keys.pins(),
                 Keys.available(),
                 false
               )
    end

    test "is refused for a release that is not the manifest's" do
      assert {:error, :lock} =
               PackageCore.build(
                 Keys.release("clinic"),
                 Keys.manifest("school"),
                 Keys.pins(),
                 Keys.available(),
                 true
               )
    end

    test "is refused when a pinned component is missing or at another version" do
      for available <- [
            Map.delete(Keys.available(), "task_core"),
            Map.put(Keys.available(), "task_core", {"0.4.0", "newer"})
          ] do
        assert {:error, :bundle} =
                 PackageCore.build(
                   Keys.release("school"),
                   Keys.manifest("school"),
                   Keys.pins(),
                   available,
                   true
                 )
      end
    end

    test "bundles nothing beyond the pins" do
      available = Map.put(Keys.available(), "ledger_core", {"1.0.0", "unpinned"})

      assert {:ok, %{payloads: payloads}} =
               PackageCore.build(
                 Keys.release("school"),
                 Keys.manifest("school"),
                 Keys.pins(),
                 available,
                 true
               )

      refute Map.has_key?(payloads, "ledger_core")
    end
  end

  describe "install, offline, with no Biz-kit" do
    test "admits a genuine package, entitlement and licence", ctx do
      assert {:ok, %Installed{holder: "b1", product: "school"} = installed} = install(ctx)
      assert PackageCore.permits?(installed, {:run, "school"})
    end
  end

  describe "K2 lock" do
    test "refuses a package whose manifest is not its release lock", ctx do
      swapped = %{ctx.package | manifest: Keys.manifest("school", ["school.private"])}
      assert {:error, :lock} = install(ctx, %{package: swapped})

      renamed = %{ctx.package | release: Map.put(ctx.package.release, "version", "0.2.0")}
      assert {:error, :lock} = install(ctx, %{package: renamed})
    end
  end

  describe "K3 components" do
    test "refuses a component whose bytes are not its pinned digest", ctx do
      swapped = %{ctx.package | payloads: Map.put(ctx.package.payloads, "task_core", "patched")}
      assert {:error, :component} = install(ctx, %{package: swapped})
    end

    test "refuses a missing or an extra component", ctx do
      missing = %{ctx.package | payloads: Map.delete(ctx.package.payloads, "task_core")}
      assert {:error, :component} = install(ctx, %{package: missing})

      extra = %{ctx.package | payloads: Map.put(ctx.package.payloads, "ledger_core", "x")}
      assert {:error, :component} = install(ctx, %{package: extra})
    end
  end

  describe "K4 entitlement" do
    test "refuses another holder's, another product's, or a forged entitlement", ctx do
      for e <- [
            Keys.entitlement("e2", "b2", "school", "acme-1", ctx.seller),
            Keys.entitlement("e3", "b1", "clinic", "acme-1", ctx.seller),
            Keys.entitlement("e1", "b1", "school", "acme-1", ctx.rogue),
            Keys.entitlement("e1", "b1", "school", "rogue-1", ctx.rogue),
            :none
          ] do
        assert {:error, :entitlement} = install(ctx, %{entitlement: e}), inspect(e)
      end
    end
  end

  describe "K5 runtime licence" do
    test "refuses a forged or missing licence", ctx do
      for l <- [
            Keys.licence("l1", "b1", ctx.package, "acme-1", ctx.rogue),
            Keys.licence("l1", "b1", ctx.package, "rogue-1", ctx.rogue),
            :none
          ] do
        assert {:error, :licence_forged} = install(ctx, %{licence: l}), inspect(l)
      end
    end

    test "refuses another holder's licence", ctx do
      assert {:error, :licence_holder} =
               install(ctx, %{
                 licence: Keys.licence("l2", "b2", ctx.package, "acme-1", ctx.seller)
               })
    end

    test "refuses a licence for another product", ctx do
      assert {:error, :licence_product} =
               install(ctx, %{
                 licence: Keys.licence("l3", "b1", Keys.package("clinic"), "acme-1", ctx.seller)
               })
    end

    test "binds the bundled components: a licence for other pins is refused", ctx do
      other = %{ctx.package | pins: Enum.take(ctx.package.pins, 1)}

      assert {:error, :licence_product} =
               install(ctx, %{licence: Keys.licence("l4", "b1", other, "acme-1", ctx.seller)})
    end

    test "binds the source-pinned release: a package at another source commit is refused", ctx do
      moved = %{
        ctx.package
        | release: Map.put(ctx.package.release, "source_commit", String.duplicate("cd", 20))
      }

      assert {:error, :licence_product} = install(ctx, %{package: moved})
    end

    test "refuses a seller-signed licence whose scope is not running", ctx do
      build =
        PackageCore.RuntimeLicence.sign(%{ctx.licence | scope: "build"}, Keys.signer(ctx.seller))

      assert {:error, :licence_scope} = install(ctx, %{licence: build})
    end

    test "signs every field: an altered licence is refused", ctx do
      assert {:error, :licence_forged} = install(ctx, %{licence: %{ctx.licence | scope: "build"}})
      assert {:error, :licence_forged} = install(ctx, %{licence: %{ctx.licence | holder: "b2"}})
    end

    test "is never a licence or an entitlement: its own signing tag", ctx do
      assert "biz-kit.runtime-licence.v1" <> _ = RuntimeLicence.payload(ctx.licence)
    end
  end

  describe "K6 scope" do
    test "an install permits running that product only", ctx do
      {:ok, installed} = install(ctx)
      refute PackageCore.permits?(installed, {:build, "school"})
      refute PackageCore.permits?(installed, {:generate, "anything"})
      refute PackageCore.permits?(installed, {:run, "clinic"})
    end
  end

  describe "K7 kept" do
    test "verification reads no clock, membership or listing: a lapsed seller's sale still installs",
         ctx do
      # The seller lapses after the sale: nothing in install/5 asks.
      assert {:error, :lapsed} =
               PackageCore.build(
                 Keys.release("school"),
                 Keys.manifest("school"),
                 Keys.pins(),
                 Keys.available(),
                 false
               )

      assert {:ok, installed} = install(ctx)
      assert PackageCore.permits?(installed, {:run, "school"})
    end

    test "installing again is idempotent", ctx do
      assert {:ok, first} = install(ctx)
      assert {:ok, ^first} = install(ctx)
    end
  end
end
