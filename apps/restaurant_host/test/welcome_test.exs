defmodule RestaurantHost.WelcomeTest do
  @moduledoc """
  The welcome ladder as the storefront offers it: a signed-in customer picks
  one tagged gift on each of their first three visits; guests get none.
  """
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias BizKit.Identity.{Principal, Sessions}
  alias RestaurantHost.{Orders, Restaurant, World}

  @endpoint RestaurantHost.Web.Endpoint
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

  setup do
    world = World.build()
    World.publish_menu!(world, @items)
    {:ok, Map.put(world, :restaurant, Restaurant.published_menu(world.restaurant))}
  end

  defp minor(m), do: m |> Money.to_integer_exp() |> elem(1)

  defp offer(r, who),
    do:
      with(
        %{} = w <- Orders.welcome(r, who),
        do: {w.rung, Enum.map(w.choices, &{&1.id, minor(&1.price)})}
      )

  defp pick(r, who, id), do: Enum.find(Orders.welcome(r, who).choices, &(&1.id == id))
  defp forged(id), do: %{id: id, name: id, price: Money.zero(:USD)}

  test "a customer picks a gift on each of three visits, then the ladder ends", %{restaurant: r} do
    assert offer(r, "ada") == {{"top_tier", :free}, [{"steak", 0}]}
    steak = pick(r, "ada", "steak")
    assert {:ok, priced} = Orders.price(r, %{"soda" => 1}, steak)
    assert [%{item_id: "soda"}, %{item_id: "steak", gift: true}] = priced.lines
    # Michigan 6% on the paid soda only.
    assert {minor(priced.subtotal), minor(priced.total)} == {300, 318}

    assert {:ok, o1} = Orders.place(r, %{"soda" => 1}, "Ada", "v1", "ada", "pickup", steak)
    assert %{lines: [_, %{"gift" => true, "unit_minor" => 0}]} = Orders.get(r, o1)

    # A retried checkout returns its order, though its gift is used up.
    assert {:ok, ^o1} = Orders.place(r, %{"soda" => 1}, "Ada", "v1", "ada", "pickup", steak)

    assert offer(r, "ada") == {{"entree", :half}, [{"steak", 1501}, {"pasta", 900}]}

    # A second tab still showing the free steak is not charged the half price.
    assert Orders.place(r, %{"soda" => 1}, "Ada", "v2x", "ada", "pickup", steak) ==
             {:error, :welcome_gift_changed}

    assert Orders.place(r, %{"soda" => 1}, "Ada", "v2y", "ada", "pickup", forged("tart")) ==
             {:error, :welcome_gift_changed}

    pasta = pick(r, "ada", "pasta")
    assert {:ok, _} = Orders.place(r, %{"soda" => 1}, "Ada", "v2", "ada", "pickup", pasta)
    assert offer(r, "ada") == {{"dessert", :free}, [{"tart", 0}]}
    tart = pick(r, "ada", "tart")
    assert {:ok, o3} = Orders.place(r, %{"soda" => 1}, "Ada", "v3", "ada", "pickup", tart)
    assert offer(r, "ada") == nil
    assert {:ok, ^o3} = Orders.place(r, %{"soda" => 1}, "Ada", "v3", "ada", "pickup", tart)

    assert Orders.place(r, %{"soda" => 1}, "Ada", "v4", "ada", "pickup", tart) ==
             {:error, :welcome_gift_changed}
  end

  test "guests and gift-only baskets get no gift", %{restaurant: r} do
    assert Orders.welcome(r, nil) == nil
    assert Orders.welcome(r, "guest:k") == nil

    assert Orders.place(r, %{"soda" => 1}, "Bo", "g1", nil, "pickup", forged("steak")) ==
             {:error, :welcome_gift_changed}

    assert Orders.place(r, %{}, "Ada", "g2", "ada", "pickup", pick(r, "ada", "steak")) ==
             {:error, :no_lines}

    assert Orders.welcome(%{r | menu_revision: 0}, "ada") == nil
  end

  test "the storefront offers the signed-in customer's gift and signs the pick", %{
    restaurant: r
  } do
    ada = Principal.new_id()

    set_env(:biz_kit_identity, :bindings, [
      %{issuer: "biz-kit-development", subject: "ada", principal: ada}
    ])

    token = Sessions.create(ada, %{issuer: "biz-kit-development", subject: "ada"})

    conn =
      Plug.Test.init_test_session(build_conn(), %{
        "restaurant_identity" => Sessions.reference(token)
      })

    {:ok, view, html} = live(conn, "/")
    assert html =~ "one of our best, on us"
    view |> element("#add-soda") |> render_click()
    assert view |> element("#gift-steak") |> render_click() =~ "(welcome gift)"
    render_submit(view, "place", %{"name" => "Ada"})

    assert [
             %{
               principal: ^ada,
               lines: [%{"item_id" => "soda"}, %{"item_id" => "steak", "gift" => true}]
             }
           ] =
             Orders.list(r)

    {:ok, _, guest} = live(build_conn(), "/")
    refute guest =~ "id=\"welcome\""
  end

  defp set_env(app, key, value) do
    previous = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case previous do
        {:ok, old} -> Application.put_env(app, key, old)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
