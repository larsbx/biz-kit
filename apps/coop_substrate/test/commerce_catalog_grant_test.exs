defmodule CoopSubstrate.CommerceCatalogGrantTest do
  @moduledoc """
  #81: a standalone merchant catalog grant. Governance grants a merchant that is
  no group-buy seller a catalog key (`CommerceCatalogGrantedV1`, versioned, with
  an `active` flag); that key signs `CommerceCatalogProductPutV1` for the
  merchant's own catalog while its current version is active. A group-buy
  seller's key signs as before. Deactivating a grant stops new puts, and history
  replays unchanged.
  """
  use CoopSubstrate.LogCase, async: false
  import CoopSubstrate.LogCase, except: [signed_event: 3, signed_event: 4]

  alias CoopSubstrate.{GroupBuys, Log}
  alias CoopSubstrate.GroupBuyClock, as: Clock
  alias CoopSubstrate.Projections.Membership

  @ch "chapter-genesis"
  @merchant "shop"
  @seller "https://seller.example/actors/seller"

  setup do
    start_supervised!({Clock, 1_800_000_000_999})
    gov = new_member("governance")

    {:ok, _} =
      Log.append(
        signed_event(gov, "RoleKeyDeclared", %{
          "role" => "governance",
          "key_id" => gov.signer.key_id,
          "pubkey" => {:bytes, gov.signer.pubkey}
        })
      )

    {:ok, gov: gov, key: new_member("group_seller")}
  end

  defp signed_event(actor, type, payload),
    do:
      CoopSubstrate.LogCase.signed_event(actor, type, payload,
        timestamp_ms: Clock.system_time(:millisecond)
      )

  defp grant(ctx, key, version, changes \\ %{}) do
    signed_event(
      ctx.gov,
      "CommerceCatalogGrantedV1",
      Map.merge(
        %{
          "merchant_id" => @merchant,
          "key_id" => key.signer.key_id,
          "pubkey" => {:bytes, key.signer.pubkey},
          "active" => true,
          "expected_version" => version
        },
        changes
      )
    )
  end

  defp put(signer, version, minor, merchant \\ @merchant, changes \\ %{}) do
    product =
      Map.merge(
        %{
          "schema" => "bizkit.catalog.product.v1",
          "merchant" => merchant,
          "expected_version" => version,
          "id" => "soap",
          "sku" => "soap",
          "visibility" => "published",
          "prices" => [%{"currency" => "EUR", "minor_units" => minor}],
          "variants" => [],
          "tax_context" => "goods"
        },
        changes
      )

    signed_event(signer, "CommerceCatalogProductPutV1", %{
      "seller_id" => merchant,
      "product" => product
    })
  end

  defp rejected(env, reason) do
    before = {Log.head(), Log.gate(), Log.read_all()}
    assert {:error, {:reject, 0, ^reason}} = Log.append(env)
    assert {Log.head(), Log.gate(), Log.read_all()} == before
  end

  defp catalog, do: Log.gate().group_buys.catalogs[{@ch, @merchant}]

  defp replays do
    gate = Log.gate()
    restart_log()
    assert {:ok, replayed} = Log.replay(Membership)
    assert replayed.group_buys == gate.group_buys
    assert Log.gate().group_buys == gate.group_buys
    assert :ok = Log.verify_chains()
  end

  test "a granted merchant that is no group-buy seller signs its own catalog", ctx do
    refute Log.gate().group_buys.sellers[{@ch, @merchant}]
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 0))

    assert %{active: true, version: 1, key_id: key_id} =
             Log.gate().group_buys.catalog_grants[{@ch, @merchant}]

    assert key_id == ctx.key.signer.key_id
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 0, 450))
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 1, 500))
    assert catalog().version == 2
    replays()
  end

  test "without an active grant of that key, no put is admitted", ctx do
    rejected(put(ctx.key, 0, 450), :invalid_or_expired_group_buy_credential)
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 0))

    # Another key, the right key for another merchant, a payload naming another merchant.
    rejected(put(new_member("group_seller"), 0, 450), :invalid_or_expired_group_buy_credential)
    rejected(put(ctx.key, 0, 450, "deli"), :invalid_or_expired_group_buy_credential)
    rejected(put(ctx.key, 0, 450, @merchant, %{"merchant" => "deli"}), :wrong_merchant)
    assert catalog() == nil
  end

  test "deactivating a grant stops new puts; earlier puts replay unchanged", ctx do
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 0))
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 0, 450))
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 1, %{"active" => false}))
    rejected(put(ctx.key, 1, 500), :invalid_or_expired_group_buy_credential)
    assert catalog().version == 1
    replays()

    # Re-activated at the next version, the key signs again.
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 2))
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 1, 500))
    replays()
  end

  test "a rotation hands signing to the new key only", ctx do
    fresh = new_member("group_seller")
    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 0))
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 0, 450))
    assert {:ok, _} = GroupBuys.submit(grant(ctx, fresh, 1))
    rejected(put(ctx.key, 1, 500), :invalid_or_expired_group_buy_credential)
    assert {:ok, _} = GroupBuys.submit(put(fresh, 1, 500))
    replays()
  end

  test "only declared governance grants, at the merchant's next version, with valid ids", ctx do
    stranger = new_member("governance")

    rejected(grant(%{ctx | gov: stranger}, ctx.key, 0), :group_buy_governance_required)

    assert {:ok, _} = GroupBuys.submit(grant(ctx, ctx.key, 0))
    rejected(grant(ctx, ctx.key, 0), :stale_credential_version)
    rejected(grant(ctx, ctx.key, 2), :stale_credential_version)
    rejected(grant(ctx, ctx.key, 1, %{"merchant_id" => "deli"}), :stale_credential_version)
    rejected(grant(ctx, ctx.key, 1, %{"key_id" => " "}), :invalid_catalog_grant)
    rejected(grant(ctx, ctx.key, 0, %{"merchant_id" => " "}), :invalid_catalog_grant)
    assert %{version: 1} = Log.gate().group_buys.catalog_grants[{@ch, @merchant}]
  end

  test "a group-buy seller's key still signs, beside its own catalog grant", ctx do
    now = Clock.system_time(:second)

    seller =
      signed_event(ctx.gov, "GroupBuySellerAuthorizedV1", %{
        "seller_id" => @seller,
        "key_id" => ctx.key.signer.key_id,
        "pubkey" => {:bytes, ctx.key.signer.pubkey},
        "expires_at" => now + 3600,
        "expected_version" => 0
      })

    assert {:ok, _} = GroupBuys.submit(seller)
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 0, 450, @seller))

    granted = new_member("group_seller")

    assert {:ok, _} =
             GroupBuys.submit(grant(ctx, granted, 0, %{"merchant_id" => @seller}))

    assert {:ok, _} = GroupBuys.submit(put(granted, 1, 500, @seller))
    assert {:ok, _} = GroupBuys.submit(put(ctx.key, 2, 550, @seller))
    assert Log.gate().group_buys.catalogs[{@ch, @seller}].version == 3
    replays()
  end
end
