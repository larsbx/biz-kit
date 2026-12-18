defmodule RestaurantHost.Web.StorefrontLive do
  @moduledoc """
  The storefront: pick from the menu and pay cash at pickup or, where
  enabled, at the handoff for an arranged delivery. A signed-in customer's
  first visits offer a welcome gift to pick (`RestaurantCore.Welcome`). After placing, the page follows the order's
  state as the Log admits each kitchen step.
  """
  use Phoenix.LiveView

  alias CoopSubstrate.ULID
  alias RestaurantHost.{DeliveryCodes, Orders, Restaurant}
  alias RestaurantHost.Web.AuthController

  @status %{
    placed: "Received",
    accepted: "Accepted",
    preparing: "Being prepared",
    ready: "Ready for pickup",
    completed: "Picked up",
    cancelled: "Cancelled",
    dispatched: "Out for delivery"
  }

  @rungs %{
    "top_tier" => "Welcome! Your first visit comes with one of our best, on us.",
    "entree" => "Welcome back! Pick an entree at half price.",
    "dessert" => "Third visit: dessert is on us."
  }

  @impl true
  def mount(_params, session, socket) do
    r = Restaurant.current() |> Restaurant.published_menu()
    reference = session["restaurant_identity"]
    principal = AuthController.principal(reference)
    # Stock moves with every admitted order and receipt: keep sold-out marks
    # current while the page is open.
    if connected?(socket), do: Orders.subscribe()

    {:ok,
     assign(socket,
       page_title: "Order online",
       restaurant: r,
       delivery_available?: Restaurant.delivery_available?(r),
       menu: Orders.menu(r),
       identity_ref: reference,
       welcome: welcome(r, principal),
       gift: nil,
       signed_in?: match?({:ok, _}, principal),
       sign_in_available?: AuthController.enabled?(),
       basket: %{},
       priced: nil,
       name: "",
       fulfillment: "pickup",
       key: ULID.generate(),
       order: nil,
       error: nil
     )}
  end

  @impl true
  def handle_event("add", %{"id" => id}, socket), do: {:noreply, rebasket(socket, id, 1)}
  def handle_event("remove", %{"id" => id}, socket), do: {:noreply, rebasket(socket, id, -1)}

  def handle_event("gift", %{"id" => id}, socket) do
    choices = if w = socket.assigns.welcome, do: w.choices, else: []
    gift = Enum.find(choices, &(&1.id == id))
    {:noreply, socket |> assign(gift: gift) |> reprice()}
  end

  def handle_event("name", %{"name" => name} = params, socket) when is_binary(name),
    do:
      {:noreply,
       assign(socket, name: name, fulfillment: Map.get(params, "fulfillment", "pickup"))}

  def handle_event("place", %{"name" => name} = params, socket) when is_binary(name) do
    %{restaurant: r, basket: basket, key: key, identity_ref: reference} = socket.assigns

    fulfillment = Map.get(params, "fulfillment", "pickup")

    with {:ok, principal} <- checkout_principal(reference),
         {:ok, id} <-
           Orders.place(
             r,
             basket,
             String.trim(name),
             key,
             principal,
             fulfillment,
             socket.assigns.gift
           ) do
      {:noreply, assign(socket, order: Orders.get(r, id), error: nil)}
    else
      {:error, :stale_menu} ->
        latest = Restaurant.published_menu(r)

        {:noreply,
         assign(socket,
           restaurant: latest,
           menu: Orders.menu(latest),
           basket: %{},
           priced: nil,
           gift: nil,
           welcome: welcome(latest, AuthController.principal(reference)),
           error: "The menu changed. Please review it and add your items again."
         )}

      {:error, :out_of_stock} ->
        {:noreply,
         socket
         |> assign(
           menu: Orders.menu(r),
           welcome: welcome(r, AuthController.principal(reference)),
           error: message(:out_of_stock)
         )
         |> fit_basket()}

      {:error, :welcome_gift_changed} ->
        {:noreply,
         socket
         |> assign(
           gift: nil,
           welcome: welcome(r, AuthController.principal(reference)),
           error: message(:welcome_gift_changed)
         )
         |> reprice()}

      {:error, reason} ->
        {:noreply, assign(socket, error: message(reason))}
    end
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp checkout_principal(nil), do: {:ok, nil}

  defp checkout_principal(reference) do
    case AuthController.principal(reference) do
      {:ok, _} = principal -> principal
      {:error, _} -> {:error, :session_expired}
    end
  end

  @impl true
  def handle_info({:coop_ledger, _}, %{assigns: %{order: %{id: id}}} = socket),
    do: {:noreply, assign(socket, order: Orders.get(socket.assigns.restaurant, id))}

  def handle_info({:coop_ledger, _}, %{assigns: %{restaurant: r}} = socket),
    do: {:noreply, socket |> assign(menu: Orders.menu(r)) |> fit_basket()}

  def handle_info(_, socket), do: {:noreply, socket}

  # Drop what sold out from the basket and the gift, keeping what still sells.
  defp fit_basket(%{assigns: %{menu: menu, basket: basket, gift: gift}} = socket) do
    by_id = Map.new(menu, &{&1.id, &1})

    fitted =
      Map.new(basket, fn {id, q} ->
        {id, Enum.find(q..0//-1, 0, &Orders.offerable?(by_id[id] || %{sellable: 0}, &1))}
      end)
      |> Map.reject(fn {_, q} -> q == 0 end)

    gift = if gift && Orders.offerable?(by_id[gift.id] || %{sellable: 0}, 1), do: gift

    if fitted == basket and gift == socket.assigns.gift,
      do: socket,
      else: socket |> assign(basket: fitted, gift: gift) |> reprice()
  end

  defp rebasket(socket, id, delta) do
    item = Enum.find(socket.assigns.menu, &(&1.id == id))
    wanted = Map.get(socket.assigns.basket, id, 0) + delta

    if item && (delta < 0 or Orders.offerable?(item, wanted)),
      do: update_basket(socket, id, delta),
      else: socket
  end

  defp update_basket(socket, id, delta) do
    basket =
      socket.assigns.basket
      |> Map.update(id, max(delta, 0), &max(&1 + delta, 0))
      |> Map.reject(fn {_, q} -> q == 0 end)

    socket |> assign(basket: basket) |> reprice()
  end

  defp reprice(%{assigns: %{restaurant: r, basket: basket, gift: gift}} = socket) do
    priced =
      case Orders.price(r, basket, gift) do
        {:ok, priced} -> priced
        _ -> nil
      end

    assign(socket, priced: priced)
  end

  defp welcome(r, {:ok, principal}), do: Orders.welcome(r, principal)
  defp welcome(_, _), do: nil

  defp message(:session_expired), do: "Your session ended. Please sign in again."

  defp message(:delivery_sign_in_required),
    do: "Sign in to order delivery and keep access to your drop-off code."

  defp message(:invalid_fulfillment), do: "Delivery is unavailable. Please choose pickup."
  defp message(:no_lines), do: "Add something to your order first."

  defp message(:out_of_stock),
    do: "Something in your order just sold out. We've updated your order; please check it."

  defp message(:welcome_gift_changed),
    do: "Your welcome gift has changed. Please review it and place your order again."

  defp message(reason)
       when reason in [:welcome_gift_not_offered, :welcome_ladder_climbed, :one_welcome_gift],
       do: "That welcome gift is no longer available. Please place your order without it."

  defp message(:invalid_checkout_command), do: "Please give a name for pickup."
  defp message(_), do: "We could not place that order. Please try again."

  defp money(m), do: Money.to_string!(m)
  defp status(%{fulfillment: :delivery, state: :ready}), do: "Ready for courier"
  defp status(%{fulfillment: :delivery, state: :completed}), do: "Delivered"
  defp status(%{state: state}), do: Map.get(@status, state, to_string(state))

  @impl true
  def render(%{order: %{} = order} = assigns) do
    assigns = assign(assigns, status: status(order))

    ~H"""
    <h1>Thanks, {@order.pickup_name}</h1>
    <p>Order <code id="order-id">{@order.id}</code></p>
    <p id="order-status">{@status}</p>
    <p :if={@order.state != :cancelled}>
      Pay {money(Money.from_integer(@order.total, @restaurant.currency))} in cash {if @order.fulfillment ==
                                                                                        :delivery,
                                                                                      do:
                                                                                        "on delivery",
                                                                                      else:
                                                                                        "at pickup"}.
    </p>
    <p :if={@order.delivery_site && @order.state not in [:completed, :cancelled]}>
      Give the courier this code when you receive your order:
      <code id="dropoff-code">{DeliveryCodes.code(@restaurant, @order.id, "delivered")}</code>
    </p>
    <p><a href="/">Back to the menu</a></p>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, rungs: @rungs)

    ~H"""
    <h1>{if @delivery_available?, do: "Order online", else: "Order for pickup"}</h1>
    <nav :if={@sign_in_available?}>
      <a :if={!@signed_in?} href="/auth/login">Sign in</a>
      <a :if={@signed_in?} href="/account/orders">Your orders</a>
      <.form :if={@signed_in?} for={%{}} action="/auth/logout" method="post">
        <button type="submit">Sign out</button>
      </.form>
    </nav>
    <p :if={@menu == []}>Ordering is currently unavailable.</p>
    <section id="menu">
      <div :for={item <- @menu} class="row" id={"item-#{item.id}"}>
        <span>{item.name}</span>
        <span>{money(item.price)}</span>
        <span :if={item.sellable == 0} class="sold-out" id={"sold-out-#{item.id}"}>Sold out</span>
        <button
          phx-click="add"
          phx-value-id={item.id}
          id={"add-#{item.id}"}
          disabled={!Orders.offerable?(item, Map.get(@basket, item.id, 0) + 1)}
        >
          Add
        </button>
      </div>
    </section>

    <section :if={@welcome} id="welcome">
      <h2>{Map.fetch!(@rungs, elem(@welcome.rung, 0))}</h2>
      <p>Pick one to add to a paid order, or skip it. Skipping still counts this visit.</p>
      <div :for={choice <- @welcome.choices} class="row">
        <span>{choice.name}</span>
        <span>{money(choice.price)}</span>
        <button
          phx-click="gift"
          phx-value-id={if @gift && @gift.id == choice.id, do: "", else: choice.id}
          id={"gift-#{choice.id}"}
          aria-pressed={to_string(!!(@gift && @gift.id == choice.id))}
        >
          {if @gift && @gift.id == choice.id, do: "Chosen", else: "Choose"}
        </button>
      </div>
    </section>

    <section :if={@priced} id="basket">
      <h2>Your order</h2>
      <div :for={line <- @priced.lines} class="row">
        <span>{line.quantity} × {line.name}{if Map.get(line, :gift), do: " (welcome gift)"}</span>
        <span>{money(line.subtotal)}</span>
        <button :if={!Map.get(line, :gift)} phx-click="remove" phx-value-id={line.item_id}>
          Remove one
        </button>
      </div>
      <div class="row"><span>Tax</span><span>{money(@priced.tax)}</span></div>
      <div class="row"><strong>Total</strong><strong id="total">{money(@priced.total)}</strong></div>

      <form id="place" phx-change="name" phx-submit="place">
        <label>Name for order <input name="name" value={@name} maxlength="80" required /></label>
        <label :if={@delivery_available?}>
          Fulfillment
          <select name="fulfillment" id="fulfillment">
            <option value="pickup" selected={@fulfillment == "pickup"}>Pickup</option>
            <option value="delivery" selected={@fulfillment == "delivery"}>
              {if @restaurant.delivery_site,
                do: "Delivery to " <> @restaurant.delivery_site,
                else: "Arranged delivery"}
            </option>
          </select>
        </label>
        <p :if={@delivery_available? && @fulfillment == "delivery"}>
          Pay the courier in cash. The order confirmation includes your drop-off code.
        </p>
        <button type="submit">Place order, pay cash</button>
      </form>
    </section>

    <p :if={@error} id="error" role="alert">{@error}</p>
    """
  end
end
