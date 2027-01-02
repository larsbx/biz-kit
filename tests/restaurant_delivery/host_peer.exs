# Embedded only in the acceptance archive, after production assembly. This
# local-file coordinator is not a server API and never enters the live release.
defmodule RestaurantDeliveryAcceptance.HostPeer do
  import Bitwise, only: [band: 2]

  alias CoopSubstrate.{Canonical, Crypto, Log, ULID}
  alias CoopSubstrate.Harness.Ops
  alias CoopSubstrate.Protocol.Envelope
  alias RestaurantHost.{CatalogCommands, DeliveryCodes, Management, Orders, Restaurant}

  def main do
    try do
      Process.put(:acceptance_stage, "guard")
      root = System.fetch_env!("RESTAURANT_ACCEPTANCE_ROOT")
      work = System.fetch_env!("RESTAURANT_ACCEPTANCE_WORK")
      true = System.get_env("PROCUREMENT_DISPATCH_ACCEPTANCE") == "disposable-local-postgres"
      true = System.get_env("RELEASE_DISTRIBUTION") == "none"
      true = System.get_env("RELEASE_NAME") == "restaurant"
      true = File.cwd!() == root
      true = List.starts_with?(Path.split(List.to_string(:code.root_dir())), Path.split(root))
      false = :mix in Enum.map(Application.started_applications(), &elem(&1, 0))
      [] = Path.wildcard(Path.join(root, "lib/dispatch-*/ebin/Elixir.Dispatch.Application.beam"))
      {:ok, info} = File.lstat(work)
      true = info.type == :directory and band(info.mode, 0o077) == 0
      true = Regex.match?(~r/\Arestaurant_acceptance_[0-9a-f]{12}\z/, System.fetch_env!("EVENTSTORE_DATABASE"))
      true = System.fetch_env!("EVENTSTORE_HOST") == "127.0.0.1"

      case System.fetch_env!("RESTAURANT_ACCEPTANCE_ACTION") do
        "setup" -> setup(work)
        "operator" -> operator(work)
        "serve" -> serve(work)
      end
    rescue
      error ->
        # Keep seeds, handoff codes and credentials out of uploaded diagnostics.
        IO.puts("RESTAURANT_PEER_ERROR=" <> inspect(error.__struct__))
        IO.puts("RESTAURANT_PEER_STAGE=" <> Process.get(:acceptance_stage, "unknown"))
        System.halt(1)
    end
  end

  defp setup(work) do
    nil = GenServer.whereis(Log.server())
    {:ok, _} = Ops.gen_key("governance")
    {:ok, gov} = Ops.load_signer("governance")
    document = System.fetch_env!("RESTAURANT_CONFIG_FILE") |> File.read!() |> Jason.decode!()

    {:ok, event} =
      Envelope.new(%{
        event_id: ULID.generate(),
        chapter_id: document["chapter"],
        type: "RoleKeyDeclared",
        payload: %{"role" => "governance", "key_id" => gov.key_id, "pubkey" => {:bytes, gov.pubkey}},
        signers: [%{role: "governance", key_id: gov.key_id, pubkey: gov.pubkey}],
        timestamp_ms: System.system_time(:millisecond)
      })

    {:ok, signed} = Envelope.sign(event, gov.key_id, gov.seed)
    # A fresh release VM must not depend on atoms interned by another VM.
    # Exchange the protocol's strict canonical wire format, not an Erlang term.
    {:ok, bytes} = Canonical.encode(Envelope.full_record_term(signed))
    {:ok, term} = Canonical.decode(bytes)
    {:ok, ^signed} = Envelope.from_full_record_term(term)
    :ok = Envelope.verify(signed)
    write_private(Path.join(work, "bootstrap.cbor"), bytes)

    for name <- ~w(catalog stock dispatch) do
      {pubkey, seed} = Crypto.generate_keypair()
      encoded = if name == "dispatch", do: Base.encode64(seed), else: Base.encode16(seed)
      write_private(Path.join(work, name <> ".seed"), encoded)
      write_private(Path.join(work, name <> ".pub"), Base.url_encode64(pubkey, padding: false))
    end
  end

  defp operator(work) do
    nil = GenServer.whereis(Log.server())
    {:ok, gov} = Ops.load_signer("governance")
    input = Path.join(work, "operator.json") |> File.read!() |> Jason.decode!()
    url = System.fetch_env!("RESTAURANT_PUBLIC_BASE_URL")
    document = System.fetch_env!("RESTAURANT_CONFIG_FILE") |> File.read!() |> Jason.decode!()
    chapter = document["chapter"]
    merchant = document["merchant"]

    for id <- ~w(storefront board-1) do
      RestaurantHost.ReleaseTasks.grant([
        id, "--chapter", chapter, "--merchant", merchant, "--server", url, "--yes"
      ])
    end

    for {operation, name} <- [{"grant-catalog", "catalog"}, {"grant-stock", "stock"}] do
      {:ok, signer} = CatalogCommands.load_signer(Path.join(work, name <> ".seed"))

      {:ok, _} =
        Management.approve(url, chapter, operation, %{
          "merchant_id" => merchant,
          "device_id" => name,
          "key_id" => signer.key_id,
          "pubkey" => Base.url_encode64(signer.pubkey, padding: false)
        }, gov)
    end

    {:ok, _} =
      Management.approve(url, chapter, "grant-dispatch", %{
        "merchant_id" => merchant,
        "tenant_id" => input["tenant_id"],
        "key_id" => "acceptance-dispatch",
        "pubkey" => File.read!(Path.join(work, "dispatch.pub"))
      }, gov)

    {:ok, catalog} = CatalogCommands.load_signer(Path.join(work, "catalog.seed"))
    {:ok, stock} = CatalogCommands.load_signer(Path.join(work, "stock.seed"))

    for {id, minor, tags, version} <- [
          {"margherita", 1250, [], 0}, {"special", 3000, ["top_tier"], 1}
        ] do
      {:ok, _} = CatalogCommands.approve(url, chapter, %{
        "merchant_id" => merchant,
        "product" => %{
          "schema" => "bizkit.catalog.product.v1", "merchant" => merchant,
          "expected_version" => version, "id" => id, "sku" => String.upcase(id),
          "visibility" => "published", "prices" => [%{"currency" => "USD", "minor_units" => minor}],
          "variants" => [], "tax_context" => "prepared_food", "name" => String.capitalize(id), "tags" => tags
        }
      }, catalog)

      {:ok, _} = CatalogCommands.approve(url, chapter, %{
        "merchant_id" => merchant, "item_id" => id, "location" => "kitchen",
        "requirements" => [%{"item" => "ingredient", "unit" => "each", "per_unit" => 1}]
      }, stock)
    end

    {:ok, _} = CatalogCommands.approve(url, chapter, %{
      "merchant_id" => merchant, "source_ref" => "synthetic-delivery-note",
      "command" => %{
        "schema" => "bizkit.inventory.command.v1", "op" => "receive", "id" => "receive-ingredient",
        "expected_version" => 0, "merchant" => merchant, "item" => "ingredient",
        "unit" => "each", "location" => "kitchen", "quantity" => 2
      }
    }, stock)
  end

  defp serve(work) do
    # Mirror the production restaurant release's declared commerce-before-
    # ledger order. A cold catalog replay needs Localize.Locale.Loader alive.
    Process.put(:acceptance_stage, "start_commerce")
    {:ok, _} = Application.ensure_all_started(:commerce_core)
    Process.put(:acceptance_stage, "start_host")
    {:ok, _} = Application.ensure_all_started(:restaurant_host)

    if Log.head().global_seq == 0 do
      Process.put(:acceptance_stage, "decode_bootstrap")
      bytes = work |> Path.join("bootstrap.cbor") |> File.read!()
      {:ok, term} = Canonical.decode(bytes)
      {:ok, event} = Envelope.from_full_record_term(term)
      :ok = Envelope.verify(event)
      Process.put(:acceptance_stage, "append_bootstrap")
      {:ok, _} = Log.append(event)
    end

    Process.put(:acceptance_stage, "commands")
    loop(work)
  end

  defp loop(work) do
    request = Path.join(work, "request.json")

    case File.read(request) do
      {:ok, raw} ->
        :ok = File.rm(request)
        input = Jason.decode!(raw)
        Process.put(:acceptance_stage, "command:" <> input["action"])
        result = command(input)
        result = Map.merge(result, %{
          request_id: input["request_id"], host_pid: System.pid(), bundled_erts: true
        })
        response = Path.join(work, "response.json")
        write_private(response <> ".tmp", Jason.encode!(result))
        :ok = File.rename(response <> ".tmp", response)

      {:error, :enoent} ->
        Process.sleep(50)
    end

    loop(work)
  end

  defp command(%{"action" => "place"}) do
    r = Restaurant.current() |> Restaurant.published_menu()
    principal = "packaged-fixture-diner"
    gift = Enum.find(Orders.welcome(r, principal).choices, &(&1.id == "special"))
    {:ok, id} = Orders.place(r, %{"margherita" => 1}, "Synthetic diner", "packaged-cart", principal, "delivery", gift)
    snapshot(id)
  end

  defp command(%{"action" => "ready", "order_id" => id}) do
    r = Restaurant.current() |> Restaurant.published_menu()

    for {action, version} <- Enum.with_index([:accept, :start_preparing, :mark_ready]) do
      :ok = Orders.step(r, "board-1", id, action, version)
    end

    snapshot(id)
  end

  defp command(%{"action" => "cancel", "order_id" => id}) do
    r = Restaurant.current() |> Restaurant.published_menu()
    %{state: :ready, version: version} = Orders.get(r, id)
    :ok = Orders.step(r, "board-1", id, :cancel, version, "Cancelled before transport acceptance")
    snapshot(id)
  end

  defp command(%{"action" => "inspect", "order_id" => id}), do: snapshot(id)

  defp snapshot(id) do
    r = Restaurant.current() |> Restaurant.published_menu()
    order = Orders.get(r, id)
    stock = RestaurantCore.Stock.aggregate(Log.gate().restaurant.stock, r.chapter, r.merchant, "ingredient")
    {:ok, available} = InventoryCore.available(stock, r.merchant, "kitchen")
    :ok = Log.verify_chains()
    {:ok, events} = Log.read_all()
    steps = Enum.filter(events, &(&1.type == "RestaurantDeliveryStepV1"))
    cancellations =
      Enum.filter(events, &(&1.type == "RestaurantOrderStepV1" and &1.payload["action"] == "cancel"))

    %{
      order_id: id, state: order.state, delivery_phase: get_in(order, [:delivery, :phase]),
      menu_revision: order.menu_revision, total: order.total, lines: order.lines,
      stock: %{on_hand: stock.locations["kitchen"], available: available},
      head: %{global_seq: Log.head().global_seq, global_hash: Base.encode16(Log.head().global_hash, case: :lower)},
      steps: Enum.map(steps, &evidence/1),
      cancellations: Enum.map(cancellations, &evidence/1),
      verified_chains: true,
      pickup_code: DeliveryCodes.code(r, id, "picked_up"),
      dropoff_code: DeliveryCodes.code(r, id, "delivered")
    }
  end

  defp evidence(event) do
    %{chapter: event.chapter_id, payload: event.payload,
      signer_count: length(event.signers), signature_count: map_size(event.sigs),
      signer_key_id: hd(event.signers).key_id, signer_role: hd(event.signers).role}
  end

  defp write_private(path, bytes) do
    File.write!(path, bytes)
    File.chmod!(path, 0o600)
  end
end

RestaurantDeliveryAcceptance.HostPeer.main()
