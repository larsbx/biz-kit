defmodule RestaurantHost.CatalogMenuTest do
  @moduledoc """
  A merchant moves its menu into the product-neutral catalog
  (`RestaurantCatalogProductPutV1`): the storefront serves the catalog's
  published products at its revision, orders bind to it, and the welcome
  ladder reads its tags.
  """
  use ExUnit.Case, async: false

  alias RestaurantHost.{Orders, Restaurant, World}

  defp product(version, id, minor, extra \\ %{}) do
    Map.merge(
      %{
        "schema" => "bizkit.catalog.product.v1",
        "merchant" => "shop",
        "expected_version" => version,
        "id" => id,
        "sku" => String.upcase(id),
        "visibility" => "published",
        "prices" => [%{"currency" => "USD", "minor_units" => minor}],
        "variants" => [],
        "tax_context" => "prepared_food",
        "name" => String.capitalize(id)
      },
      extra
    )
  end

  test "the catalog replaces the signed menu for the storefront and checkout" do
    world = World.build()

    World.publish_menu!(world, [
      %{"id" => "tea", "sku" => "TEA", "name" => "Tea", "price_minor" => 300}
    ])

    r = Restaurant.published_menu(world.restaurant)
    assert {r.menu_revision, Enum.map(r.menu, & &1.id)} == {1, ["tea"]}

    device = World.catalog_device!(world)
    World.put_product!(world, device, product(0, "steak", 3000, %{"tags" => ["top_tier"]}))
    World.put_product!(world, device, product(1, "soda", 300))
    World.put_product!(world, device, product(2, "secret", 900, %{"visibility" => "hidden"}))

    r = Restaurant.published_menu(r)

    assert {r.menu_revision, Enum.map(r.menu, &{&1.id, &1.name, &1.price_minor, &1.tags})} ==
             {4, [{"soda", "Soda", 300, []}, {"steak", "Steak", 3000, ["top_tier"]}]}

    # A checkout still holding the signed menu's revision is stale, not matched.
    assert Orders.place(%{r | menu_revision: 1}, %{"soda" => 1}, "Bo", "c0") ==
             {:error, :stale_menu}

    assert {:ok, _} = Orders.place(r, %{"soda" => 2}, "Bo", "c1")
    assert Orders.place(r, %{"tea" => 1}, "Bo", "c2") == {:error, :unknown_item}

    steak = Enum.find(Orders.welcome(r, "ada").choices, &(&1.id == "steak"))
    assert {:ok, id} = Orders.place(r, %{"soda" => 1}, "Ada", "c3", "ada", "pickup", steak)
    assert %{lines: [_, %{"gift" => true, "unit_minor" => 0}]} = Orders.get(r, id)

    # A reprice moves the revision; a checkout still holding the old one is told so.
    World.put_product!(world, device, product(3, "soda", 350))
    assert Orders.place(r, %{"soda" => 1}, "Bo", "c4") == {:error, :stale_menu}
    assert {:ok, _} = Orders.place(Restaurant.published_menu(r), %{"soda" => 1}, "Bo", "c4")
  end
end
