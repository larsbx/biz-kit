defmodule RestaurantCore.WelcomeTest do
  @moduledoc """
  The welcome ladder as the single appender admits it: a signed-in
  customer's first three visits each carry one picked gift from the rung's
  tagged items, and nothing else does.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias RestaurantCore.{Admission, Welcome}

  @gov %{key_id: "governance", pubkey: <<1::256>>}
  @till %{key_id: "till", pubkey: <<2::256>>}
  @items [
    %{
      "id" => "steak",
      "sku" => "STEAK",
      "name" => "Steak",
      "price_minor" => 3001,
      "tags" => ["top_tier", "entree"]
    },
    %{
      "id" => "pasta",
      "sku" => "PASTA",
      "name" => "Pasta",
      "price_minor" => 1800,
      "tags" => ["entree"]
    },
    %{
      "id" => "tart",
      "sku" => "TART",
      "name" => "Tart",
      "price_minor" => 700,
      "tags" => ["dessert"]
    },
    %{"id" => "soda", "sku" => "SODA", "name" => "Soda", "price_minor" => 300}
  ]
  @by_id Map.new(@items, &{&1["id"], &1})

  defp event(type, payload, signer \\ @gov),
    do: %{type: type, payload: payload, signers: [signer], chapter_id: "chapter"}

  defp gate do
    g = %{
      role_keys: %{{"chapter", "governance"} => %{"governance" => @gov.pubkey}},
      restaurant: Admission.init()
    }

    [
      event("RestaurantDeviceGrantedV1", %{
        "merchant_id" => "shop",
        "device_id" => "till",
        "key_id" => @till.key_id,
        "actor" => "admin",
        "actions" => ["checkout", "cancel"],
        "pubkey" => {:bytes, @till.pubkey}
      }),
      event("RestaurantMenuPublishedV1", %{
        "merchant_id" => "shop",
        "currency" => "USD",
        "items" => @items,
        "expected_revision" => 0
      })
    ]
    |> Enum.reduce(g, &admit!/2)
  end

  defp admit!(env, g) do
    assert :ok = Admission.check(env, g)
    %{g | restaurant: Admission.fold(env, g)}
  end

  defp line(id, extra \\ %{}) do
    item = @by_id[id]

    Map.merge(
      %{
        "item_id" => id,
        "name" => item["name"],
        "unit_minor" => item["price_minor"],
        "quantity" => 1,
        "discount_minor" => 0
      },
      extra
    )
  end

  defp gift(id, unit), do: line(id, %{"unit_minor" => unit, "gift" => true})

  defp order(n, lines, principal \\ "ada") do
    subtotal = Enum.sum(Enum.map(lines, &(&1["unit_minor"] * &1["quantity"])))

    event(
      "RestaurantOrderPlacedV1",
      %{
        "merchant_id" => "shop",
        "order_id" => "o#{n}",
        "cart_id" => "c#{n}",
        "principal_id" => principal,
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
      @till
    )
  end

  defp cancel(n),
    do:
      event(
        "RestaurantOrderStepV1",
        %{
          "merchant_id" => "shop",
          "order_id" => "o#{n}",
          "command_id" => "cancel-#{n}",
          "expected_version" => 0,
          "action" => "cancel",
          "reason" => "customer"
        },
        @till
      )

  defp rung(g, principal \\ "ada"),
    do: Admission.welcome(g.restaurant, "chapter", "shop", principal)

  test "three visits climb the ladder: top tier free, entree at half, dessert free" do
    g = gate()
    assert rung(g) == {"top_tier", :free}

    g = admit!(order(1, [line("soda"), gift("steak", 0)]), g)
    assert rung(g) == {"entree", :half}

    # The merchant keeps the odd minor unit: 3001 - div(3001, 2).
    assert Admission.check(order(2, [line("soda"), gift("steak", 1500)]), g) ==
             {:error, :menu_line_mismatch}

    g = admit!(order(2, [line("soda"), gift("steak", 1501)]), g)
    assert rung(g) == {"dessert", :free}

    assert Admission.check(order(3, [line("soda"), gift("pasta", 0)]), g) ==
             {:error, :welcome_gift_not_offered}

    g = admit!(order(3, [line("soda"), gift("tart", 0)]), g)
    assert rung(g) == nil

    assert Admission.check(order(4, [line("soda"), gift("tart", 0)]), g) ==
             {:error, :welcome_ladder_climbed}

    assert :ok = Admission.check(order(4, [line("soda")]), g)
  end

  test "a gift is one picked unit of the rung's tags, on a paid order, for a signed-in customer" do
    g = gate()

    for {lines, principal, refusal} <- [
          {[gift("steak", 0)], "ada", :welcome_gift_needs_paid_order},
          {[line("soda"), gift("steak", 0), gift("steak", 0)], "ada", :one_welcome_gift},
          {[line("soda"), gift("pasta", 0)], "ada", :welcome_gift_not_offered},
          {[line("soda"), gift("soda", 0)], "ada", :welcome_gift_not_offered},
          {[line("soda"), gift("ghost", 0)], "ada", :welcome_gift_not_offered},
          {[line("soda"), gift("steak", 0)], "guest:k1", :welcome_gift_needs_sign_in},
          {[line("soda"), gift("steak", 0) |> Map.put("quantity", 2)], "ada",
           :menu_line_mismatch},
          {[line("soda"), gift("steak", 0) |> Map.put("discount_minor", 3001)], "ada",
           :menu_line_mismatch},
          {[line("soda"), gift("steak", 0) |> Map.put("name", "Other")], "ada",
           :menu_line_mismatch}
        ] do
      assert Admission.check(order(1, lines, principal), g) == {:error, refusal}
    end

    assert rung(g, "guest:k1") == nil
    assert rung(g, nil) == nil
  end

  test "skipping the gift uses the visit; a cancelled visit does not count" do
    g = admit!(order(1, [line("soda")]), gate())
    assert rung(g) == {"entree", :half}

    g = admit!(order(2, [line("soda"), gift("pasta", 900)]), g)
    g = admit!(cancel(2), g)
    assert rung(g) == {"entree", :half}

    assert rung(g, "bo") == {"top_tier", :free}
  end

  test "a gift needs a signed menu" do
    g = gate()
    bare = %{g | restaurant: Map.put(g.restaurant, :menus, %{})}
    o = order(1, [line("soda"), gift("steak", 0)])

    assert Admission.check(put_in(o.payload["menu_revision"], 0), bare) ==
             {:error, :welcome_gift_not_offered}
  end

  test "new menus carry welcome tags and no discounts; signed discounts still replay" do
    g = gate()

    publish = fn items ->
      event("RestaurantMenuPublishedV1", %{
        "merchant_id" => "shop",
        "currency" => "USD",
        "items" => items,
        "expected_revision" => 1
      })
    end

    discounted = publish.([Map.put(@by_id["soda"], "discount_minor", 100)])
    assert Admission.check(discounted, g) == {:error, :menu_discounts_retired}
    assert %{revision: 2} = Admission.menu(Admission.fold(discounted, g), "chapter", "shop")

    for tags <- [["happy_hour"], ["entree", "entree"], "entree"] do
      assert Admission.check(publish.([Map.put(@by_id["soda"], "tags", tags)]), g) ==
               {:error, :invalid_restaurant_menu}
    end
  end

  property "a half-price gift splits the price, the merchant keeping the odd unit" do
    check all(price <- integer(1..100_000_000)) do
      paid = Welcome.price(price, :half)
      assert paid + div(price, 2) == price and paid >= price - paid
      assert Welcome.price(price, :free) == 0
    end
  end

  test "the ladder is three rungs and ends" do
    assert Enum.map(0..3, &Welcome.rung/1) ==
             [{"top_tier", :free}, {"entree", :half}, {"dessert", :free}, nil]

    assert Welcome.choices(@items, Welcome.rung(1)) |> Enum.map(& &1["id"]) == ["steak", "pasta"]
    assert Welcome.choices(@items, nil) == []
  end
end
