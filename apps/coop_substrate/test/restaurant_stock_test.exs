defmodule CoopSubstrate.RestaurantStockTest do
  @moduledoc """
  Restaurant stock through the signed Log (#82): the single appender judges
  concurrent placements one at a time against the advancing stock, so orders
  racing for the last ingredients hold exactly what exists; a crashed writer
  restarts to the same stock; and the clock fence refuses back-dated events.
  """
  use CoopSubstrate.LogCase, async: false
  alias CoopSubstrate.{Log, RestaurantStock}
  alias CoopSubstrate.Projections.Membership

  @ch "chapter-genesis"

  setup do
    gov = new_member("governance")
    pos = new_member("restaurant_device")
    larder = new_member("restaurant_device")
    clerk = new_member("restaurant_device")

    {:ok, _} =
      Log.append(
        signed_event(gov, "RoleKeyDeclared", %{
          "role" => "governance",
          "key_id" => gov.signer.key_id,
          "pubkey" => {:bytes, gov.signer.pubkey}
        })
      )

    for {device, actions} <- [
          {pos, ~w(checkout accept start_preparing cancel)},
          {larder, ["stock"]},
          {clerk, ["stock_adjust"]}
        ] do
      {:ok, _} =
        Log.append(
          signed_event(gov, "RestaurantDeviceGrantedV1", %{
            "merchant_id" => "shop",
            "device_id" => "device-" <> device.signer.key_id,
            "key_id" => device.signer.key_id,
            "pubkey" => {:bytes, device.signer.pubkey},
            "actor" => "admin",
            "actions" => actions
          })
        )
    end

    {:ok, _} =
      Log.append(
        signed_event(larder, "RestaurantStockRecipePutV1", %{
          "merchant_id" => "shop",
          "item_id" => "burger",
          "location" => "kitchen",
          "requirements" => [
            %{"item" => "bun", "unit" => "each", "per_unit" => 1},
            %{"item" => "patty", "unit" => "each", "per_unit" => 1}
          ]
        })
      )

    {:ok, _} = Log.append(receive(larder, "bun", 10, 0))
    {:ok, _} = Log.append(receive(larder, "patty", 3, 0))
    {:ok, pos: pos, larder: larder, clerk: clerk}
  end

  defp receive(larder, item, q, version, attrs \\ []),
    do:
      signed_event(
        larder,
        "RestaurantStockCommandV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "delivery-note",
          "command" => %{
            "schema" => "bizkit.inventory.command.v1",
            "op" => "receive",
            "id" => "receive-#{item}-#{version}",
            "expected_version" => version,
            "merchant" => "shop",
            "item" => item,
            "unit" => "each",
            "location" => "kitchen",
            "quantity" => q
          }
        },
        attrs
      )

  defp waste(clerk, item, q, version, attrs \\ []),
    do:
      signed_event(
        clerk,
        "RestaurantStockAdjustedV1",
        %{
          "merchant_id" => "shop",
          "source_ref" => "waste-log",
          "adjustment" => %{
            "id" => "waste-#{item}-#{version}",
            "item" => item,
            "unit" => "each",
            "location" => "kitchen",
            "delta" => -q,
            "reason" => "waste",
            "expected_version" => version
          }
        },
        attrs
      )

  defp checkout(pos, n, attrs \\ []),
    do:
      signed_event(
        pos,
        "RestaurantOrderPlacedV1",
        %{
          "merchant_id" => "shop",
          "order_id" => "o#{n}",
          "cart_id" => "cart#{n}",
          "principal_id" => "guest:#{n}",
          "channel" => "web",
          "idempotency_key" => "k#{n}",
          "fulfillment" => "pickup",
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
        attrs
      )

  defp stock(item),
    do: RestaurantCore.Stock.aggregate(Log.gate().restaurant.stock, @ch, "shop", item)

  defp available(item) do
    {:ok, n} = InventoryCore.available(stock(item), "shop", "kitchen")
    n
  end

  test "twelve concurrent orders for three patties hold exactly three", %{pos: pos} do
    results =
      1..12
      |> Enum.map(&checkout(pos, &1))
      |> Task.async_stream(&Log.append/1, max_concurrency: 12, ordered: false)
      |> Enum.map(fn {:ok, result} -> result end)

    {admitted, refused} = Enum.split_with(results, &match?({:ok, _}, &1))
    assert length(admitted) == 3
    assert Enum.all?(refused, &(inspect(&1) =~ "out_of_stock"))
    assert {available("patty"), available("bun")} == {0, 7}

    held = admitted |> Enum.map(fn {:ok, [e]} -> e.payload["order_id"] end) |> Enum.sort()

    assert stock("patty").reservations |> Map.keys() |> Enum.sort() == held
    assert :ok = InventoryCore.check(stock("patty"), "shop")
  end

  test "a killed writer restarts to the same stock, and replay agrees", %{pos: pos} do
    for n <- 1..2, do: assert({:ok, _} = Log.append(checkout(pos, n)))

    for {action, v} <- [{"accept", 0}, {"start_preparing", 1}] do
      {:ok, _} =
        Log.append(
          signed_event(pos, "RestaurantOrderStepV1", %{
            "merchant_id" => "shop",
            "order_id" => "o1",
            "command_id" => action,
            "expected_version" => v,
            "action" => action
          })
        )
    end

    before = Log.gate().restaurant.stock
    pid = GenServer.whereis(Log.server())
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}

    wait_until(fn ->
      p = GenServer.whereis(Log.server())
      is_pid(p) and p != pid and Process.alive?(p)
    end)

    assert Log.gate().restaurant.stock == before
    assert {:ok, replayed} = Log.replay(Membership)
    assert replayed.restaurant.stock == before

    # o1 consumed a patty, o2 holds one: one left to sell.
    assert {stock("patty").locations["kitchen"], available("patty")} == {2, 1}
    assert {:ok, _} = Log.append(checkout(pos, 3))
    assert {:error, refusal} = Log.append(checkout(pos, 4))
    assert inspect(refusal) =~ "out_of_stock"
  end

  test "the clock fence refuses back-dated stock events", %{
    pos: pos,
    larder: larder,
    clerk: clerk
  } do
    old = System.system_time(:millisecond) - RestaurantStock.skew_ms() - 1_000
    head = Log.head()

    assert {:error, refusal} = Log.append(checkout(pos, 1, timestamp_ms: old))
    assert inspect(refusal) =~ "stale_admission_time"
    assert {:error, refusal} = Log.append(receive(larder, "bun", 1, 1, timestamp_ms: old))
    assert inspect(refusal) =~ "stale_admission_time"
    assert {:error, refusal} = Log.append(waste(clerk, "bun", 1, 1, timestamp_ms: old))
    assert inspect(refusal) =~ "stale_admission_time"
    assert Log.head() == head

    assert {:ok, _} = Log.append(waste(clerk, "bun", 1, 1))
    assert stock("bun").locations["kitchen"] == 9
  end

  test "waste never takes stock that orders hold, through the Log", %{pos: pos, clerk: clerk} do
    for n <- 1..3, do: assert({:ok, _} = Log.append(checkout(pos, n)))
    assert available("patty") == 0
    head = Log.head()

    assert {:error, refusal} = Log.append(waste(clerk, "patty", 1, stock("patty").version))
    assert inspect(refusal) =~ "adjustment_exceeds_available"
    assert Log.head() == head
  end

  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("Log did not restart")
      true -> Process.sleep(20) && wait_until(fun, tries - 1)
    end
  end
end
