defmodule CommerceCore.RestaurantCatalogTest do
  # RestaurantCatalogProductPutV1 folds through this app's CatalogAdmission, and
  # restaurant_core cannot depend on commerce_core, so the restaurant's catalog
  # rules are proved here, where both kernels load.
  use ExUnit.Case, async: true

  alias RestaurantCore.Admission

  @gov %{key_id: "governance", pubkey: <<1::256>>}
  @admin %{key_id: "admin", pubkey: <<2::256>>}
  @till %{key_id: "till", pubkey: <<3::256>>}

  defp event(type, payload, signer),
    do: %{type: type, payload: payload, signers: [signer], chapter_id: "chapter"}

  defp grant(signer, actions),
    do:
      event(
        "RestaurantDeviceGrantedV1",
        %{
          "merchant_id" => "shop",
          "device_id" => signer.key_id,
          "key_id" => signer.key_id,
          "actor" => "admin",
          "actions" => actions,
          "pubkey" => {:bytes, signer.pubkey}
        },
        @gov
      )

  defp product(version, id, overrides \\ %{}) do
    Map.merge(
      %{
        "schema" => "bizkit.catalog.product.v1",
        "merchant" => "shop",
        "expected_version" => version,
        "id" => id,
        "sku" => String.upcase(id),
        "visibility" => "published",
        "prices" => [%{"currency" => "USD", "minor_units" => 1250}],
        "variants" => [],
        "tax_context" => "prepared_food",
        "name" => String.capitalize(id)
      },
      overrides
    )
  end

  defp put(product, signer \\ @admin),
    do:
      event(
        "RestaurantCatalogProductPutV1",
        %{"merchant_id" => "shop", "product" => product},
        signer
      )

  defp legacy(revision),
    do:
      event(
        "RestaurantMenuPublishedV1",
        %{
          "merchant_id" => "shop",
          "currency" => "USD",
          "expected_revision" => revision,
          "items" => [%{"id" => "tea", "sku" => "TEA", "name" => "Tea", "price_minor" => 300}]
        },
        @gov
      )

  defp admit(gate, event) do
    assert :ok = Admission.check(event, gate)
    %{gate | restaurant: Admission.fold(event, gate)}
  end

  defp gate do
    initial = %{
      role_keys: %{{"chapter", "governance"} => %{"governance" => @gov.pubkey}},
      restaurant: Admission.init()
    }

    initial |> admit(grant(@admin, ["catalog"])) |> admit(grant(@till, ["checkout"]))
  end

  defp order(revision, lines, principal \\ "customer") do
    subtotal = Enum.sum(Enum.map(lines, &(&1["unit_minor"] * &1["quantity"])))

    event(
      "RestaurantOrderPlacedV1",
      %{
        "merchant_id" => "shop",
        "order_id" => "order-#{revision}-#{length(lines)}",
        "cart_id" => "cart",
        "principal_id" => principal,
        "channel" => "web",
        "idempotency_key" => "key-#{revision}-#{length(lines)}",
        "fulfillment" => "pickup",
        "menu_revision" => revision,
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

  defp line(id, name, unit, extra \\ %{}),
    do:
      Map.merge(
        %{
          "item_id" => id,
          "name" => name,
          "unit_minor" => unit,
          "quantity" => 1,
          "discount_minor" => 0
        },
        extra
      )

  test "only a device granted catalog signs a product, for its own merchant" do
    g = gate()

    assert Admission.check(put(product(0, "meal"), @till), g) == {:error, :forbidden}
    assert Admission.check(put(product(0, "meal"), @gov), g) == {:error, :forbidden}

    assert Admission.check(put(product(0, "meal", %{"merchant" => "other"})), g) ==
             {:error, :wrong_merchant}

    assert :ok = Admission.check(put(product(0, "meal")), g)
  end

  test "a restaurant catalog keeps one currency and named, single-priced, welcome-tagged products" do
    g = gate()

    unnamed = Map.delete(product(0, "meal"), "name")
    assert Admission.check(put(unnamed), g) == {:error, :invalid_restaurant_menu}

    for {overrides, reason} <- [
          {%{"name" => "  "}, :invalid_catalog_name},
          {%{"tags" => ["vip"]}, :invalid_restaurant_menu},
          {%{"tags" => ["dessert", "dessert"]}, :invalid_catalog_tags},
          {%{
             "prices" => [
               %{"currency" => "USD", "minor_units" => 1},
               %{"currency" => "EUR", "minor_units" => 1}
             ]
           }, :invalid_restaurant_menu},
          {%{
             "variants" => [
               %{
                 "id" => "big",
                 "sku" => "BIG",
                 "prices" => [%{"currency" => "USD", "minor_units" => 1}]
               }
             ]
           }, :invalid_restaurant_menu}
        ] do
      assert Admission.check(put(product(0, "meal", overrides)), g) == {:error, reason},
             inspect(overrides)
    end

    g = admit(g, put(product(0, "meal")))

    eur = %{"prices" => [%{"currency" => "EUR", "minor_units" => 900}]}
    assert Admission.check(put(product(1, "cake", eur)), g) == {:error, :invalid_restaurant_menu}
    assert Admission.check(put(product(0, "cake")), g) == {:error, :stale_catalog_revision}
  end

  test "the catalog becomes the menu: published products only, and legacy publication stops" do
    g = gate() |> admit(legacy(0))

    assert %{revision: 1, items: [%{"id" => "tea"}]} =
             Admission.menu(g.restaurant, "chapter", "shop")

    g =
      g
      |> admit(put(product(0, "meal", %{"tags" => ["entree"]})))
      |> admit(put(product(1, "secret", %{"visibility" => "hidden"})))

    # The catalog's revision continues the signed menu's: 1 + 2 puts.
    assert Admission.menu(g.restaurant, "chapter", "shop") == %{
             revision: 3,
             currency: "USD",
             items: [
               %{
                 "id" => "meal",
                 "sku" => "MEAL",
                 "name" => "Meal",
                 "price_minor" => 1250,
                 "tags" => ["entree"]
               }
             ]
           }

    assert Admission.menu(g.restaurant, "chapter", "elsewhere") == nil
    assert Admission.check(legacy(1), g) == {:error, :menu_moved_to_catalog}
  end

  test "orders bind to the catalog's revision and terms, welcome gifts included" do
    g =
      gate()
      |> admit(put(product(0, "meal")))
      |> admit(put(product(1, "steak", %{"tags" => ["top_tier"]})))
      |> admit(put(product(2, "secret", %{"visibility" => "hidden"})))

    paid = line("meal", "Meal", 1250)
    gift = line("steak", "Steak", 0, %{"gift" => true})

    assert :ok = Admission.check(order(3, [paid]), g)
    assert :ok = Admission.check(order(3, [paid, gift]), g)
    assert Admission.check(order(2, [paid]), g) == {:error, :stale_menu}

    for bad <- [
          line("meal", "Meal", 1249),
          line("meal", "Supper", 1250),
          line("secret", "Secret", 1250)
        ] do
      assert Admission.check(order(3, [bad]), g) == {:error, :menu_line_mismatch}
    end

    assert Admission.check(order(3, [paid, line("meal", "Meal", 0, %{"gift" => true})]), g) ==
             {:error, :welcome_gift_not_offered}
  end

  test "replay folds the same state the checked appends built" do
    events = [
      grant(@admin, ["catalog"]),
      legacy(0),
      put(product(0, "meal")),
      put(product(1, "meal", %{"prices" => [%{"currency" => "USD", "minor_units" => 1300}]}))
    ]

    initial = %{
      role_keys: %{{"chapter", "governance"} => %{"governance" => @gov.pubkey}},
      restaurant: Admission.init()
    }

    checked = Enum.reduce(events, initial, &admit(&2, &1))

    replayed =
      Enum.reduce(events, initial.restaurant, &Admission.fold(&1, %{initial | restaurant: &2}))

    assert replayed == checked.restaurant

    assert %{revision: 3, items: [%{"price_minor" => 1300}]} =
             Admission.menu(replayed, "chapter", "shop")
  end
end
