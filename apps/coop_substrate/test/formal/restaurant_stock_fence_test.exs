defmodule CoopSubstrate.Formal.RestaurantStockFenceTest do
  @moduledoc """
  The appender's clock fence for restaurant stock, linked to what the Lean twin
  of `restaurant_core.stock` proves about it (formal/lean/BizKitRestaurantCoreStock.lean,
  "What the clock fence buys"; docs/architecture/2026-12-18-restaurant-stock.md).

  The twin's `Fenced skew ts c` is `ts ≤ c + skew ∧ c ≤ ts + skew`: a signed
  timestamp `ts` within `skew` of the appender's clock reading `c`. It proves,
  for any skew and any reachable stock, that a hold placed (signed `tp`) when
  the clock read `cp` is refused preparation by every fenced event once the
  clock reads `cp + hold + 2 * skew` (`fenced_commit_refused`), and that no
  fenced event expires it before the clock reads `cp + hold - 2 * skew`
  (`fenced_expiry_not_early`). Both rest on one premise about the code: the
  fence admits exactly the events `Fenced` describes.

    * "the fence is the model's predicate" drives
      `CoopSubstrate.RestaurantStock.live_check/3`, with an explicit clock,
      over every restaurant event type, merchants with and without stock and
      timestamps around the bound, and requires it to refuse
      (`:stale_admission_time`) exactly the stock events (a stock command or
      adjustment, or a placement or step of a merchant that tracks stock)
      that are not `Fenced (skew_ms/0) ts now`; nothing else is fenced.
    * The other two properties take the theorems' conclusions to the code:
      events that pass the fence, judged by `RestaurantCore.Admission`, refuse
      a late preparation (`:stock_hold_expired`), and an early event leaves
      the hold active.

  Establishes the premise for these envelopes, not that the Log runs the
  check (`CoopSubstrate.RestaurantStockTest` appends back-dated events
  through the Log), nor that the appender's clock is right.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias CoopSubstrate.Protocol.Envelope
  alias CoopSubstrate.RestaurantStock
  alias RestaurantCore.{Admission, Stock}

  @ch "chapter"
  @gov %{key_id: "governance", pubkey: <<1::256>>}
  @till %{key_id: "till", pubkey: <<2::256>>}
  @larder %{key_id: "larder", pubkey: <<3::256>>}
  @clerk %{key_id: "clerk", pubkey: <<4::256>>}
  @t0 1_800_000_000_000
  @skew RestaurantStock.skew_ms()
  @hold Stock.hold_ms()
  @device_stock ~w(RestaurantStockCommandV1 RestaurantStockAdjustedV1)
  @timed ~w(RestaurantOrderPlacedV1 RestaurantOrderStepV1) ++ @device_stock
  @types @timed ++
           ~w(RestaurantStockRecipePutV1 RestaurantMenuPublishedV1 RestaurantDeviceGrantedV1
              RestaurantDeviceRevokedV1 RestaurantDispatchGrantedV1 RestaurantCatalogProductPutV1
              RestaurantDeliveryStepV1 SomeOtherEventV1)

  # The twin's `Fenced skew ts c`.
  defp fenced?(skew, ts, c), do: ts <= c + skew and c <= ts + skew

  defp env(type, payload, signer, ts),
    do: %Envelope{
      event_id: CoopSubstrate.ULID.generate(),
      type: type,
      chapter_id: @ch,
      payload: payload,
      signers: [signer],
      timestamp_ms: ts
    }

  # "shop" tracks stock (a recipe and a receipt); "plain" does not.
  defp gate do
    Enum.reduce(
      [
        grant(@till, ~w(checkout accept start_preparing cancel)),
        grant(@larder, ["stock"]),
        grant(@clerk, ["stock_adjust"]),
        env(
          "RestaurantMenuPublishedV1",
          %{
            "merchant_id" => "shop",
            "currency" => "USD",
            "expected_revision" => 0,
            "items" => [
              %{"id" => "burger", "sku" => "BURGER", "name" => "Burger", "price_minor" => 1200}
            ]
          },
          @gov,
          @t0
        ),
        env(
          "RestaurantStockRecipePutV1",
          %{
            "merchant_id" => "shop",
            "item_id" => "burger",
            "location" => "kitchen",
            "requirements" => [%{"item" => "patty", "unit" => "each", "per_unit" => 1}]
          },
          @larder,
          @t0
        ),
        receive(0, @t0)
      ],
      %{
        role_keys: %{{@ch, "governance"} => %{"governance" => @gov.pubkey}},
        restaurant: Admission.init()
      },
      fn e, g ->
        assert :ok = Admission.check(e, g)
        %{g | restaurant: Admission.fold(e, g)}
      end
    )
  end

  defp grant(signer, actions),
    do:
      env(
        "RestaurantDeviceGrantedV1",
        %{
          "merchant_id" => "shop",
          "device_id" => signer.key_id,
          "key_id" => signer.key_id,
          "actor" => "admin",
          "actions" => actions,
          "pubkey" => {:bytes, signer.pubkey}
        },
        @gov,
        @t0
      )

  defp receive(version, ts),
    do:
      env(
        "RestaurantStockCommandV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "delivery-#{version}",
          "command" => %{
            "schema" => "bizkit.inventory.command.v1",
            "op" => "receive",
            "id" => "receive-#{version}",
            "expected_version" => version,
            "merchant" => "shop",
            "item" => "patty",
            "unit" => "each",
            "location" => "kitchen",
            "quantity" => 5
          }
        },
        @larder,
        ts
      )

  defp adjustment(version, delta, ts),
    do:
      env(
        "RestaurantStockAdjustedV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "count-sheet-#{version}",
          "adjustment" => %{
            "id" => "count-#{version}",
            "item" => "patty",
            "unit" => "each",
            "location" => "kitchen",
            "delta" => delta,
            "reason" => "count",
            "expected_version" => version
          }
        },
        @clerk,
        ts
      )

  defp order(ts),
    do:
      env(
        "RestaurantOrderPlacedV1",
        %{
          "merchant_id" => "shop",
          "order_id" => "o1",
          "cart_id" => "c1",
          "principal_id" => "guest:o1",
          "channel" => "web",
          "idempotency_key" => "k1",
          "fulfillment" => "pickup",
          "menu_revision" => 1,
          "currency" => "USD",
          "lines" => [
            %{
              "item_id" => "burger",
              "name" => "Burger",
              "unit_minor" => 1200,
              "quantity" => 1,
              "discount_minor" => 0
            }
          ],
          "subtotal_minor" => 1200,
          "total_minor" => 1200,
          "adjustments" => %{
            "discount_total" => 0,
            "tax_total" => 0,
            "delivery_fee" => 0,
            "tip" => 0
          }
        },
        @till,
        ts
      )

  defp step(action, version, ts),
    do:
      env(
        "RestaurantOrderStepV1",
        %{
          "merchant_id" => "shop",
          "order_id" => "o1",
          "command_id" => action,
          "expected_version" => version,
          "action" => action,
          "reason" => "fence"
        },
        @till,
        ts
      )

  # Pass the fence at clock reading `now`, then Admission.
  defp admit!(g, e, now) do
    assert RestaurantStock.live_check(e, g, now) == :ok
    assert :ok = Admission.check(e, g)
    %{g | restaurant: Admission.fold(e, g)}
  end

  defp hold(g),
    do: Stock.aggregate(g.restaurant.stock, @ch, "shop", "patty").reservations["o1"]

  # An offset around the bound: anywhere in three skews, or at the bound.
  defp offset do
    one_of([
      integer((-3 * @skew)..(3 * @skew)),
      member_of([-@skew - 1, -@skew, 0, @skew, @skew + 1])
    ])
  end

  property "the fence is the model's predicate: |ts - now| <= skew_ms, for stock events only" do
    g = gate()
    assert Admission.stock_tracked?(g.restaurant, @ch, "shop")
    refute Admission.stock_tracked?(g.restaurant, @ch, "plain")

    check all(
            type <- member_of(@types),
            merchant <- member_of(~w(shop plain)),
            now <- integer(@t0..(@t0 + 10 * @hold)),
            d <- offset(),
            max_runs: 2_000
          ) do
      e = env(type, %{"merchant_id" => merchant}, @till, now + d)

      fenced =
        type in @timed and
          (type in @device_stock or
             Admission.stock_tracked?(g.restaurant, @ch, merchant))

      want =
        if fenced and not fenced?(@skew, now + d, now),
          do: {:error, :stale_admission_time},
          else: :ok

      assert RestaurantStock.live_check(e, g, now) == want
    end
  end

  # The fence is one predicate over the envelope, whatever it says: an
  # adjustment the fence admits is judged by Admission like any other.
  test "an adjustment is fenced like a stock command, then judged by Admission" do
    g = gate()
    now = @t0 + @hold

    for d <- [-@skew - 1, @skew + 1] do
      assert RestaurantStock.live_check(adjustment(1, -1, now + d), g, now) ==
               {:error, :stale_admission_time}
    end

    for d <- [-@skew, 0, @skew] do
      e = adjustment(1, -1, now + d)
      assert RestaurantStock.live_check(e, g, now) == :ok
      assert :ok = Admission.check(e, g)
    end

    assert Admission.check(adjustment(1, -6, now), g) ==
             {:error, :adjustment_exceeds_available}
  end

  # fenced_commit_refused: a hold placed when the clock read cp is refused
  # preparation by any event the fence admits once the clock reads
  # cp + hold + 2 * skew.
  property "past cp + hold + 2 * skew, no fenced event commits the hold" do
    check all(
            cp <- integer((@t0 + @skew)..(@t0 + @hold)),
            dp <- integer(-@skew..@skew),
            late <- integer(0..(2 * @hold)),
            dc <- integer(-@skew..@skew)
          ) do
      tp = cp + dp
      g = gate() |> admit!(order(tp), cp) |> admit!(step("accept", 0, tp), cp)
      assert %{status: :active, expires_at_ms: expires} = hold(g)
      assert expires == tp + @hold

      cc = cp + @hold + 2 * @skew + late
      tc = cc + dc
      e = step("start_preparing", 1, tc)
      assert RestaurantStock.live_check(e, g, cc) == :ok
      assert Admission.check(e, g) == {:error, :stock_hold_expired}
    end
  end

  # fenced_expiry_not_early: no event the fence admits before the clock reads
  # cp + hold - 2 * skew expires the hold.
  property "before cp + hold - 2 * skew, no fenced event expires the hold" do
    check all(
            cp <- integer((@t0 + @skew)..(@t0 + @hold)),
            dp <- integer(-@skew..@skew),
            early <- integer(1..(@hold - 2 * @skew)),
            de <- integer(-@skew..@skew)
          ) do
      tp = cp + dp
      g = admit!(gate(), order(tp), cp)
      ce = cp + @hold - 2 * @skew - early
      te = ce + de
      version = Stock.aggregate(g.restaurant.stock, @ch, "shop", "patty").version
      g = admit!(g, receive(version, te), ce)
      assert %{status: :active} = hold(g)
      g = admit!(g, adjustment(version + 1, -1, te), ce)
      assert %{status: :active} = hold(g)
      g = admit!(g, step("accept", 0, te), ce)
      assert %{status: :active} = hold(g)
      g = admit!(g, step("start_preparing", 1, te), ce)
      assert %{status: :committed} = hold(g)
    end
  end
end
