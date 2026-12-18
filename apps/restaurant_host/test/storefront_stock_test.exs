defmodule RestaurantHost.StorefrontStockTest do
  @moduledoc """
  Ingredient stock as the storefront shows it (#82): an item whose stock is
  used up reads "Sold out" and cannot be added, a basket cannot ask for more
  than is left, and the marks follow the Log as orders hold stock.
  """
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias RestaurantHost.{Orders, Restaurant, World}

  @endpoint RestaurantHost.Web.Endpoint
  @items [
    %{
      "id" => "steak",
      "sku" => "STEAK",
      "name" => "Steak",
      "price_minor" => 3000,
      "tags" => ["top_tier"]
    },
    %{"id" => "burger", "sku" => "BURGER", "name" => "Burger", "price_minor" => 1500},
    %{"id" => "soda", "sku" => "SODA", "name" => "Soda", "price_minor" => 300}
  ]

  setup do
    world = World.build()
    World.publish_menu!(world, @items)
    World.stock!(world, [{"steak", "beef", 1}, {"burger", "beef", 1}], [{"beef", 2}])
    {:ok, Map.put(world, :restaurant, Restaurant.published_menu(world.restaurant))}
  end

  defp sellable(r, id), do: Enum.find(Orders.menu(r), &(&1.id == id)).sellable

  test "the menu counts what can still be sold; untracked items are unlimited", %{restaurant: r} do
    assert sellable(r, "steak") == 2
    assert sellable(r, "soda") == :unlimited
    assert {:ok, _} = Orders.place(r, %{"steak" => 2}, "Ana", "k-1", nil, "pickup", nil)
    assert sellable(r, "steak") == 0
  end

  test "the storefront caps a basket at the stock left and marks a sold-out item", %{
    restaurant: r
  } do
    {:ok, view, html} = live(build_conn(), "/")
    refute html =~ "Sold out"

    view |> element("#add-steak") |> render_click()
    html = view |> element("#add-steak") |> render_click()
    assert html =~ "2 × Steak"
    assert view |> has_element?("#add-steak[disabled]")
    refute view |> has_element?("#add-soda[disabled]")

    # Another customer takes the last two: this page marks steak sold out and
    # drops it from the basket.
    {:ok, _} = Orders.place(r, %{"steak" => 2}, "Ben", "k-2", nil, "pickup", nil)
    html = render(view)
    assert html =~ ~s(id="sold-out-steak")
    refute html =~ "× Steak"
    assert view |> has_element?("#add-steak[disabled]")
  end

  test "a basket trims itself when stock goes while the page is open", %{restaurant: r} do
    {:ok, view, _} = live(build_conn(), "/")
    view |> element("#add-steak") |> render_click()
    view |> element("#add-soda") |> render_click()

    {:ok, _} = Orders.place(r, %{"steak" => 2}, "Ben", "k-3", nil, "pickup", nil)
    html = render(view)
    refute html =~ "× Steak"
    assert html =~ "1 × Soda"

    html = view |> form("#place", %{"name" => "Ana"}) |> render_submit()
    assert html =~ "Thanks, Ana"

    assert [%{lines: [%{"item_id" => "soda"}]}] =
             Enum.filter(Orders.list(r), &(&1.pickup_name == "Ana"))
  end

  # Each item alone still sells (one beef left each way), but together they
  # need two: the Log refuses, and the page says so without placing.
  test "a placement refused for stock tells the customer and updates the menu", %{
    restaurant: r
  } do
    {:ok, _} = Orders.place(r, %{"steak" => 1}, "Ben", "k-4", nil, "pickup", nil)
    {:ok, view, _} = live(build_conn(), "/")
    view |> element("#add-steak") |> render_click()
    view |> element("#add-burger") |> render_click()

    html = view |> form("#place", %{"name" => "Ana"}) |> render_submit()
    refute html =~ "Thanks, Ana"
    assert html =~ "just sold out"
    assert html =~ "× Steak"
  end
end
