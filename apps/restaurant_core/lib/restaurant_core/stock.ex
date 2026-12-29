defmodule RestaurantCore.Stock do
  @moduledoc """
  A restaurant's ingredient stock, held by the orders that need it. Pure: the
  single appender judges each signed event against this state, so the steps
  below are atomic per event and replay identically.

    * A **stock aggregate** per `{chapter, merchant, item}` is an
      `InventoryCore` aggregate of one unit. A device granted `stock` signs
      `receive` and `transfer` commands (`InventoryCore.Wire`); reserve,
      commit and release come only from orders.
    * A device granted `stock_adjust` (a separate action, so a device that
      books deliveries cannot write stock off) signs **adjustments**
      (`adjust/5`): waste, or a stocktake count correction, of an item the
      merchant keeps. An adjustment never touches a hold, so it can never
      take away stock that open orders hold.
    * A **recipe** says what one unit of a menu item uses: at one location,
      exact quantities of stock items, each in its aggregate's unit. A menu
      item without a recipe uses no tracked stock.
    * **Placing** an order reserves the whole basket in the same event, with
      `InventoryCore.Basket` over every stock item the lines use (gift lines
      included), under reservation id = order id. One item short refuses the
      order and holds nothing. The order id is the basket's idempotency key,
      so a retried placement holds nothing twice.
    * **Starting preparation** commits each hold whole (stock leaves the
      shelf); **cancelling** before that releases it. Cancelling after
      preparation started releases nothing: the ingredients are used.
    * A hold **expires** `hold_ms/0` after placement. Expiry is ledger time:
      every stock-touching event first expires the holds due at its signed
      timestamp, so the outcome is a function of the admitted history and
      survives restart. Reads expire at the instant they are asked for.

  No event here asserts that physical stock exists: `receive` records what the
  merchant's device reports.
  """

  alias InventoryCore.{Basket, Wire}

  @hold_ms 4 * 60 * 60 * 1000
  @device_ops [:receive, :transfer]
  @max_requirements 64

  @doc "How long an unprepared order holds its stock, in milliseconds."
  def hold_ms, do: @hold_ms

  def init, do: %{stocks: %{}, recipes: %{}, holds: %{}}

  @doc "Whether a merchant tracks stock: it has a recipe or a stock aggregate."
  def tracked?(stock, chapter, merchant) do
    Enum.any?(Map.keys(stock.recipes), &match?({^chapter, ^merchant, _}, &1)) or
      Enum.any?(Map.keys(stock.stocks), &match?({^chapter, ^merchant, _}, &1))
  end

  @doc "A merchant's stock aggregate for `item`, or nil."
  def aggregate(stock, chapter, merchant, item),
    do: Map.get(stock.stocks, {chapter, merchant, item})

  @doc """
  Replace (or, with no requirements, remove) the recipe of a menu item.
  Payload: `item_id`, `location` and `requirements`, a list of
  `%{"item" => id, "unit" => unit, "per_unit" => positive integer}`.
  """
  def put_recipe(stock, chapter, merchant, %{
        "item_id" => item_id,
        "location" => location,
        "requirements" => requirements
      }) do
    with true <- (id?(item_id) and id?(location)) or {:error, :invalid_stock_recipe},
         {:ok, reqs} <- requirements(requirements) do
      key = {chapter, merchant, item_id}

      recipes =
        if reqs == [],
          do: Map.delete(stock.recipes, key),
          else: Map.put(stock.recipes, key, %{location: location, requirements: reqs})

      {:ok, %{stock | recipes: recipes}}
    end
  end

  def put_recipe(_, _, _, _), do: {:error, :invalid_stock_recipe}

  @doc "Admit a device's stock command (`receive` or `transfer`) at `at_ms`."
  def command(stock, chapter, merchant, wire, at_ms) when is_map(wire) do
    scope = %{"merchant" => merchant, "item" => wire["item"], "unit" => wire["unit"]}

    with {:ok, cmd} <- Wire.decode(wire, scope),
         true <- cmd.op in @device_ops or {:error, :stock_command_not_allowed},
         {:ok, aggregate} <- open(stock, chapter, merchant, wire["item"], wire["unit"]),
         id = command_id("device", cmd.id),
         true <- not Map.has_key?(aggregate.seen, id) or {:error, :duplicate_stock_command},
         true <- cmd.expected_version == aggregate.version or {:error, :stale_stock_version},
         # The device signed against the version it read; expiring due holds
         # first advances it, so the command applies at the expired version.
         {:ok, aggregate} <- expire(aggregate, merchant, at_ms),
         {:ok, aggregate, :accepted} <-
           InventoryCore.apply(aggregate, merchant, %{
             cmd
             | id: id,
               expected_version: aggregate.version
           }) do
      {:ok, put_in(stock, [:stocks, {chapter, merchant, wire["item"]}], aggregate)}
    end
  end

  def command(_, _, _, _, _), do: {:error, :invalid_inventory_command}

  @doc """
  Admit a device's stock adjustment at `at_ms`: `"waste"` (a negative delta:
  stock thrown away) or `"count"` (a stocktake correction, either sign, not
  zero) of an item the merchant already keeps. Payload: `id`, `item`, `unit`,
  `location`, `delta`, `reason` and `expected_version`, exactly.

  Version-checked like `command/5` (due holds expire first and the adjustment
  lands at the expired version), in its own command-id namespace. It never
  touches a hold: a negative delta larger than what is available at the
  location (on hand less active holds) refuses `:adjustment_exceeds_available`.
  """
  def adjust(stock, chapter, merchant, wire, at_ms) do
    with {:ok, adj} <- decode_adjustment(wire),
         %{} = current <-
           Map.get(stock.stocks, {chapter, merchant, adj.item}) || {:error, :unknown_stock_item},
         true <- current.unit == adj.unit or {:error, :stock_unit_mismatch},
         adjust_id = command_id("adjust", adj.id),
         false <- Map.has_key?(current.seen, adjust_id) and {:error, :duplicate_stock_command},
         true <- adj.expected_version == current.version or {:error, :stale_stock_version},
         {:ok, expired} <- expire(current, merchant, at_ms) do
      case InventoryCore.apply(expired, merchant, %{
             id: adjust_id,
             expected_version: expired.version,
             op: :adjust,
             location: adj.location,
             delta: adj.delta,
             reason: adj.reason,
             approved: true
           }) do
        {:ok, adjusted, :accepted} ->
          {:ok, put_in(stock, [:stocks, {chapter, merchant, adj.item}], adjusted)}

        {:error, :insufficient_available} ->
          {:error, :adjustment_exceeds_available}

        {:error, _} = error ->
          error
      end
    end
  end

  @adjustment_keys Enum.sort(~w(id item unit location delta reason expected_version))
  @max_int 9_007_199_254_740_991

  defp decode_adjustment(%{} = w) do
    valid =
      Enum.sort(Map.keys(w)) == @adjustment_keys and
        Enum.all?(~w(id item unit location), &id?(w[&1])) and
        is_integer(w["expected_version"]) and w["expected_version"] in 0..@max_int and
        is_integer(w["delta"]) and w["delta"] != 0 and abs(w["delta"]) <= @max_int and
        case w["reason"] do
          "waste" -> w["delta"] < 0
          "count" -> true
          _ -> false
        end

    if valid,
      do:
        {:ok,
         %{
           id: w["id"],
           item: w["item"],
           unit: w["unit"],
           location: w["location"],
           delta: w["delta"],
           reason: w["reason"],
           expected_version: w["expected_version"]
         }},
      else: {:error, :invalid_stock_adjustment}
  end

  defp decode_adjustment(_), do: {:error, :invalid_stock_adjustment}

  @doc """
  Reserve every stock item an order's lines use, all or none. Lines are the
  signed checkout lines (`item_id`, `quantity`). An order whose lines have no
  recipe holds nothing and needs no timestamp.
  """
  def reserve(stock, chapter, merchant, order_id, lines, at_ms) do
    case demand(stock, chapter, merchant, lines) do
      {:ok, nil} ->
        {:ok, stock}

      {:ok, {location, reqs}} ->
        with true <- (is_integer(at_ms) and at_ms >= 0) or {:error, :missing_admission_time},
             true <-
               not held_before?(stock, chapter, merchant, order_id) or
                 {:error, :stock_already_held},
             {:ok, aggregates} <- aggregates(stock, chapter, merchant, reqs, at_ms),
             {:ok, plan} <-
               plan(aggregates, merchant, location, order_id, reqs, at_ms + @hold_ms),
             {:ok, held} <-
               apply_all(aggregates, merchant, order_commands(plan.commands, order_id)) do
          stocks =
            Enum.reduce(held, stock.stocks, fn {item, a}, acc ->
              Map.put(acc, {chapter, merchant, item}, a)
            end)

          hold = %{location: location, items: Enum.map(reqs, & &1.item)}

          {:ok,
           %{
             stock
             | stocks: stocks,
               holds: Map.put(stock.holds, {chapter, merchant, order_id}, hold)
           }}
        end

      error ->
        error
    end
  end

  @doc """
  Commit (`:commit`) or release (`:release`) an order's hold at `at_ms`. An
  order without a hold is unchanged. Committing an expired hold refuses;
  releasing one that is no longer active is a no-op.
  """
  def settle(stock, chapter, merchant, order_id, how, at_ms) when how in [:commit, :release] do
    case Map.get(stock.holds, {chapter, merchant, order_id}) do
      nil ->
        {:ok, stock}

      %{items: items} ->
        items
        |> Enum.reduce_while({:ok, stock.stocks}, fn item, {:ok, acc} ->
          key = {chapter, merchant, item}

          case settle_one(acc[key], merchant, order_id, how, at_ms) do
            {:ok, a} -> {:cont, {:ok, Map.put(acc, key, a)}}
            error -> {:halt, error}
          end
        end)
        |> case do
          {:ok, stocks} ->
            {:ok,
             %{
               stock
               | stocks: stocks,
                 holds: Map.delete(stock.holds, {chapter, merchant, order_id})
             }}

          error ->
            error
        end
    end
  end

  @doc """
  How many of a menu item can still be sold at `at_ms`, or `:unlimited` when
  its recipe tracks no stock (`InventoryCore.Menu.sellable/4`). An item whose
  stock cannot be read, or is kept in another unit than its recipe names
  (which a placement refuses, `:stock_unit_mismatch`), sells none.
  """
  def sellable(stock, chapter, merchant, item_id, at_ms) do
    case Map.get(stock.recipes, {chapter, merchant, item_id}) do
      nil ->
        :unlimited

      %{location: location, requirements: reqs} ->
        stocks =
          Map.new(reqs, fn %{item: item, unit: unit} ->
            case Map.get(stock.stocks, {chapter, merchant, item}) do
              %{unit: ^unit} = a -> {item, elem(expire(a, merchant, at_ms), 1)}
              _ -> {item, nil}
            end
          end)

        menu = Enum.map(reqs, &%{item: &1.item, quantity: &1.per_unit})

        case InventoryCore.Menu.sellable(menu, stocks, merchant, location) do
          {:ok, n} -> n
          _ -> 0
        end
    end
  end

  defp settle_one(aggregate, merchant, order_id, how, at_ms) do
    with {:ok, aggregate} <- expire(aggregate, merchant, at_ms) do
      case {how, aggregate.reservations[order_id]} do
        {:commit, %{status: :active, remaining: q}} ->
          step(aggregate, merchant, %{
            id: command_id("commit", order_id),
            op: :commit,
            reservation_id: order_id,
            quantity: q
          })

        {:commit, _} ->
          {:error, :stock_hold_expired}

        {:release, %{status: :active}} ->
          step(aggregate, merchant, %{
            id: command_id("release", order_id),
            op: :release,
            reservation_id: order_id
          })

        {:release, _} ->
          {:ok, aggregate}
      end
    end
  end

  # Command ids an aggregate has seen, one namespace per source, so a device's
  # chosen id can never be an order's reserve, commit or release id (nor the
  # other way round), whatever either id says. Hashed to stay within
  # InventoryCore's identifier bound.
  defp command_id(source, id),
    do: source <> ":" <> Base.url_encode64(:crypto.hash(:sha256, id), padding: false)

  defp order_commands(commands, order_id),
    do: Enum.map(commands, &put_in(&1, [:command, :id], command_id("order", order_id)))

  defp step(aggregate, merchant, command) do
    case InventoryCore.apply(
           aggregate,
           merchant,
           Map.put(command, :expected_version, aggregate.version)
         ) do
      {:ok, a, _} -> {:ok, a}
      error -> error
    end
  end

  # Ledger-time expiry, recorded only when a hold is due. A timestamp behind
  # the aggregate's watermark (devices' clocks interleave) expires nothing new.
  defp expire(aggregate, merchant, at_ms) do
    due =
      is_integer(at_ms) and at_ms > aggregate.expiry_watermark and
        Enum.any?(
          Map.values(aggregate.reservations),
          &(&1.status == :active and &1.expires_at_ms <= at_ms)
        )

    if due do
      step(aggregate, merchant, %{
        id: command_id("expire", Integer.to_string(at_ms)),
        op: :expire,
        at_ms: at_ms
      })
    else
      {:ok, aggregate}
    end
  end

  defp open(stock, chapter, merchant, item, unit) do
    case Map.get(stock.stocks, {chapter, merchant, item}) do
      nil -> InventoryCore.new(merchant, item, unit)
      %{unit: ^unit} = a -> {:ok, a}
      _ -> {:error, :stock_unit_mismatch}
    end
  end

  # The basket an order needs: requirements summed per stock item over its
  # lines, at the one location its recipes share.
  defp demand(stock, chapter, merchant, lines) do
    lines
    |> Enum.flat_map(fn line ->
      case Map.get(stock.recipes, {chapter, merchant, line["item_id"]}) do
        nil -> []
        recipe -> [{recipe, line["quantity"]}]
      end
    end)
    |> case do
      [] ->
        {:ok, nil}

      used ->
        case used |> Enum.map(fn {r, _} -> r.location end) |> Enum.uniq() do
          [location] -> total(used, location)
          _ -> {:error, :mixed_stock_locations}
        end
    end
  end

  defp total(used, location) do
    used
    |> Enum.flat_map(fn {r, n} ->
      Enum.map(r.requirements, &{&1.item, &1.unit, &1.per_unit * n})
    end)
    |> Enum.group_by(fn {item, _, _} -> item end)
    |> Enum.reduce_while({:ok, []}, fn {item, entries}, {:ok, acc} ->
      case entries |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
        [unit] ->
          q = entries |> Enum.map(&elem(&1, 2)) |> Enum.sum()
          {:cont, {:ok, [%{item: item, unit: unit, per_unit: q} | acc]}}

        _ ->
          {:halt, {:error, :stock_unit_mismatch}}
      end
    end)
    |> case do
      {:ok, reqs} -> {:ok, {location, Enum.sort_by(reqs, & &1.item)}}
      error -> error
    end
  end

  # An order id that ever held stock of this merchant, at any item (its
  # reservation stays in the aggregate after commit, release or expiry), holds
  # nothing again, whatever basket a retry names.
  defp held_before?(stock, chapter, merchant, order_id) do
    Enum.any?(stock.stocks, fn {{c, m, _item}, a} ->
      c == chapter and m == merchant and Map.has_key?(a.reservations, order_id)
    end)
  end

  defp aggregates(stock, chapter, merchant, reqs, at_ms) do
    Enum.reduce_while(reqs, {:ok, %{}}, fn %{item: item}, {:ok, acc} ->
      with %{} = a <- Map.get(stock.stocks, {chapter, merchant, item}),
           {:ok, a} <- expire(a, merchant, at_ms) do
        {:cont, {:ok, Map.put(acc, item, a)}}
      else
        nil -> {:halt, {:error, :out_of_stock}}
        error -> {:halt, error}
      end
    end)
  end

  defp plan(aggregates, merchant, location, order_id, reqs, expires) do
    case Basket.plan(aggregates, merchant, location, order_id, 1, reqs, expires) do
      {:ok, plan} -> {:ok, plan}
      {:error, {_item, :insufficient_available}} -> {:error, :out_of_stock}
      {:error, {_item, :stock_scope_mismatch}} -> {:error, :stock_unit_mismatch}
      {:error, {_item, :already_reserved}} -> {:error, :stock_already_held}
      {:error, {_item, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp apply_all(aggregates, merchant, commands) do
    Enum.reduce_while(commands, {:ok, aggregates}, fn %{item: item, command: cmd}, {:ok, acc} ->
      case InventoryCore.apply(acc[item], merchant, cmd) do
        {:ok, a, :accepted} -> {:cont, {:ok, Map.put(acc, item, a)}}
        {:ok, _, :duplicate} -> {:halt, {:error, :stock_already_held}}
        error -> {:halt, error}
      end
    end)
  end

  defp requirements(list) when is_list(list) and length(list) <= @max_requirements do
    list
    |> Enum.reduce_while({:ok, []}, fn
      %{"item" => item, "unit" => unit, "per_unit" => n} = r, {:ok, acc}
      when map_size(r) == 3 and is_integer(n) and n > 0 ->
        if id?(item) and id?(unit),
          do: {:cont, {:ok, [%{item: item, unit: unit, per_unit: n} | acc]}},
          else: {:halt, {:error, :invalid_stock_recipe}}

      _, _ ->
        {:halt, {:error, :invalid_stock_recipe}}
    end)
    |> case do
      {:ok, reqs} ->
        if length(Enum.uniq_by(reqs, & &1.item)) == length(reqs),
          do: {:ok, Enum.sort_by(reqs, & &1.item)},
          else: {:error, :invalid_stock_recipe}

      error ->
        error
    end
  end

  defp requirements(_), do: {:error, :invalid_stock_recipe}

  defp id?(v), do: is_binary(v) and byte_size(v) in 1..128
end
