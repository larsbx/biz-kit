# Mix prunes umbrella siblings which are outside Dispatch's dependency graph.
# The acceptance runner compiles these test-only applications in its staged tree.
for app <- ~w(restaurant_host phoenix_live_view lazy_html fine) do
  true = Code.prepend_path(Path.join([Mix.Project.build_path(), "lib", app, "ebin"]))
end

defmodule Dispatch.RestaurantHandoffAcceptanceTest do
  use CoopSubstrate.LogCase, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias BizKit.Identity.Principal
  alias CoopSubstrate.{Crypto, Log}
  alias Dispatch.Access.Actor
  alias Dispatch.Fleet.{Assignment, Load}
  alias Dispatch.{RestaurantAutomation, RestaurantDelivery}
  alias Dispatch.Support.{DeliveryPortal, Fixtures, PortalIdentity}
  alias RestaurantHost.{CatalogCommands, DeliveryCodes, Management, Orders, Restaurant, World}

  @endpoint RestaurantHost.Web.Endpoint
  @site "Fixture receiving dock"
  @moduletag :integration

  setup_all do
    {:ok, _} = Application.ensure_all_started(:restaurant_host)

    on_exit(fn ->
      CoopSubstrate.LogCase.truncate_store!()
      CoopSubstrate.LogCase.truncate_records!()
    end)

    :ok
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Dispatch.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Dispatch.Repo, {:shared, self()})
    :ok = PortalIdentity.setup()

    principal = Principal.new_id()
    set_env(:restaurant_host, :identity_provider, "restaurant-test")
    set_env(:biz_kit_identity, :allow_development_provider, true)

    set_env(:biz_kit_identity, :providers, %{
      "restaurant-test" => {BizKit.Identity.Providers.Development, subject: "diner"}
    })

    set_env(:biz_kit_identity, :bindings, [
      %{issuer: "biz-kit-development", subject: "diner", principal: principal}
    ])

    world = World.build(delivery_enabled: true, delivery_site: @site)
    carrier = Fixtures.carrier()
    tenant = carrier.id
    %{user: user, participant: courier} = Fixtures.person(tenant, carrier)
    courier_role = Fixtures.assignment(tenant, carrier, courier, "DRIVER")
    service = DeliveryPortal.service_role(tenant)
    {public_key, seed} = Crypto.generate_keypair()
    enroll_dispatch!(world, tenant, public_key)

    listener = start_listener(0)
    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)
    seed_file = Path.join(System.tmp_dir!(), "restaurant-dispatch-#{Ash.UUID.generate()}.seed")
    File.write!(seed_file, Base.encode64(seed))
    File.chmod!(seed_file, 0o600)
    on_exit(fn -> File.rm!(seed_file) end)

    route = %{
      "RESTAURANT_DISPATCH_AUTOMATED" => "true",
      "RESTAURANT_DISPATCH_URL" => "http://127.0.0.1:#{port}",
      "RESTAURANT_DISPATCH_CHAPTER" => world.chapter,
      "RESTAURANT_DISPATCH_MERCHANT" => world.restaurant.merchant,
      "RESTAURANT_DISPATCH_TENANT" => tenant,
      "RESTAURANT_DISPATCH_KEY_ID" => "dispatch",
      "RESTAURANT_DISPATCH_SEED_FILE" => seed_file,
      "RESTAURANT_DISPATCH_SERVICE_ROLE" => service.id,
      "RESTAURANT_DISPATCH_COURIER" => courier.id,
      "RESTAURANT_DISPATCH_SITE" => @site,
      "RESTAURANT_DISPATCH_PICKUP" => "Fixture kitchen",
      "RESTAURANT_DISPATCH_DROPOFF" => @site
    }

    previous = Map.new(route, fn {key, _} -> {key, System.get_env(key)} end)
    System.put_env(route)

    on_exit(fn ->
      Enum.each(previous, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)

    Map.merge(world, %{
      principal: principal,
      tenant: tenant,
      user: user,
      courier: courier,
      courier_role: courier_role,
      service: service,
      listener_port: port
    })
  end

  test "restaurant checkout reaches courier-confirmed delivery exactly once", c do
    complete_delivery(c)
  end

  test "catalog checkout holds paid and welcome-gift stock through courier delivery", c do
    catalog_stock!(c)
    complete_delivery(c, true)
    assert_stock(c, 0, 0)
  end

  test "a catalog basket short of gift stock refuses without a partial hold", c do
    catalog_stock!(c)
    restaurant = Restaurant.published_menu(c.restaurant)
    gift = Enum.find(Orders.welcome(restaurant, c.principal).choices, &(&1.id == "special"))
    head = Log.head()

    assert {:error, :out_of_stock} =
             Orders.place(
               restaurant,
               %{"margherita" => 2},
               "Fixture diner",
               "too-large",
               c.principal,
               "delivery",
               gift
             )

    assert Log.head() == head
    assert Orders.list(restaurant) == []
    assert_stock(c, 2, 2)
  end

  defp complete_delivery(c, catalog_stock? \\ false) do
    {storefront, board, order_id} = ready_order(c, catalog_stock?)
    dropoff_code = DeliveryCodes.code(c.restaurant, order_id, "delivered")
    worker = start_supervised!({RestaurantAutomation, :restaurant})
    reconcile(worker)
    assert [%Load{} = load] = Ash.read!(Load, tenant: c.tenant, authorize?: false)

    assert load.external_reference ==
             RestaurantDelivery.load_reference(c.chapter, c.restaurant.merchant, order_id)

    assert [%Assignment{status: :ACTIVE} = trip] =
             Ash.read!(Assignment, tenant: c.tenant, authorize?: false)

    assert {trip.load_id, trip.operator_participant_id} == {load.id, c.courier.id}
    assert %{delivery: %{phase: :accepted}} = Orders.get(c.restaurant, order_id)

    pickup_code = DeliveryCodes.code(c.restaurant, order_id, "picked_up")
    refute pickup_code == dropoff_code
    assert_eventually(fn -> render(board) =~ pickup_code end)

    page = DeliveryPortal.login(c.user, c.courier_role)
    assert page.resp_body =~ trip.id
    accepted_head = Log.head()
    refused = DeliveryPortal.receipt(page, trip, "delivered", dropoff_code)
    assert refused.status == 422
    assert Log.head() == accepted_head

    # A fresh worker must recover the same assignment from persisted state.
    assert :ok = stop_supervised({RestaurantAutomation, :restaurant})
    worker = start_supervised!({RestaurantAutomation, :restaurant})
    reconcile(worker)
    assert Log.head() == accepted_head

    picked_up = DeliveryPortal.receipt(refused, trip, "picked_up", pickup_code)
    assert picked_up.status == 200

    assert %{state: :dispatched, delivery: %{phase: :in_transit}} =
             Orders.get(c.restaurant, order_id)

    delivered = DeliveryPortal.receipt(picked_up, trip, "delivered", dropoff_code)
    assert delivered.status == 200
    assert %{state: :completed, delivery: %{phase: :delivered}} = Orders.get(c.restaurant, order_id)
    reconcile(worker)

    assert [%{id: id, status: :COMPLETED}] =
             Ash.read!(Assignment, tenant: c.tenant, authorize?: false)

    assert id == trip.id
    assert_eventually(fn -> render(element(storefront, "#order-status")) =~ "Delivered" end)

    completed_head = Log.head()
    assert DeliveryPortal.receipt(delivered, trip, "delivered", dropoff_code).status == 200
    assert Log.head() == completed_head

    assert {:ok, events} = Log.read_all()
    steps = Enum.filter(events, &(&1.type == "RestaurantDeliveryStepV1"))
    assert Enum.map(steps, & &1.payload["op"]) == ~w(accept picked_up delivered)

    assert Enum.all?(steps, fn step ->
             step.chapter_id == c.chapter and
               step.payload["order_id"] == order_id and
               step.payload["tenant_id"] == c.tenant and
               step.payload["load_id"] == load.id and step.payload["assignment_id"] == trip.id
           end)

    assert :ok = Log.verify_chains()
  end

  test "endpoint outages preserve queued work and permit one delivery after recovery", c do
    {storefront, _board, order_id} = ready_order(c)
    queued_head = Log.head()

    assert :ok = stop_supervised(:restaurant_acceptance_http)
    assert {:error, _} = RestaurantAutomation.poll("")
    assert Log.head() == queued_head
    assert Ash.read!(Load, tenant: c.tenant, authorize?: false) == []
    assert Ash.read!(Assignment, tenant: c.tenant, authorize?: false) == []
    assert %{state: :ready} = Orders.get(c.restaurant, order_id)

    start_listener(c.listener_port)
    worker = start_supervised!({RestaurantAutomation, :restaurant})
    reconcile(worker)

    assert [%Assignment{status: :ACTIVE} = trip] =
             Ash.read!(Assignment, tenant: c.tenant, authorize?: false)

    assert %{delivery: %{phase: :accepted}} = Orders.get(c.restaurant, order_id)
    page = DeliveryPortal.login(c.user, c.courier_role)
    pickup_code = DeliveryCodes.code(c.restaurant, order_id, "picked_up")
    accepted_head = Log.head()

    assert :ok = stop_supervised({RestaurantAutomation, :restaurant})
    assert :ok = stop_supervised(:restaurant_acceptance_http)
    refused = DeliveryPortal.receipt(page, trip, "picked_up", pickup_code)
    assert refused.status == 422
    assert Log.head() == accepted_head

    start_listener(c.listener_port)
    worker = start_supervised!({RestaurantAutomation, :restaurant})
    reconcile(worker)
    assert Log.head() == accepted_head

    picked_up = DeliveryPortal.receipt(refused, trip, "picked_up", pickup_code)
    assert picked_up.status == 200
    pickup_head = Log.head()
    assert DeliveryPortal.receipt(picked_up, trip, "picked_up", pickup_code).status == 200
    assert Log.head() == pickup_head

    dropoff_code = DeliveryCodes.code(c.restaurant, order_id, "delivered")
    delivered = DeliveryPortal.receipt(picked_up, trip, "delivered", dropoff_code)
    assert delivered.status == 200
    reconcile(worker)

    assert [%{id: assignment_id, status: :COMPLETED}] =
             Ash.read!(Assignment, tenant: c.tenant, authorize?: false)

    assert assignment_id == trip.id
    assert [%{id: load_id}] = Ash.read!(Load, tenant: c.tenant, authorize?: false)
    assert load_id == trip.load_id
    assert %{state: :completed, delivery: %{phase: :delivered}} = Orders.get(c.restaurant, order_id)
    assert_eventually(fn -> render(element(storefront, "#order-status")) =~ "Delivered" end)
    assert :ok = Log.verify_chains()
  end

  test "a delayed signed pickup after kitchen cancellation appends nothing", c do
    {storefront, board, order_id} = ready_order(c)
    {:ok, actor} = Actor.from_assignment(c.service)
    {:ok, source} = RestaurantDelivery.configuration()

    config =
      Map.merge(source, %{
        courier: c.courier.id,
        pickup: "Fixture kitchen",
        dropoff: @site,
        site: @site
      })

    assert {:ok, {load, %{status: :PLANNED} = planned}} =
             RestaurantAutomation.prepare(actor, config, order_id)

    order = Orders.get(c.restaurant, order_id)

    board
    |> form("#cancel-#{order_id}", %{
      order_id: order_id,
      version: to_string(order.version),
      reason: "Cancelled before transport acceptance"
    })
    |> render_submit()

    assert %{state: :cancelled, delivery: nil} = Orders.get(c.restaurant, order_id)
    cancelled_head = Log.head()
    code = DeliveryCodes.code(c.restaurant, order_id, "picked_up")
    digest = :crypto.hash(:sha256, code)
    {:ok, proof_id} = digest |> binary_part(0, 16) |> Ecto.UUID.load()

    command = %{
      "op" => "picked_up",
      "order_id" => order_id,
      "load_id" => load.id,
      "assignment_id" => planned.id,
      "command_id" => "picked_up-" <> proof_id,
      "expected_version" => 1,
      "proof_id" => proof_id,
      "proof_digest" => Base.encode16(digest, case: :lower)
    }

    assert {:error, {:restaurant_refused, 422, body}} =
             RestaurantDelivery.publish_automated(command, source)

    assert Jason.decode!(body) == %{"error" => "delivery_order_not_ready"}
    assert Log.head() == cancelled_head

    worker = start_supervised!({RestaurantAutomation, :restaurant})
    reconcile(worker)

    assert [%{id: assignment_id, status: :CANCELLED}] =
             Ash.read!(Assignment, tenant: c.tenant, authorize?: false)

    assert assignment_id == planned.id
    assert Log.head() == cancelled_head

    assert {:error, {:restaurant_refused, 422, _}} =
             RestaurantDelivery.publish_automated(command, source)

    assert Log.head() == cancelled_head
    assert_eventually(fn -> render(element(storefront, "#order-status")) =~ "Cancelled" end)
    assert :ok = Log.verify_chains()
  end

  defp ready_order(c, catalog_stock? \\ false) do
    pending = get(build_conn(), "/auth/login")
    uri = pending |> redirected_to() |> URI.parse()
    diner = get(recycle(pending), uri.path <> "?" <> uri.query)
    assert redirected_to(diner) == "/"

    {:ok, storefront, _} = live(recycle(diner), "/")
    storefront |> element("#add-margherita") |> render_click()

    if catalog_stock? do
      assert has_element?(storefront, "#gift-special")
      storefront |> element("#gift-special") |> render_click()
    end

    storefront
    |> form("#place", %{name: "Fixture diner", fulfillment: "delivery"})
    |> render_submit()

    assert [%{id: order_id, principal: principal, state: :placed, fulfillment: :delivery}] =
             Orders.list(c.restaurant)

    assert principal == c.principal

    if catalog_stock? do
      assert %{menu_revision: 2, total: 1325, lines: [paid, gift]} =
               Orders.get(c.restaurant, order_id)

      assert paid["item_id"] == "margherita"
      assert %{"item_id" => "special", "gift" => true, "unit_minor" => 0} = gift
      assert_stock(c, 2, 0)
    end
    dropoff_code = DeliveryCodes.code(c.restaurant, order_id, "delivered")
    assert render(element(storefront, "#dropoff-code")) =~ dropoff_code

    paired = get(build_conn(), "/board/pair/board-1/#{c.secret}")
    {:ok, board, _} = live(recycle(paired), "/board")

    for action <- ~w(accept start_preparing mark_ready) do
      board |> element("##{action}-#{order_id}") |> render_click()

      if catalog_stock? do
        if action == "accept", do: assert_stock(c, 2, 0), else: assert_stock(c, 0, 0)
      end
    end

    assert %{state: :ready, delivery: %{phase: :requested}} = Orders.get(c.restaurant, order_id)
    {storefront, board, order_id}
  end

  # Use the operator HTTP signing path, with separate catalog and stock keys.
  # The gift and paid line share one ingredient: a two-unit hold proves that
  # the free line participates in the same atomic basket reservation.
  defp catalog_stock!(c) do
    catalog = operator!(c, "grant-catalog", "catalog")
    stock = operator!(c, "grant-stock", "larder")
    url = "http://127.0.0.1:#{c.listener_port}"

    for {id, minor, tags, version} <- [
          {"margherita", 1250, [], 0},
          {"special", 3000, ["top_tier"], 1}
        ] do
      payload = %{
        "merchant_id" => c.restaurant.merchant,
        "product" => %{
          "schema" => "bizkit.catalog.product.v1",
          "merchant" => c.restaurant.merchant,
          "expected_version" => version,
          "id" => id,
          "sku" => String.upcase(id),
          "visibility" => "published",
          "prices" => [%{"currency" => "USD", "minor_units" => minor}],
          "variants" => [],
          "tax_context" => "prepared_food",
          "name" => String.capitalize(id),
          "tags" => tags
        }
      }

      assert {:ok, _} = CatalogCommands.approve(url, c.chapter, payload, catalog)
    end

    assert Restaurant.published_menu(c.restaurant).menu_revision == 2

    for item <- ~w(margherita special) do
      recipe = %{
        "merchant_id" => c.restaurant.merchant,
        "item_id" => item,
        "location" => "kitchen",
        "requirements" => [%{"item" => "ingredient", "unit" => "each", "per_unit" => 1}]
      }

      head = Log.head()
      assert {:error, {403, _}} = CatalogCommands.approve(url, c.chapter, recipe, catalog)
      assert Log.head() == head
      assert {:ok, _} = CatalogCommands.approve(url, c.chapter, recipe, stock)
    end

    receive = %{
      "merchant_id" => c.restaurant.merchant,
      "source_ref" => "synthetic-delivery-note",
      "command" => %{
        "schema" => "bizkit.inventory.command.v1",
        "op" => "receive",
        "id" => "receive-ingredient",
        "expected_version" => 0,
        "merchant" => c.restaurant.merchant,
        "item" => "ingredient",
        "unit" => "each",
        "location" => "kitchen",
        "quantity" => 2
      }
    }

    assert {:ok, _} = CatalogCommands.approve(url, c.chapter, receive, stock)
    assert_stock(c, 2, 2)
  end

  defp operator!(c, operation, device_id) do
    {_public_key, seed} = Crypto.generate_keypair()
    file = Path.join(System.tmp_dir!(), "operator-#{Ash.UUID.generate()}.seed")
    File.write!(file, Base.encode16(seed))
    File.chmod!(file, 0o600)
    on_exit(fn -> File.rm!(file) end)
    {:ok, signer} = CatalogCommands.load_signer(file)
    governance = Map.merge(c.governance.signer, %{seed: c.governance.seed})

    assert {:ok, _} =
             Management.approve(
               "http://127.0.0.1:#{c.listener_port}",
               c.chapter,
               operation,
               %{
                 "merchant_id" => c.restaurant.merchant,
                 "device_id" => device_id,
                 "key_id" => signer.key_id,
                 "pubkey" => Base.url_encode64(signer.pubkey, padding: false)
               },
               governance
             )

    signer
  end

  defp assert_stock(c, on_hand, available) do
    aggregate =
      RestaurantCore.Stock.aggregate(
        Log.gate().restaurant.stock,
        c.chapter,
        c.restaurant.merchant,
        "ingredient"
      )

    assert aggregate.locations["kitchen"] == on_hand
    assert InventoryCore.available(aggregate, c.restaurant.merchant, "kitchen") == {:ok, available}
  end

  defp start_listener(port) do
    specification =
      Supervisor.child_spec(
        {Bandit, plug: @endpoint, ip: {127, 0, 0, 1}, port: port},
        id: :restaurant_acceptance_http
      )

    start_supervised!(specification)
  end

  defp reconcile(worker) do
    send(worker, :poll)
    assert {:restaurant, ""} = :sys.get_state(worker)
  end

  defp enroll_dispatch!(world, tenant, public_key) do
    grant = %{
      "merchant_id" => world.restaurant.merchant,
      "tenant_id" => tenant,
      "key_id" => "dispatch",
      "pubkey" => Base.url_encode64(public_key, padding: false)
    }

    gov = world.governance

    assert {:ok, held} =
             Management.prepare(world.restaurant, "grant-dispatch", grant, gov.signer.key_id)

    signature = Crypto.sign(held.signing_bytes, gov.seed)
    assert {:ok, _} = Management.submit(world.restaurant, "grant-dispatch", held.id, signature)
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

  defp assert_eventually(predicate, remaining \\ 100)
  defp assert_eventually(predicate, 0), do: assert(predicate.())

  defp assert_eventually(predicate, remaining) do
    unless predicate.() do
      Process.sleep(20)
      assert_eventually(predicate, remaining - 1)
    end
  end
end
