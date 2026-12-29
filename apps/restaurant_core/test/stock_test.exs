defmodule RestaurantCore.StockTest do
  @moduledoc """
  Ingredient stock as the single appender admits it (#82): an order holds its
  whole basket or nothing, starting preparation commits the hold, cancelling
  before that releases it, and holds expire in ledger time.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias RestaurantCore.{Admission, Stock}

  @gov %{key_id: "governance", pubkey: <<1::256>>}
  @till %{key_id: "till", pubkey: <<2::256>>}
  @larder %{key_id: "larder", pubkey: <<3::256>>}
  @clerk %{key_id: "clerk", pubkey: <<4::256>>}
  @t0 1_800_000_000_000
  @items [
    %{"id" => "burger", "sku" => "BURGER", "name" => "Burger", "price_minor" => 1200},
    %{"id" => "fries", "sku" => "FRIES", "name" => "Fries", "price_minor" => 400},
    %{"id" => "soda", "sku" => "SODA", "name" => "Soda", "price_minor" => 300}
  ]
  @by_id Map.new(@items, &{&1["id"], &1})

  defp event(type, payload, signer, at \\ @t0),
    do: %{
      type: type,
      payload: payload,
      signers: [signer],
      chapter_id: "chapter",
      timestamp_ms: at
    }

  defp grant(signer, device, actions),
    do:
      event(
        "RestaurantDeviceGrantedV1",
        %{
          "merchant_id" => "shop",
          "device_id" => device,
          "key_id" => signer.key_id,
          "actor" => "admin",
          "actions" => actions,
          "pubkey" => {:bytes, signer.pubkey}
        },
        @gov
      )

  defp history do
    [
      grant(@till, "till", ["checkout", "start_preparing", "cancel", "accept"]),
      grant(@larder, "larder", ["stock"]),
      grant(@clerk, "clerk", ["stock_adjust"]),
      event(
        "RestaurantMenuPublishedV1",
        %{
          "merchant_id" => "shop",
          "currency" => "USD",
          "items" => @items,
          "expected_revision" => 0
        },
        @gov
      ),
      recipe("burger", [{"bun", "each", 1}, {"patty", "each", 1}]),
      recipe("fries", [{"potato", "g", 150}]),
      receive("bun", "each", 3, 0),
      receive("patty", "each", 2, 0),
      receive("potato", "g", 1000, 0)
    ]
  end

  defp gate(events \\ history()) do
    Enum.reduce(
      events,
      %{
        role_keys: %{{"chapter", "governance"} => %{"governance" => @gov.pubkey}},
        restaurant: Admission.init()
      },
      &admit!/2
    )
  end

  defp admit!(env, g) do
    assert :ok = Admission.check(env, g)
    %{g | restaurant: Admission.fold(env, g)}
  end

  defp recipe(item, reqs, location \\ "kitchen"),
    do:
      event(
        "RestaurantStockRecipePutV1",
        %{
          "merchant_id" => "shop",
          "item_id" => item,
          "location" => location,
          "requirements" =>
            Enum.map(reqs, fn {i, u, n} -> %{"item" => i, "unit" => u, "per_unit" => n} end)
        },
        @larder
      )

  defp receive(item, unit, q, version, op \\ "receive"),
    do:
      event(
        "RestaurantStockCommandV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "delivery-note-#{item}-#{version}",
          "command" => %{
            "schema" => "bizkit.inventory.command.v1",
            "op" => op,
            "id" => "#{op}-#{item}-#{version}",
            "expected_version" => version,
            "merchant" => "shop",
            "item" => item,
            "unit" => unit,
            "location" => "kitchen",
            "quantity" => q
          }
        },
        @larder
      )

  defp adjust(item, unit, delta, reason, version, at \\ @t0),
    do:
      event(
        "RestaurantStockAdjustedV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "#{reason}-sheet-#{item}-#{version}",
          "adjustment" => %{
            "id" => "#{reason}-#{item}-#{version}",
            "item" => item,
            "unit" => unit,
            "location" => "kitchen",
            "delta" => delta,
            "reason" => reason,
            "expected_version" => version
          }
        },
        @clerk,
        at
      )

  defp line(id, q \\ 1) do
    item = @by_id[id]

    %{
      "item_id" => id,
      "name" => item["name"],
      "unit_minor" => item["price_minor"],
      "quantity" => q,
      "discount_minor" => 0
    }
  end

  defp order(n, lines, at \\ @t0) do
    subtotal = Enum.sum(Enum.map(lines, &(&1["unit_minor"] * &1["quantity"])))

    event(
      "RestaurantOrderPlacedV1",
      %{
        "merchant_id" => "shop",
        "order_id" => "o#{n}",
        "cart_id" => "c#{n}",
        "principal_id" => "guest:k#{n}",
        "channel" => "web",
        "idempotency_key" => "k#{n}",
        "fulfillment" => "pickup",
        "menu_revision" => 1,
        "currency" => "USD",
        "lines" => lines,
        "subtotal_minor" => subtotal,
        "total_minor" => subtotal,
        "adjustments" => %{
          "discount_total" => 0,
          "tax_total" => 0,
          "delivery_fee" => 0,
          "tip" => 0
        }
      },
      @till,
      at
    )
  end

  defp step(n, action, version, at \\ @t0),
    do:
      event(
        "RestaurantOrderStepV1",
        %{
          "merchant_id" => "shop",
          "order_id" => "o#{n}",
          "command_id" => "#{action}-#{n}",
          "expected_version" => version,
          "action" => action,
          "reason" => "test"
        },
        @till,
        at
      )

  defp stock(g, item), do: Stock.aggregate(g.restaurant.stock, "chapter", "shop", item)

  defp available(g, item) do
    {:ok, n} = InventoryCore.available(stock(g, item), "shop", "kitchen")
    n
  end

  defp on_hand(g, item), do: stock(g, item).locations["kitchen"]

  defp sellable(g, item, at \\ @t0),
    do: Admission.sellable(g.restaurant, "chapter", "shop", item, at)

  test "an order holds its whole basket in the event that places it" do
    g = admit!(order(1, [line("burger", 2), line("fries")]), gate())

    assert {available(g, "bun"), available(g, "patty"), available(g, "potato")} == {1, 0, 850}
    assert {on_hand(g, "bun"), on_hand(g, "patty")} == {3, 2}
    assert sellable(g, "burger") == 0
    assert sellable(g, "fries") == 5
    assert sellable(g, "soda") == :unlimited
  end

  test "one ingredient short refuses the order and holds nothing" do
    g = admit!(order(1, [line("burger")]), gate())

    # Two burgers need two patties; one is left.
    assert Admission.check(order(2, [line("burger", 2), line("fries")]), g) ==
             {:error, :out_of_stock}

    before = g.restaurant.stock
    assert {:error, :out_of_stock} = Admission.check(order(2, [line("burger", 2)]), g)
    assert g.restaurant.stock == before

    # What is left still sells.
    g = admit!(order(3, [line("burger"), line("fries")]), g)
    assert {available(g, "bun"), available(g, "patty")} == {1, 0}
  end

  test "lines of one item add up, and untracked items need no stock" do
    g = gate()

    assert Admission.check(order(1, [line("burger", 2), line("burger", 1)]), g) ==
             {:error, :out_of_stock}

    g = admit!(order(2, [line("soda", 9)]), g)
    assert available(g, "bun") == 3
  end

  test "a retried placement holds nothing twice" do
    g = admit!(order(1, [line("burger")]), gate())
    assert {:error, _} = Admission.check(order(1, [line("burger")]), g)
    assert available(g, "patty") == 1
  end

  # Stock itself keeps the order id as the basket's key, not only Admission's
  # `order_exists`: a retry naming other items, or the same at another time,
  # holds nothing, before or after the first hold is settled.
  test "an order id that held stock holds nothing again, whatever the retry's basket" do
    s = gate().restaurant.stock
    at = @t0
    burger = [%{"item_id" => "burger", "quantity" => 1}]
    fries = [%{"item_id" => "fries", "quantity" => 1}]
    {:ok, s} = Stock.reserve(s, "chapter", "shop", "o1", burger, at)

    assert Stock.reserve(s, "chapter", "shop", "o1", fries, at) == {:error, :stock_already_held}

    assert Stock.reserve(s, "chapter", "shop", "o1", burger, at + 1) ==
             {:error, :stock_already_held}

    {:ok, s} = Stock.settle(s, "chapter", "shop", "o1", :release, at)
    assert Stock.reserve(s, "chapter", "shop", "o1", fries, at) == {:error, :stock_already_held}
    assert {:ok, _} = Stock.reserve(s, "chapter", "shop", "o2", fries, at)
  end

  # Device and order command ids live in separate namespaces of each
  # aggregate's seen ids: a device command named like an order, or like that
  # order's commit, release or expiry, neither blocks the order nor is blocked.
  test "a device command id never collides with an order's own command ids" do
    named = fn id, version ->
      put_in(receive("bun", "each", 1, version).payload["command"]["id"], id)
    end

    g =
      Enum.reduce(
        [named.("o1", 1), named.("commit:o1", 2), named.("release:o2", 3)],
        gate(),
        &admit!/2
      )

    g = admit!(order(1, [line("burger")]), g)
    g = admit!(step(1, "accept", 0), g)
    g = admit!(step(1, "start_preparing", 1), g)
    g = admit!(order(2, [line("burger")]), g)
    g = admit!(step(2, "cancel", 0), g)
    assert on_hand(g, "bun") == 5
    assert available(g, "bun") == 5

    assert Admission.check(named.("o1", stock(g, "bun").version), g) ==
             {:error, :duplicate_stock_command}

    g = admit!(named.("o3", stock(g, "bun").version), g)
    assert admit!(order(3, [line("burger")]), g)
  end

  test "starting preparation commits; cancelling before releases; cancelling after keeps" do
    g = gate()
    g = admit!(order(1, [line("burger")]), g)
    g = admit!(order(2, [line("burger")]), g)
    assert available(g, "patty") == 0

    g = admit!(step(1, "accept", 0), g)
    g = admit!(step(1, "start_preparing", 1), g)
    assert {on_hand(g, "patty"), available(g, "patty")} == {1, 0}

    g = admit!(step(2, "cancel", 0), g)
    assert {on_hand(g, "patty"), available(g, "patty")} == {1, 1}

    g = admit!(step(1, "cancel", 2), g)
    assert {on_hand(g, "patty"), available(g, "patty")} == {1, 1}
    assert :ok = InventoryCore.check(stock(g, "patty"), "shop")
  end

  test "a hold expires in ledger time, and an expired order cannot start" do
    g = admit!(order(1, [line("burger", 2)]), gate())
    later = @t0 + Stock.hold_ms()

    assert sellable(g, "burger", later - 1) == 0
    assert sellable(g, "burger", later) == 2
    assert Admission.check(order(2, [line("burger")], later - 1), g) == {:error, :out_of_stock}

    g = admit!(order(2, [line("burger")], later), g)
    assert available(g, "patty") == 1

    g = admit!(step(1, "accept", 0, later), g)

    assert Admission.check(step(1, "start_preparing", 1, later), g) ==
             {:error, :stock_hold_expired}

    # Cancelling it releases nothing more: the hold already expired.
    g = admit!(step(1, "cancel", 1, later), g)
    assert {on_hand(g, "patty"), available(g, "patty")} == {2, 1}
  end

  test "only a device granted stock signs stock, and only receive and transfer" do
    g = gate()
    forged = %{receive("bun", "each", 1, 1) | signers: [@till]}
    assert Admission.check(forged, g) == {:error, :forbidden}

    reserve =
      update_in(receive("bun", "each", 1, 1).payload["command"], fn c ->
        Map.merge(c, %{
          "op" => "reserve",
          "id" => "x",
          "reservation_id" => "x",
          "expires_at_ms" => @t0 + 1
        })
      end)

    assert Admission.check(reserve, g) == {:error, :stock_command_not_allowed}
    assert Admission.check(receive("bun", "kg", 1, 1), g) == {:error, :stock_unit_mismatch}

    assert Admission.check(
             put_in(receive("bun", "each", 1, 0).payload["command"]["id"], "new"),
             g
           ) ==
             {:error, :stale_stock_version}

    assert Admission.check(receive("bun", "each", 1, 0), g) == {:error, :duplicate_stock_command}

    no_evidence = put_in(receive("bun", "each", 1, 1).payload["source_ref"], " ")
    assert Admission.check(no_evidence, g) == {:error, :missing_stock_evidence}

    assert Admission.check(recipe("burger", [{"bun", "each", 0}]), g) ==
             {:error, :invalid_stock_recipe}
  end

  test "a recipe at a second location makes a mixed order refuse" do
    g = admit!(recipe("fries", [{"potato", "g", 150}], "bar"), gate())

    assert Admission.check(order(1, [line("burger"), line("fries")]), g) ==
             {:error, :mixed_stock_locations}
  end

  # Found by the formal link (#248): sellable/5 read the aggregate's count
  # whatever unit the recipe named, so an item a placement refuses
  # (:stock_unit_mismatch) still showed as sellable.
  test "an item whose recipe names another unit than its stock sells none" do
    g = admit!(recipe("fries", [{"potato", "each", 1}]), gate())
    assert sellable(g, "fries") == 0
    assert Admission.check(order(1, [line("fries")]), g) == {:error, :stock_unit_mismatch}

    g = admit!(recipe("fries", [{"potato", "g", 150}]), g)
    assert sellable(g, "fries") == 6
  end

  test "an empty recipe stops tracking the item" do
    g = admit!(recipe("burger", []), gate())
    assert sellable(g, "burger") == :unlimited
    g = admit!(order(1, [line("burger", 9)]), g)
    assert available(g, "patty") == 2
  end

  test "waste lowers what is on hand; a stocktake count raises or lowers it" do
    g = admit!(adjust("bun", "each", -1, "waste", 1), gate())
    assert {on_hand(g, "bun"), available(g, "bun")} == {2, 2}
    assert sellable(g, "burger") == 2

    g = admit!(adjust("bun", "each", 4, "count", 2), g)
    assert on_hand(g, "bun") == 6
    g = admit!(adjust("potato", "g", -250, "count", 1), g)
    assert on_hand(g, "potato") == 750
    assert sellable(g, "fries") == 5

    for item <- ~w(bun potato), do: assert(:ok = InventoryCore.check(stock(g, item), "shop"))
  end

  test "an adjustment never cuts into stock that open orders hold" do
    g = admit!(order(1, [line("burger", 2)]), gate())
    assert {on_hand(g, "patty"), available(g, "patty")} == {2, 0}
    before = g.restaurant.stock

    assert Admission.check(adjust("patty", "each", -1, "waste", 2), g) ==
             {:error, :adjustment_exceeds_available}

    assert Admission.check(adjust("patty", "each", -1, "count", 2), g) ==
             {:error, :adjustment_exceeds_available}

    assert g.restaurant.stock == before

    # Of three buns two are held: one can go, not two; the holds stay whole.
    assert Admission.check(adjust("bun", "each", -2, "waste", 2), g) ==
             {:error, :adjustment_exceeds_available}

    g = admit!(adjust("bun", "each", -1, "waste", 2), g)
    assert {on_hand(g, "bun"), available(g, "bun")} == {2, 0}

    assert stock(g, "bun").reservations["o1"] ==
             before.stocks[{"chapter", "shop", "bun"}].reservations["o1"]

    # Nothing on hand at a location adjusts nothing away there.
    at_bar =
      put_in(adjust("potato", "g", -1, "waste", 1).payload["adjustment"]["location"], "bar")

    assert Admission.check(at_bar, g) == {:error, :adjustment_exceeds_available}

    # Preparation still commits the whole hold.
    g = admit!(step(1, "accept", 0), g)
    g = admit!(step(1, "start_preparing", 1), g)
    assert {on_hand(g, "bun"), on_hand(g, "patty")} == {0, 0}
    assert :ok = InventoryCore.check(stock(g, "bun"), "shop")
  end

  test "an adjustment expires due holds first and lands at the expired version" do
    g = admit!(order(1, [line("burger", 2)]), gate())
    later = @t0 + Stock.hold_ms()
    version = stock(g, "patty").version

    assert Admission.check(adjust("patty", "each", -1, "waste", version, later - 1), g) ==
             {:error, :adjustment_exceeds_available}

    g = admit!(adjust("patty", "each", -2, "waste", version, later), g)
    assert {on_hand(g, "patty"), available(g, "patty")} == {0, 0}
    assert stock(g, "patty").version == version + 2
    assert %{status: :expired} = stock(g, "patty").reservations["o1"]
  end

  test "only a device granted stock_adjust adjusts stock, and a stock device cannot" do
    g = gate()
    by_larder = %{adjust("bun", "each", -1, "waste", 1) | signers: [@larder]}
    assert Admission.check(by_larder, g) == {:error, :forbidden}
    by_till = %{adjust("bun", "each", -1, "waste", 1) | signers: [@till]}
    assert Admission.check(by_till, g) == {:error, :forbidden}

    # The adjusting device cannot book deliveries or recipes either.
    assert Admission.check(%{receive("bun", "each", 1, 1) | signers: [@clerk]}, g) ==
             {:error, :forbidden}

    assert Admission.check(%{recipe("fries", []) | signers: [@clerk]}, g) == {:error, :forbidden}

    g = admit!(%{recipe("fries", []) | signers: [@larder]}, g)
    assert :ok = Admission.check(adjust("bun", "each", -1, "waste", 1), g)
  end

  test "an adjustment refuses a duplicate, stale, unknown, mis-unit or malformed one" do
    g = admit!(adjust("bun", "each", -1, "waste", 1), gate())
    before = g.restaurant.stock

    assert Admission.check(adjust("bun", "each", -1, "waste", 1), g) ==
             {:error, :duplicate_stock_command}

    resent =
      put_in(adjust("bun", "each", -1, "waste", 2).payload["adjustment"]["id"], "waste-bun-1")

    assert Admission.check(resent, g) == {:error, :duplicate_stock_command}

    # A device receive with the same id is another namespace, and so is an order.
    assert Admission.check(
             put_in(receive("bun", "each", 1, 2).payload["command"]["id"], "waste-bun-1"),
             g
           ) == :ok

    assert Admission.check(adjust("bun", "each", -1, "count", 1), g) ==
             {:error, :stale_stock_version}

    assert Admission.check(adjust("cheese", "each", 3, "count", 0), g) ==
             {:error, :unknown_stock_item}

    assert Admission.check(adjust("bun", "g", -1, "waste", 2), g) ==
             {:error, :stock_unit_mismatch}

    for bad <- [
          adjust("bun", "each", 1, "waste", 2),
          adjust("bun", "each", 0, "count", 2),
          adjust("bun", "each", -1, "theft", 2),
          adjust("bun", "each", -1.0, "waste", 2),
          adjust("bun", "each", -1, "waste", -1),
          update_in(
            adjust("bun", "each", -1, "waste", 2).payload["adjustment"],
            &Map.delete(&1, "location")
          ),
          put_in(adjust("bun", "each", -1, "waste", 2).payload["adjustment"]["extra"], 1),
          put_in(adjust("bun", "each", -1, "waste", 2).payload["adjustment"]["item"], ""),
          put_in(adjust("bun", "each", -1, "waste", 2).payload["adjustment"], "waste")
        ] do
      assert Admission.check(bad, g) == {:error, :invalid_stock_adjustment}, inspect(bad.payload)
    end

    no_evidence = put_in(adjust("bun", "each", -1, "waste", 2).payload["source_ref"], " ")
    assert Admission.check(no_evidence, g) == {:error, :missing_stock_evidence}
    assert g.restaurant.stock == before
  end

  # Random interleavings of placements, steps, deliveries and adjustments: every admitted
  # history keeps each aggregate's invariant, never sells stock it lacks, and
  # replays to the same state.
  property "admitted histories keep stock invariant and replay identically" do
    check all(script <- list_of(op(), max_length: 40), max_runs: 150) do
      {g, admitted} =
        script
        |> Enum.with_index()
        |> Enum.reduce({gate(), history()}, fn {op, i}, {g, log} ->
          env = materialize(op, i, g)

          case env && Admission.check(env, g) do
            :ok -> {%{g | restaurant: Admission.fold(env, g)}, log ++ [env]}
            _ -> {g, log}
          end
        end)

      for item <- ~w(bun patty potato) do
        a = stock(g, item)
        assert :ok = InventoryCore.check(a, "shop")
        assert {:ok, n} = InventoryCore.available(a, "shop", "kitchen")
        assert n >= 0
      end

      assert gate(admitted).restaurant == g.restaurant
    end
  end

  defp op do
    one_of([
      tuple({constant(:order), integer(0..2), integer(0..2), integer(0..3)}),
      tuple({constant(:step), integer(0..20), member_of(~w(accept start_preparing cancel))}),
      tuple({constant(:receive), member_of(~w(bun patty potato)), integer(1..3)}),
      tuple(
        {constant(:adjust), member_of(~w(bun patty potato)), integer(-3..3),
         member_of(~w(waste count)), integer(-1..4)}
      )
    ])
  end

  defp materialize({:order, burgers, fries, hours}, i, _g) do
    lines =
      [{"burger", burgers}, {"fries", fries}, {"soda", 1}]
      |> Enum.filter(fn {_, q} -> q > 0 end)
      |> Enum.map(fn {id, q} -> line(id, q) end)

    order(i, lines, @t0 + hours * div(Stock.hold_ms(), 2))
  end

  defp materialize({:step, n, action}, i, g) do
    case Admission.state(g.restaurant, "chapter", "shop", "o#{n}") do
      nil ->
        nil

      order ->
        %{
          step(n, action, order.version, @t0 + 2 * Stock.hold_ms())
          | payload: Map.put(step(n, action, order.version).payload, "command_id", "c#{i}")
        }
    end
  end

  defp materialize({:receive, item, q}, _i, g) do
    a = stock(g, item)
    receive(item, a.unit, q, a.version)
  end

  # Waste or a count at a random hour, sometimes refused (a positive waste, a
  # zero delta, more than is available): only admitted ones reach the log.
  defp materialize({:adjust, item, delta, reason, hours}, i, g) do
    a = stock(g, item)
    at = @t0 + max(hours, 0) * div(Stock.hold_ms(), 2)
    e = adjust(item, a.unit, delta, reason, a.version, at)
    put_in(e.payload["adjustment"]["id"], "a#{i}")
  end
end
