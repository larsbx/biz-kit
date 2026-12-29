defmodule PackageCore.WireTest do
  use ExUnit.Case, async: true

  # Gate N3: a standalone package and its runtime licence as JSON documents,
  # checked by `PackageCore.install_wire/5` with the same rules (K2-K5) and
  # in the same order as `PackageCore.install/5`, the lock by hashing the
  # shipped preimage.

  alias PackageCore.Wire
  alias PackageCore.Test.Keys

  setup do
    seller = Keys.keypair()
    package = Keys.package("school")

    %{
      package: package,
      keys: %{"acme-1" => seller.public},
      entitlement: Keys.entitlement("e1", "b1", "school", "acme-1", seller),
      licence: Keys.licence("l1", "b1", package, "acme-1", seller),
      other: Keys.package("clinic")
    }
  end

  # The documents as a buyer downloads them: through JSON and back.
  defp json(doc), do: doc |> Jason.encode!() |> Jason.decode!()

  defp install(ctx, overrides \\ %{}) do
    ctx = Map.merge(ctx, overrides)

    PackageCore.install_wire(
      json(Wire.package(ctx.package)),
      json(Wire.licence(ctx.licence)),
      ctx.entitlement,
      "b1",
      ctx.keys
    )
  end

  test "installs exactly what PackageCore.install/5 installs", ctx do
    assert install(ctx) ==
             PackageCore.install(ctx.package, ctx.entitlement, ctx.licence, "b1", ctx.keys)

    assert {:ok, %PackageCore.Installed{product: "school"}} = install(ctx)
  end

  test "the lock preimage hashes to the release's lock", %{package: package} do
    doc = Wire.package(package)
    preimage = Base.decode64!(doc["lock_preimage"])

    assert Base.encode16(:crypto.hash(:sha256, preimage), case: :lower) ==
             package.release["manifest_sha256"]
  end

  test "a licence survives its wire form", %{licence: licence} do
    assert Wire.decode_licence(json(Wire.licence(licence))) == {:ok, licence}
  end

  test "K2: a preimage that is not the release's lock is refused", ctx do
    doc = json(Wire.package(ctx.package))
    other = json(Wire.package(ctx.other))
    forged = %{doc | "lock_preimage" => other["lock_preimage"]}

    assert PackageCore.install_wire(
             forged,
             json(Wire.licence(ctx.licence)),
             ctx.entitlement,
             "b1",
             ctx.keys
           ) ==
             {:error, :lock}
  end

  test "K3: a changed, missing or extra component is refused", ctx do
    doc = json(Wire.package(ctx.package))
    licence = json(Wire.licence(ctx.licence))

    for payloads <- [
          Map.put(doc["payloads"], "task_core", Base.encode64("other bytes")),
          Map.delete(doc["payloads"], "task_core"),
          Map.put(doc["payloads"], "extra", Base.encode64("x"))
        ] do
      assert PackageCore.install_wire(
               %{doc | "payloads" => payloads},
               licence,
               ctx.entitlement,
               "b1",
               ctx.keys
             ) ==
               {:error, :component}
    end
  end

  test "a substituted package, sound in itself, is refused by the entitlement", ctx do
    assert install(ctx, %{package: ctx.other}) == {:error, :entitlement}
  end

  test "K5: a licence for another holder or product is refused", ctx do
    seller = Keys.keypair()
    keys = %{"acme-1" => seller.public}
    entitlement = Keys.entitlement("e1", "b1", "school", "acme-1", seller)

    assert install(ctx, %{
             keys: keys,
             entitlement: entitlement,
             licence: Keys.licence("l1", "b2", ctx.package, "acme-1", seller)
           }) == {:error, :licence_holder}

    assert install(ctx, %{
             keys: keys,
             entitlement: entitlement,
             licence: Keys.licence("l1", "b1", ctx.other, "acme-1", seller)
           }) == {:error, :licence_product}
  end

  test "a document that is not a package or a licence is malformed", ctx do
    doc = json(Wire.package(ctx.package))
    licence = json(Wire.licence(ctx.licence))

    for {p, l} <- [
          {Map.delete(doc, "pins"), licence},
          {%{doc | "lock_preimage" => "not base64!"}, licence},
          {%{doc | "schema" => "biz-kit.entitlement.v1"}, licence},
          {doc, %{licence | "issued_on" => "2026-13-01"}},
          {doc, Map.delete(licence, "signature")},
          {doc, %{licence | "pins" => [%{"app" => "licence_core"}]}},
          {[], licence}
        ] do
      assert PackageCore.install_wire(p, l, ctx.entitlement, "b1", ctx.keys) ==
               {:error, :malformed}
    end
  end
end
