defmodule RestaurantCore.Admission do
  @moduledoc """
  Which signed restaurant events exist and whether one may be appended. Pure,
  in the shape of `TaskCore.Admission`: the substrate registers the types, runs
  `check/2` inside its single appender and folds admitted events with `fold/2`,
  so concurrent submissions are judged one at a time against the advancing
  state (eight copies of one checkout place one order).

    * `RestaurantDeviceGrantedV1`, signed by a declared governance key, binds a
      device key to a merchant, an actor class and its allowed actions.
    * `RestaurantOrderPlacedV1`, signed by a device granted `checkout`, runs
      `OrderCore.Placement` over the kitchen workflow and starts the order. The
      device prices the order (`CommerceCore.Checkout`) before signing; the
      snapshot is recorded in integer minor units and checked for shape only.
    * `RestaurantOrderStepV1`, signed by a granted device, runs
      `RestaurantCore.Kitchen.apply/3`.
    * `RestaurantCatalogProductPutV1`, signed by a device granted `catalog`,
      replaces one product of the merchant's product-neutral catalog
      (`CommerceCore.CatalogAdmission`, the `bizkit.catalog.product.v1` wire)
      at its next revision. From a merchant's first catalog product on, the
      catalog is its menu (`menu/3`, `RestaurantCore.Menu.from_catalog/2`) and
      `RestaurantMenuPublishedV1` refuses for it. Menus published before still
      replay, and orders placed against them keep their revision.
    * `RestaurantStockRecipePutV1` and `RestaurantStockCommandV1`, signed by a
      device granted `stock`, set what one unit of a menu item uses and
      receive or move ingredient stock (`RestaurantCore.Stock`). From then on
      placing an order reserves its whole basket in the same event or refuses
      (`:out_of_stock`); starting preparation commits the hold and cancelling
      before that releases it.
    * `RestaurantStockAdjustedV1`, signed by a device granted `stock_adjust`
      (not `stock`), records waste or a stocktake correction of a kept item
      (`RestaurantCore.Stock.adjust/5`), never cutting into held stock.

  The trusted context is derived from the grant, never from the payload, and
  the outcome is exactly the reducers' outcome (`admit/3` serves both check and
  fold). `check/2` adds two fences the fold never applies. A new menu
  publication carries no discounts (the welcome ladder, `RestaurantCore.Welcome`,
  replaces them). On new grants: within a chapter no grant holds a declared role key, and a Dispatch key
  shares nothing with its device keys (see `check/2`). Every event is a
  business fact: none asserts payment or settlement.
  Money is Hawala's: nothing here computes, accepts or settles an amount.
  """

  alias OrderCore.Placement
  alias RestaurantCore.{Delivery, Kitchen, Menu, Stock, Welcome}

  @grant "RestaurantDeviceGrantedV1"
  @revoke "RestaurantDeviceRevokedV1"
  @menu "RestaurantMenuPublishedV1"
  @catalog "RestaurantCatalogProductPutV1"
  @placed "RestaurantOrderPlacedV1"
  @step "RestaurantOrderStepV1"
  @stock_command "RestaurantStockCommandV1"
  @recipe "RestaurantStockRecipePutV1"
  @stock_adjusted "RestaurantStockAdjustedV1"
  @device "restaurant_device"
  @dispatch "restaurant_dispatch"
  @dispatch_grant "RestaurantDispatchGrantedV1"
  @delivery_step "RestaurantDeliveryStepV1"

  @actors Map.new(~w(admin staff system)a, &{Atom.to_string(&1), &1})
  @actions Map.new(
             [:checkout, :catalog, :stock, :stock_adjust | Map.keys(Kitchen.workflow().actions)],
             &{Atom.to_string(&1), &1}
           )
  @channels Map.new(Placement.channels(), &{Atom.to_string(&1), &1})
  @fulfillments Map.new(Kitchen.workflow().fulfillments, &{Atom.to_string(&1), &1})
  @adjustments Map.new(~w(discount_total tax_total delivery_fee tip)a, &{Atom.to_string(&1), &1})

  def event_types do
    %{
      @dispatch_grant =>
        spec("governance", "restaurant_devices", ["merchant_id"], %{
          "merchant_id" => :string,
          "tenant_id" => :string,
          "key_id" => :string,
          "pubkey" => :pubkey
        }),
      @delivery_step =>
        spec(
          @dispatch,
          "restaurant_orders",
          ["merchant_id", "order_id"],
          %{
            "merchant_id" => :string,
            "order_id" => :string,
            "tenant_id" => :string,
            "load_id" => :string,
            "assignment_id" => :string,
            "command_id" => :string,
            "expected_version" => :int,
            "op" => :string
          },
          %{"proof_id" => :string, "proof_digest" => :string, "automated" => :bool}
        ),
      @grant =>
        spec("governance", "restaurant_devices", ["merchant_id"], %{
          "merchant_id" => :string,
          "device_id" => :string,
          "key_id" => :string,
          "pubkey" => :pubkey,
          "actor" => :string,
          "actions" => :any
        }),
      @revoke =>
        spec("governance", "restaurant_devices", ["merchant_id"], %{
          "merchant_id" => :string,
          "key_id" => :string
        }),
      @menu =>
        spec("governance", "restaurant_menu", ["merchant_id"], %{
          "merchant_id" => :string,
          "expected_revision" => :int,
          "currency" => :string,
          "items" => :any
        }),
      @catalog =>
        spec(@device, "restaurant_menu", ["merchant_id"], %{
          "merchant_id" => :string,
          "product" => :any
        }),
      @stock_command =>
        spec(@device, "restaurant_stock", ["merchant_id"], %{
          "merchant_id" => :string,
          "source_ref" => :string,
          "command" => :any
        }),
      @stock_adjusted =>
        spec(@device, "restaurant_stock", ["merchant_id"], %{
          "merchant_id" => :string,
          "source_ref" => :string,
          "adjustment" => :any
        }),
      @recipe =>
        spec(@device, "restaurant_stock", ["merchant_id"], %{
          "merchant_id" => :string,
          "item_id" => :string,
          "location" => :string,
          "requirements" => :any
        }),
      @placed =>
        spec(
          @device,
          "restaurant_orders",
          ["merchant_id", "order_id"],
          %{
            "merchant_id" => :string,
            "order_id" => :string,
            "cart_id" => :string,
            "principal_id" => :string,
            "channel" => :string,
            "idempotency_key" => :string,
            "fulfillment" => :string,
            "currency" => :string,
            "lines" => :any,
            "adjustments" => :any,
            "subtotal_minor" => :int,
            "total_minor" => :int
          },
          %{"delivery" => :any, "pickup_name" => :string, "menu_revision" => :int}
        ),
      @step =>
        spec(
          @device,
          "restaurant_orders",
          ["merchant_id", "order_id"],
          %{
            "merchant_id" => :string,
            "order_id" => :string,
            "command_id" => :string,
            "expected_version" => :int,
            "action" => :string
          },
          %{"reason" => :string, "staff_principal" => :string}
        )
    }
  end

  defp spec(role, prefix, stream, required, optional \\ %{}),
    do: %{
      required_roles: [role],
      disclosure_class: :edges,
      stream: {:payload_fields, prefix, stream},
      payload: %{required: required, optional: optional}
    }

  def init,
    do: %{
      grants: %{},
      merchants: %{},
      menus: %{},
      catalogs: %{},
      stock: Stock.init(),
      delivery: Delivery.init()
    }

  @doc """
  The merchant's current menu as `%{revision, currency, items}`, or nil: its
  catalog's published products once it has one, else its last signed menu.
  A catalog menu's revision continues the signed menu's, so a checkout
  holding a revision from before the switch is stale, not matched.
  """
  def menu(state, chapter, merchant) do
    key = {chapter, merchant}

    case Map.get(state, :catalogs, %{}) do
      %{^key => _} = catalogs ->
        legacy = get_in(state, [:menus, key])

        Menu.from_catalog(
          if(legacy, do: legacy.revision, else: 0) + commerce(:version, [catalogs, key]),
          commerce(:products, [catalogs, key])
        )

      _ ->
        get_in(state, [:menus, key])
    end
  end

  @doc """
  How many of a menu item can still be sold at `at_ms`, or `:unlimited` when it
  tracks no stock (`RestaurantCore.Stock.sellable/5`).
  """
  def sellable(state, chapter, merchant, item_id, at_ms),
    do: Stock.sellable(stock(state), chapter, merchant, item_id, at_ms)

  @doc "Whether a merchant tracks stock (`RestaurantCore.Stock.tracked?/3`)."
  def stock_tracked?(state, chapter, merchant),
    do: Stock.tracked?(stock(state), chapter, merchant)

  @doc "The order a checkout with this channel and idempotency key placed, or nil."
  def checkout_order(state, chapter, merchant, channel, key) do
    case lookup(@channels, channel) do
      {:ok, channel} -> get_in(state, [:merchants, {chapter, merchant}, :index, {channel, key}])
      :error -> nil
    end
  end

  @doc "The welcome rung `principal` is on at a merchant (`RestaurantCore.Welcome.rung/1`)."
  def welcome(state, chapter, merchant, principal) do
    if Welcome.eligible?(principal) do
      case get_in(state, [:merchants, {chapter, merchant}]) do
        nil -> Welcome.rung(0)
        merchant -> Welcome.rung(visits(merchant, principal))
      end
    end
  end

  def active_device?(state, chapter, merchant, signer) do
    case state.grants[{chapter, merchant, signer.key_id}] do
      %{actor: actor, pubkey: pubkey} = grant when actor != :dispatch ->
        pubkey == signer.pubkey and not Map.get(grant, :revoked, false)

      _ ->
        false
    end
  end

  @doc "The public key of the merchant's active device `key_id` when it is granted `action`, else nil."
  def granted_key(state, chapter, merchant, key_id, action) do
    case state.grants[{chapter, merchant, key_id}] do
      %{actor: actor, pubkey: pubkey, actions: actions} = grant when actor != :dispatch ->
        if action in actions and not Map.get(grant, :revoked, false), do: pubkey

      _ ->
        nil
    end
  end

  def dispatch_available?(state, chapter, merchant) do
    Enum.any?(state.grants, fn
      {{^chapter, ^merchant, _}, %{actor: :dispatch} = grant} ->
        not Map.get(grant, :revoked, false)

      _ ->
        false
    end)
  end

  def dispatch_key(state, chapter, merchant, tenant, key_id) do
    case state.grants[{chapter, merchant, key_id}] do
      %{actor: :dispatch, tenant: ^tenant, pubkey: pubkey} = grant ->
        if Map.get(grant, :revoked, false), do: :error, else: {:ok, pubkey}

      _ ->
        :error
    end
  end

  @doc "Opaque automation work from the same replayable order and handoff projection."
  def delivery_work(state, chapter, merchant, tenant, after_id) do
    orders = get_in(state, [:merchants, {chapter, merchant}, :orders]) || %{}

    orders
    |> Enum.filter(fn {id, order} ->
      id > after_id and Map.has_key?(order, :automated_delivery)
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Stream.flat_map(fn {id, order} ->
      site = order.automated_delivery.site
      handoff = Delivery.handoff(state.delivery, chapter, merchant, id)

      case {order.state, handoff} do
        {stage, nil} when stage in [:ready, :cancelled] ->
          phase = if stage == :ready, do: "requested", else: "cancelled"
          [%{order_id: id, site: site, phase: phase}]

        {_, %{dispatch_tenant: ^tenant, phase: phase} = h}
        when phase in [:accepted, :delivered] ->
          [
            %{
              order_id: id,
              site: site,
              phase: Atom.to_string(phase),
              load_id: h.transport_ref,
              assignment_id: h.dispatch_assignment
            }
          ]

        _ ->
          []
      end
    end)
    |> Enum.take(25)
  end

  @doc """
  `:ok` when the event may be appended to a gate holding `role_keys` and
  `restaurant`: `admit/3` admits it and, for a grant, the key fence holds.

  The fence keeps a chapter's keys apart (`key_conflicts/2`). No grant holds a
  declared role key, and a Dispatch key is never one of the chapter's device
  keys and serves one tenant. Within a merchant, a key is granted at most once,
  so a revoked seed is never granted there again. Revoked grants keep counting;
  a revoked role key does not. The converse, a role key on a granted key, is
  `role_key_conflicts/3`, for the host that declares role keys. `fold/2` does
  not apply the fence, so history admitted before it, or by an appender
  without it, replays unchanged. It fences new admissions only; reads never
  assume it.
  """
  def check(env, gate) do
    with {:ok, _} <- admit(env, gate.role_keys, gate.restaurant),
         :ok <- undiscounted(env),
         do: fence(key_conflicts(env, gate))
  end

  # Restaurants win customers with the welcome ladder, not menu discounts: a
  # new publication carries none. Menus signed before still replay.
  defp undiscounted(%{type: @menu, payload: %{"items" => items}}) do
    if Enum.all?(items, &(Map.get(&1, "discount_minor", 0) == 0)),
      do: :ok,
      else: {:error, :menu_discounts_retired}
  end

  defp undiscounted(_), do: :ok

  @key_rules [
    :device_dispatch_key_reuse,
    :device_role_key_reuse,
    :dispatch_role_key_reuse,
    :dispatch_cross_tenant_key_reuse,
    :merchant_key_reuse
  ]
  @key_rank Map.new(Enum.with_index(@key_rules))

  @doc "The key fence's rules, most decisive first."
  def key_rules, do: @key_rules

  @doc "The refusal a broken key rule causes."
  def refusal(:merchant_key_reuse), do: :restaurant_key_already_granted
  def refusal(rule) when rule in @key_rules, do: :key_not_separate

  @doc """
  The chapter's holdings of `pubkey`, sorted: every grant, revoked or not, as
  `{:grant, merchant, key_id}`, and every currently declared role key as
  `{:role, role, key_id}`.
  """
  def key_holdings(gate, chapter, {:bytes, pubkey}), do: key_holdings(gate, chapter, pubkey)

  def key_holdings(gate, chapter, pubkey) do
    grants =
      for {{^chapter, merchant, key_id}, %{pubkey: ^pubkey}} <- gate.restaurant.grants,
          do: {:grant, merchant, key_id}

    roles =
      for {{^chapter, role}, ids} <- gate.role_keys,
          {key_id, ^pubkey} <- ids,
          do: {:role, role, key_id}

    Enum.sort(grants ++ roles)
  end

  @doc """
  The key rules a new grant breaks in its chapter, each with the holding it
  breaks it against, most decisive first. `[]` for every other event.
  """
  def key_conflicts(%{type: type, chapter_id: ch, payload: %{"pubkey" => key} = p}, gate)
      when type in [@grant, @dispatch_grant],
      do: conflicts(gate, ch, claim(type, p), key)

  def key_conflicts(_, _), do: []

  @doc "The key rules a role key on `pubkey` breaks in `chapter`, each with its grant."
  def role_key_conflicts(gate, chapter, pubkey), do: conflicts(gate, chapter, :role, pubkey)

  defp conflicts(gate, ch, claim, key) do
    for held <- key_holdings(gate, ch, key), rule <- rules(claim, side(gate, ch, held)) do
      {rule, held}
    end
    |> Enum.sort_by(fn {rule, held} -> {@key_rank[rule], held} end)
  end

  defp claim(@grant, p), do: {:device, p["merchant_id"]}
  defp claim(@dispatch_grant, p), do: {:dispatch, p["merchant_id"], p["tenant_id"]}

  defp side(_gate, _ch, {:role, _, _}), do: :role

  defp side(gate, ch, {:grant, merchant, key_id}) do
    case gate.restaurant.grants[{ch, merchant, key_id}] do
      %{actor: :dispatch, tenant: tenant} -> {:dispatch, merchant, tenant}
      _ -> {:device, merchant}
    end
  end

  # One relation, symmetric: the rules two holdings of one key break.
  defp rules(:role, :role), do: []
  defp rules(:role, grant), do: [role_rule(grant)]
  defp rules(grant, :role), do: [role_rule(grant)]
  defp rules(a, b), do: Enum.reject([apart_rule(a, b), once_rule(a, b)], &is_nil/1)

  defp role_rule({:device, _}), do: :device_role_key_reuse
  defp role_rule({:dispatch, _, _}), do: :dispatch_role_key_reuse

  defp apart_rule({:device, _}, {:dispatch, _, _}), do: :device_dispatch_key_reuse
  defp apart_rule({:dispatch, _, _}, {:device, _}), do: :device_dispatch_key_reuse

  defp apart_rule({:dispatch, _, tenant}, {:dispatch, _, other}) when tenant != other,
    do: :dispatch_cross_tenant_key_reuse

  defp apart_rule(_, _), do: nil

  defp once_rule(a, b), do: if(merchant_id(a) == merchant_id(b), do: :merchant_key_reuse)

  defp merchant_id({:device, merchant}), do: merchant
  defp merchant_id({:dispatch, merchant, _tenant}), do: merchant

  defp fence([]), do: :ok
  defp fence([{rule, _} | _]), do: {:error, refusal(rule)}

  @doc "The restaurant state after an admitted event."
  def fold(env, gate) do
    {:ok, state} = admit(env, gate.role_keys, gate.restaurant)
    state
  end

  @doc "An order's lifecycle state, or nil."
  def state(state, chapter, merchant, order_id),
    do: get_in(state, [:merchants, {chapter, merchant}, :orders, order_id])

  @doc """
  A merchant's orders, oldest first by id: each order's lifecycle (`state`,
  `version`, the `actions` it can take now) joined with its signed snapshot.
  """
  def orders(state, chapter, merchant) do
    case get_in(state, [:merchants, {chapter, merchant}]) do
      nil ->
        []

      %{checkout: %{orders: placed}, orders: orders, index: index, details: details} ->
        index
        |> Enum.map(fn {key, id} ->
          order = Map.fetch!(orders, id)
          handoff = Delivery.handoff(state.delivery, chapter, merchant, id)

          placed
          |> Map.fetch!(key)
          |> Map.take([
            :principal,
            :channel,
            :fulfillment,
            :currency,
            :lines,
            :subtotal,
            :total,
            :adjustments
          ])
          |> Map.merge(%{
            id: id,
            state: order.state,
            version: order.version,
            actions: order_actions(order, handoff),
            delivery: public_handoff(order, handoff),
            delivery_site: get_in(order, [:automated_delivery, :site])
          })
          |> Map.merge(Map.fetch!(details, id))
        end)
        |> Enum.sort_by(& &1.id)
    end
  end

  defp order_actions(order, nil), do: Kitchen.available_actions(order)
  defp order_actions(order, _handoff), do: Kitchen.available_actions(order) -- [:cancel]

  defp public_handoff(%{fulfillment: :delivery, state: :ready}, nil),
    do: %{phase: :requested, version: 0}

  defp public_handoff(_, nil), do: nil
  defp public_handoff(_, handoff), do: Map.take(handoff, [:phase, :version])

  @spec admit(map(), map(), map()) :: {:ok, map()} | {:error, term()}
  def admit(%{signers: [_]} = env, keys, state), do: admit_one(env, keys, state)
  def admit(_, _, _), do: {:error, :restaurant_signer_cardinality}

  defp admit_one(%{type: @grant, chapter_id: ch, signers: [signer], payload: p}, keys, state) do
    id = {ch, p["merchant_id"], p["key_id"]}

    with :ok <- governance(ch, signer, keys),
         {:ok, grant} <- decode_grant(p),
         :ok <-
           if(Map.has_key?(state.grants, id),
             do: {:error, :restaurant_key_already_granted},
             else: :ok
           ) do
      {:ok, put_in(state, [:grants, id], grant)}
    end
  end

  defp admit_one(
         %{type: @dispatch_grant, chapter_id: ch, signers: [signer], payload: p},
         keys,
         state
       ) do
    id = {ch, p["merchant_id"], p["key_id"]}

    with :ok <- governance(ch, signer, keys),
         true <- Delivery.uuid?(p["tenant_id"]) or {:error, :invalid_dispatch_tenant},
         false <- Map.has_key?(state.grants, id),
         {:bytes, <<_::256>> = pubkey} <- p["pubkey"] do
      grant = %{actor: :dispatch, tenant: p["tenant_id"], pubkey: pubkey}
      {:ok, put_in(state, [:grants, id], grant)}
    else
      {:error, _} = error -> error
      true -> {:error, :restaurant_key_already_granted}
      _ -> {:error, :invalid_dispatch_grant}
    end
  end

  defp admit_one(
         %{type: @delivery_step, chapter_id: ch, signers: [signer], payload: p},
         _keys,
         state
       ) do
    merchant = p["merchant_id"]
    order_id = p["order_id"]
    id = {ch, merchant, signer.key_id}

    with %{actor: :dispatch, tenant: tenant, pubkey: pubkey} = grant <- state.grants[id],
         true <- tenant == p["tenant_id"] and pubkey == signer.pubkey,
         false <- Map.get(grant, :revoked, false),
         order = state(state, ch, merchant, order_id),
         {:ok, delivery, order} <- Delivery.apply(state.delivery, ch, merchant, order, p) do
      {:ok,
       state
       |> Map.put(:delivery, delivery)
       |> put_in([:merchants, {ch, merchant}, :orders, order_id], order)}
    else
      {:error, _} = error -> error
      _ -> {:error, :forbidden}
    end
  end

  defp admit_one(%{type: @revoke, chapter_id: ch, signers: [signer], payload: p}, keys, state) do
    id = {ch, p["merchant_id"], p["key_id"]}

    with :ok <- governance(ch, signer, keys),
         %{} = grant <- state.grants[id],
         false <- Map.get(grant, :revoked, false) do
      {:ok, put_in(state, [:grants, id], Map.put(grant, :revoked, true))}
    else
      {:error, _} = error -> error
      _ -> {:error, :restaurant_device_not_active}
    end
  end

  defp admit_one(%{type: @menu, chapter_id: ch, signers: [signer], payload: p}, keys, state) do
    merchant = p["merchant_id"]
    current = get_in(state, [:menus, {ch, merchant}])
    revision = if current, do: current.revision, else: 0

    with :ok <- governance(ch, signer, keys),
         :ok <- if(catalog?(state, ch, merchant), do: {:error, :menu_moved_to_catalog}, else: :ok),
         true <- p["expected_revision"] == revision or {:error, :stale_menu},
         true <- Menu.valid?(p["currency"], p["items"]) or {:error, :invalid_restaurant_menu} do
      publication = %{revision: revision + 1, currency: p["currency"], items: p["items"]}
      {:ok, put_in(state, [:menus, {ch, merchant}], publication)}
    end
  end

  defp admit_one(%{type: @placed, chapter_id: ch, payload: p} = env, _keys, state) do
    with {:ok, _grant} <- device(env, state, :checkout),
         {:ok, cmd, cart, snapshot} <- decode_checkout(p),
         true <- name?(Map.get(p, "pickup_name")) or {:error, :invalid_checkout_command},
         {:ok, merchant} <- merchant(state, ch, p["merchant_id"]),
         :ok <-
           if(Map.has_key?(merchant.orders, p["order_id"]),
             do: {:error, :order_exists},
             else: :ok
           ),
         projection = %{
           merchant.checkout
           | carts: Map.put_new(merchant.checkout.carts, cmd.cart_id, cart)
         },
         trusted = %{
           granted: true,
           operation: :checkout,
           principal: p["principal_id"],
           merchant: p["merchant_id"],
           cart_id: cmd.cart_id
         },
         {:ok, checkout} <-
           placed(
             Placement.apply(projection, trusted, cmd, fn cart, command ->
               with :ok <- checkout_menu(menu(state, ch, p["merchant_id"]), p, merchant),
                    do: snapshot.(cart, command)
             end),
             merchant,
             cmd
           ),
         {:ok, order} <- Kitchen.new(p["merchant_id"], p["order_id"], cmd.fulfillment),
         {:ok, order} <- Delivery.bind_checkout(order, p["delivery"]),
         {:ok, stock} <-
           Stock.reserve(
             stock(state),
             ch,
             p["merchant_id"],
             p["order_id"],
             p["lines"],
             Map.get(env, :timestamp_ms)
           ) do
      state = Map.put(state, :stock, stock)

      {:ok,
       put_in(state, [:merchants, {ch, p["merchant_id"]}], %{
         checkout: checkout,
         orders: Map.put(merchant.orders, p["order_id"], order),
         details:
           Map.put(merchant.details, p["order_id"], %{
             pickup_name: p["pickup_name"],
             menu_revision: Map.get(p, "menu_revision", 0)
           }),
         index: Map.put(merchant.index, {cmd.channel, cmd.idempotency_key}, p["order_id"])
       })}
    end
  end

  defp admit_one(%{type: @step, chapter_id: ch, payload: p} = env, _keys, state) do
    with {:ok, grant} <- device(env, state, nil),
         :ok <- cancellation_allowed(state.delivery, ch, p) do
      trusted = %{
        merchant: p["merchant_id"],
        order_id: p["order_id"],
        principal: grant.device_id,
        actor: grant.actor,
        granted: true,
        allowed_actions: grant.actions
      }

      cmd = %{
        id: p["command_id"],
        expected_version: p["expected_version"],
        action: Map.get(@actions, p["action"]),
        reason: p["reason"]
      }

      case Kitchen.apply(state(state, ch, p["merchant_id"], p["order_id"]), trusted, cmd) do
        {:ok, order, :accepted} ->
          with {:ok, stock} <-
                 settle(stock(state), ch, p, order.state, Map.get(env, :timestamp_ms)) do
            {:ok,
             state
             |> Map.put(:stock, stock)
             |> put_in([:merchants, {ch, p["merchant_id"]}, :orders, p["order_id"]], order)}
          end

        {:ok, _, :duplicate} ->
          {:error, {:duplicate_command, p["command_id"]}}

        error ->
          error
      end
    end
  end

  defp admit_one(%{type: @catalog, chapter_id: ch, payload: p} = env, _keys, state) do
    key = {ch, p["merchant_id"]}

    with {:ok, _grant} <- device(env, state, :catalog),
         {:ok, catalogs} <-
           commerce(:put, [Map.get(state, :catalogs, %{}), key, p["merchant_id"], p["product"]]),
         true <-
           Menu.catalog?(commerce(:products, [catalogs, key])) or
             {:error, :invalid_restaurant_menu} do
      {:ok, Map.put(state, :catalogs, catalogs)}
    end
  end

  defp admit_one(%{type: @stock_command, chapter_id: ch, payload: p} = env, _keys, state) do
    with {:ok, _grant} <- device(env, state, :stock),
         true <- ref?(p["source_ref"]) or {:error, :missing_stock_evidence},
         {:ok, stock} <-
           Stock.command(
             stock(state),
             ch,
             p["merchant_id"],
             p["command"],
             Map.get(env, :timestamp_ms)
           ),
         do: {:ok, Map.put(state, :stock, stock)}
  end

  defp admit_one(%{type: @stock_adjusted, chapter_id: ch, payload: p} = env, _keys, state) do
    with {:ok, _grant} <- device(env, state, :stock_adjust),
         true <- ref?(p["source_ref"]) or {:error, :missing_stock_evidence},
         {:ok, stock} <-
           Stock.adjust(
             stock(state),
             ch,
             p["merchant_id"],
             p["adjustment"],
             Map.get(env, :timestamp_ms)
           ),
         do: {:ok, Map.put(state, :stock, stock)}
  end

  defp admit_one(%{type: @recipe, chapter_id: ch, payload: p} = env, _keys, state) do
    with {:ok, _grant} <- device(env, state, :stock),
         {:ok, stock} <- Stock.put_recipe(stock(state), ch, p["merchant_id"], p),
         do: {:ok, Map.put(state, :stock, stock)}
  end

  defp admit_one(_, _, _), do: {:error, :unknown_restaurant_event}

  # States folded before stock existed have no :stock key.
  defp stock(state), do: Map.get(state, :stock) || Stock.init()

  defp settle(stock, ch, p, :preparing, at_ms),
    do: Stock.settle(stock, ch, p["merchant_id"], p["order_id"], :commit, at_ms)

  defp settle(stock, ch, p, :cancelled, at_ms),
    do: Stock.settle(stock, ch, p["merchant_id"], p["order_id"], :release, at_ms)

  defp settle(stock, _, _, _, _), do: {:ok, stock}

  defp ref?(v), do: is_binary(v) and byte_size(v) in 1..256 and String.trim(v) != ""

  defp catalog?(state, ch, merchant),
    do: Map.has_key?(Map.get(state, :catalogs, %{}), {ch, merchant})

  # `restaurant_core` cannot depend on `commerce_core` (whose tests depend on
  # this app). Hosts that admit catalog events include CommerceCore in their
  # release: an absent kernel is an explicit refusal, and a historical catalog
  # event fails replay closed, never a bypass.
  defp commerce(fun, args) do
    case Code.ensure_loaded(CommerceCore.CatalogAdmission) do
      {:module, module} -> apply(module, fun, args)
      _ -> {:error, :commerce_kernel_unavailable}
    end
  end

  defp cancellation_allowed(delivery, chapter, %{"action" => "cancel"} = p) do
    if Delivery.handoff(delivery, chapter, p["merchant_id"], p["order_id"]),
      do: {:error, :dispatch_custody_reconciliation_required},
      else: :ok
  end

  defp cancellation_allowed(_, _, _), do: :ok

  defp governance(ch, signer, keys) do
    if Map.get(keys[{ch, "governance"}] || %{}, signer.key_id) == signer.pubkey,
      do: :ok,
      else: {:error, :restaurant_governance_not_declared}
  end

  # A device acts only for the merchant it was granted, with its granted key.
  defp device(%{chapter_id: ch, signers: [signer], payload: p}, state, action) do
    merchant = p["merchant_id"]

    with true <- active_device?(state, ch, merchant, signer),
         grant = state.grants[{ch, merchant, signer.key_id}],
         true <- is_nil(action) or action in grant.actions do
      {:ok, grant}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp checkout_menu(nil, payload, _merchant) do
    cond do
      Map.get(payload, "menu_revision", 0) != 0 -> {:error, :stale_menu}
      Enum.any?(payload["lines"], &Welcome.gift?/1) -> {:error, :welcome_gift_not_offered}
      true -> :ok
    end
  end

  defp checkout_menu(menu, payload, merchant) do
    {gifts, paid} = Enum.split_with(payload["lines"], &Welcome.gift?/1)
    principal = payload["principal_id"]

    with true <- payload["menu_revision"] == menu.revision or {:error, :stale_menu},
         true <- payload["currency"] == menu.currency or {:error, :menu_currency_mismatch},
         items = Map.new(menu.items, &{&1["id"], &1}),
         :ok <- Welcome.check(gifts ++ paid, items, principal, visits(merchant, principal)),
         true <-
           Enum.all?(paid, fn line ->
             case items[line["item_id"]] do
               nil ->
                 false

               item ->
                 line["name"] == item["name"] and line["unit_minor"] == item["price_minor"] and
                   line["discount_minor"] == Map.get(item, "discount_minor", 0) * line["quantity"]
             end
           end) or {:error, :menu_line_mismatch} do
      :ok
    end
  end

  # A visit is a placed order of the principal's that was not cancelled.
  defp visits(%{checkout: %{orders: placed}, orders: orders, index: index}, principal) do
    Enum.count(index, fn {key, id} ->
      placed[key].principal == principal and orders[id].state != :cancelled
    end)
  end

  defp merchant(state, ch, m) do
    case get_in(state, [:merchants, {ch, m}]) do
      nil ->
        with {:ok, checkout} <- Placement.new(Kitchen.workflow(), m, %{}),
             do: {:ok, %{checkout: checkout, orders: %{}, index: %{}, details: %{}}}

      merchant ->
        {:ok, merchant}
    end
  end

  defp placed({:ok, checkout, _order, :accepted}, _merchant, _cmd), do: {:ok, checkout}

  defp placed({:ok, _, _, :duplicate}, merchant, cmd),
    do: {:error, {:duplicate_checkout, merchant.index[{cmd.channel, cmd.idempotency_key}]}}

  defp placed(error, _, _), do: error

  defp decode_grant(%{"device_id" => device, "pubkey" => {:bytes, pubkey}} = p) do
    with {:ok, actor} <- lookup(@actors, p["actor"]),
         {:ok, actions} <- decode_actions(p["actions"]) do
      {:ok, %{device_id: device, pubkey: pubkey, actor: actor, actions: actions}}
    else
      _ -> {:error, :invalid_restaurant_grant}
    end
  end

  defp decode_grant(_), do: {:error, :invalid_restaurant_grant}

  defp decode_actions(names) when is_list(names) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, acc} ->
      case lookup(@actions, name) do
        {:ok, action} -> {:cont, {:ok, acc ++ [action]}}
        error -> {:halt, error}
      end
    end)
  end

  defp decode_actions(_), do: :error

  defp decode_checkout(p) do
    with {:ok, channel} <- lookup(@channels, p["channel"]),
         {:ok, fulfillment} <- lookup(@fulfillments, p["fulfillment"]),
         true <- currency?(p["currency"]),
         true <- lines?(p["lines"]),
         {:ok, adjustments} <- adjustments(p["adjustments"]),
         true <- Enum.all?([p["subtotal_minor"], p["total_minor"]], &minor?/1) do
      cmd =
        %{
          cart_id: p["cart_id"],
          channel: channel,
          idempotency_key: p["idempotency_key"],
          fulfillment: fulfillment,
          adjustments: adjustments
        }
        |> then(
          &if(Map.has_key?(p, "delivery"), do: Map.put(&1, :delivery, p["delivery"]), else: &1)
        )

      cart = %{
        principal: p["principal_id"],
        status: :active,
        currency: p["currency"],
        lines: p["lines"]
      }

      snapshot = fn _cart, _cmd ->
        {:ok,
         %{
           lines: p["lines"],
           subtotal: p["subtotal_minor"],
           total: p["total_minor"],
           adjustments: adjustments
         }}
      end

      {:ok, cmd, cart, snapshot}
    else
      _ -> {:error, :invalid_checkout_command}
    end
  end

  defp name?(nil), do: true
  defp name?(name), do: is_binary(name) and String.length(String.trim(name)) in 1..80

  defp currency?(code), do: is_binary(code) and Regex.match?(~r/\A[A-Z]{3}\z/, code)
  defp minor?(n), do: is_integer(n) and n >= 0

  defp lines?(lines) when is_list(lines),
    do:
      Enum.all?(
        lines,
        &match?(
          %{"unit_minor" => u, "quantity" => q, "discount_minor" => d}
          when is_integer(u) and is_integer(q) and q > 0 and is_integer(d),
          &1
        )
      )

  defp lines?(_), do: false

  defp adjustments(%{} = a) do
    if Enum.sort(Map.keys(a)) == Enum.sort(Map.keys(@adjustments)) and
         Enum.all?(Map.values(a), &minor?/1),
       do: {:ok, Map.new(a, fn {k, v} -> {@adjustments[k], v} end)},
       else: :error
  end

  defp adjustments(_), do: :error

  defp lookup(table, key) when is_binary(key), do: Map.fetch(table, key)
  defp lookup(_, _), do: :error
end
