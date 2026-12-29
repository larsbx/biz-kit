defmodule RestaurantHost.CatalogOperatorTest do
  @moduledoc """
  `mix restaurant.catalog` against the host over real HTTP: governance grants
  the operator's catalog device (`grant-catalog`), and the device, with its
  seed on the operator's machine, prepares and signs exactly the product it
  read. Nothing else can prepare or sign for it.
  """
  use ExUnit.Case, async: false

  alias CoopSubstrate.{Crypto, Log}
  alias CoopSubstrate.Governance.Read
  alias CoopSubstrate.Harness.Ops
  alias RestaurantHost.{CatalogCommands, Management, Restaurant, World}

  @port 4075
  @url "http://127.0.0.1:#{@port}"

  setup do
    dir = Path.join(System.tmp_dir!(), "rh-catalog-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    previous = System.get_env("HARNESS_KEYS_DIR")
    System.put_env("HARNESS_KEYS_DIR", dir)

    on_exit(fn ->
      File.rm_rf!(dir)

      if previous,
        do: System.put_env("HARNESS_KEYS_DIR", previous),
        else: System.delete_env("HARNESS_KEYS_DIR")
    end)

    {:ok, _} = Ops.gen_key("governance")
    {:ok, gov} = Ops.load_signer("governance")

    start_supervised!(
      {Bandit, plug: RestaurantHost.Web.Endpoint, ip: {127, 0, 0, 1}, port: @port}
    )

    seed_file = Path.join(dir, "catalog.seed")
    {_pubkey, seed} = Crypto.generate_keypair()
    File.write!(seed_file, Base.encode16(seed))
    {:ok, device} = CatalogCommands.load_signer(seed_file)

    world = World.build(grant: false, governance: gov)
    {:ok, Map.merge(world, %{gov: gov, device: device, seed_file: seed_file})}
  end

  defp product(version, id, minor) do
    %{
      "merchant_id" => "shop",
      "product" => %{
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
      }
    }
  end

  defp grant!(r, gov, device) do
    Management.approve(
      @url,
      r.chapter,
      "grant-catalog",
      %{
        "merchant_id" => r.merchant,
        "device_id" => "catalog",
        "key_id" => device.key_id,
        "pubkey" => Base.url_encode64(device.pubkey, padding: false)
      },
      gov
    )
  end

  test "a granted catalog device puts products the storefront then serves", %{
    restaurant: r,
    gov: gov,
    device: device
  } do
    head = Log.head()

    assert {:error, {403, _}} =
             CatalogCommands.approve(@url, r.chapter, product(0, "steak", 3000), device)

    assert Log.head() == head
    assert {:ok, %{"event_id" => _}} = grant!(r, gov, device)

    assert {:ok, %{"event_id" => _}} =
             CatalogCommands.approve(@url, r.chapter, product(0, "steak", 3000), device)

    assert {:error, {422, raw}} =
             CatalogCommands.approve(@url, r.chapter, product(0, "steak", 3100), device)

    assert Jason.decode!(raw) == %{"error" => "stale_catalog_revision"}

    latest = Restaurant.published_menu(r)

    assert {latest.menu_revision, Enum.map(latest.menu, &{&1.id, &1.price_minor})} ==
             {1, [{"steak", 3000}]}
  end

  test "a granted stock device sets a recipe and receives stock; a catalog device cannot", %{
    restaurant: r,
    gov: gov,
    device: device
  } do
    recipe = %{
      "merchant_id" => "shop",
      "item_id" => "steak",
      "location" => "kitchen",
      "requirements" => [%{"item" => "beef", "unit" => "g", "per_unit" => 250}]
    }

    receive = %{
      "merchant_id" => "shop",
      "source_ref" => "delivery-note-1",
      "command" => %{
        "schema" => "bizkit.inventory.command.v1",
        "op" => "receive",
        "id" => "receive-beef-1",
        "expected_version" => 0,
        "merchant" => "shop",
        "item" => "beef",
        "unit" => "g",
        "location" => "kitchen",
        "quantity" => 1000
      }
    }

    assert {:ok, _} = grant!(r, gov, device)
    assert {:error, {403, _}} = CatalogCommands.approve(@url, r.chapter, recipe, device)

    {_pubkey, seed} = Crypto.generate_keypair()
    larder_file = Path.join(System.tmp_dir!(), "larder-#{System.unique_integer([:positive])}")
    File.write!(larder_file, Base.encode16(seed))
    {:ok, larder} = CatalogCommands.load_signer(larder_file)
    File.rm!(larder_file)

    assert {:ok, _} =
             Management.approve(
               @url,
               r.chapter,
               "grant-stock",
               %{
                 "merchant_id" => r.merchant,
                 "device_id" => "larder",
                 "key_id" => larder.key_id,
                 "pubkey" => Base.url_encode64(larder.pubkey, padding: false)
               },
               gov
             )

    assert {:error, {403, _}} =
             CatalogCommands.approve(@url, r.chapter, product(0, "steak", 3000), larder)

    assert {:ok, %{"event_id" => _}} = CatalogCommands.approve(@url, r.chapter, recipe, larder)
    assert {:ok, %{"event_id" => _}} = CatalogCommands.approve(@url, r.chapter, receive, larder)

    assert {:error, {422, raw}} = CatalogCommands.approve(@url, r.chapter, receive, larder)
    assert Jason.decode!(raw) == %{"error" => "duplicate_stock_command"}

    now = System.system_time(:millisecond)

    assert RestaurantCore.Admission.sellable(
             Log.gate().restaurant,
             r.chapter,
             "shop",
             "steak",
             now
           ) == 4
  end

  defp signer! do
    {_pubkey, seed} = Crypto.generate_keypair()
    file = Path.join(System.tmp_dir!(), "device-#{System.unique_integer([:positive])}")
    File.write!(file, Base.encode16(seed))
    {:ok, signer} = CatalogCommands.load_signer(file)
    File.rm!(file)
    signer
  end

  defp grant_as!(r, gov, operation, device_id, signer) do
    assert {:ok, %{"event_id" => _}} =
             Management.approve(
               @url,
               r.chapter,
               operation,
               %{
                 "merchant_id" => r.merchant,
                 "device_id" => device_id,
                 "key_id" => signer.key_id,
                 "pubkey" => Base.url_encode64(signer.pubkey, padding: false)
               },
               gov
             )
  end

  defp waste(version, q) do
    %{
      "merchant_id" => "shop",
      "source_ref" => "waste-log-#{version}",
      "adjustment" => %{
        "id" => "waste-beef-#{version}",
        "item" => "beef",
        "unit" => "g",
        "location" => "kitchen",
        "delta" => -q,
        "reason" => "waste",
        "expected_version" => version
      }
    }
  end

  test "governance grants stock_adjust; that device records waste, a stock device cannot", %{
    restaurant: r,
    gov: gov
  } do
    larder = signer!()
    clerk = signer!()
    grant_as!(r, gov, "grant-stock", "larder", larder)

    receive = %{
      "merchant_id" => "shop",
      "source_ref" => "delivery-note-1",
      "command" => %{
        "schema" => "bizkit.inventory.command.v1",
        "op" => "receive",
        "id" => "receive-beef-1",
        "expected_version" => 0,
        "merchant" => "shop",
        "item" => "beef",
        "unit" => "g",
        "location" => "kitchen",
        "quantity" => 1000
      }
    }

    assert {:ok, _} = CatalogCommands.approve(@url, r.chapter, receive, larder)
    head = Log.head()

    # Not granted yet, and a device granted only `stock`, are refused.
    assert {:error, {403, _}} = CatalogCommands.approve(@url, r.chapter, waste(1, 200), clerk)
    assert {:error, {403, _}} = CatalogCommands.approve(@url, r.chapter, waste(1, 200), larder)
    assert Log.head() == head

    grant_as!(r, gov, "grant-stock-adjust", "clerk", clerk)

    assert RestaurantCore.Admission.granted_key(
             Log.gate().restaurant,
             r.chapter,
             "shop",
             clerk.key_id,
             :stock_adjust
           ) == clerk.pubkey

    # The adjusting device cannot book deliveries.
    receive2 = put_in(receive["command"]["id"], "receive-beef-2")
    assert {:error, {403, _}} = CatalogCommands.approve(@url, r.chapter, receive2, clerk)

    assert {:ok, %{"event_id" => _}} =
             CatalogCommands.approve(@url, r.chapter, waste(1, 200), clerk)

    beef = RestaurantCore.Stock.aggregate(Log.gate().restaurant.stock, r.chapter, "shop", "beef")
    assert beef.locations["kitchen"] == 800

    assert {:error, {422, raw}} = CatalogCommands.approve(@url, r.chapter, waste(1, 200), clerk)
    assert Jason.decode!(raw) == %{"error" => "duplicate_stock_command"}

    assert {:error, {422, raw}} = CatalogCommands.approve(@url, r.chapter, waste(2, 900), clerk)
    assert Jason.decode!(raw) == %{"error" => "adjustment_exceeds_available"}

    count = put_in(waste(2, 0), ["adjustment", "delta"], 50)
    count = put_in(count, ["adjustment", "reason"], "count")
    assert {:ok, _} = CatalogCommands.approve(@url, r.chapter, count, clerk)

    beef = RestaurantCore.Stock.aggregate(Log.gate().restaurant.stock, r.chapter, "shop", "beef")
    assert beef.locations["kitchen"] == 850
  end

  test "the mix task shows the device key and puts the product in a file", %{
    restaurant: r,
    gov: gov,
    device: device,
    seed_file: seed_file
  } do
    assert {:ok, %{"key_id" => key_id}} = CatalogCommands.run(["key", "--key", seed_file])
    assert key_id == device.key_id
    assert {:ok, _} = grant!(r, gov, device)

    file = Path.join(Path.dirname(seed_file), "product.json")
    File.write!(file, Jason.encode!(product(0, "soda", 300)))

    assert {:ok, %{"event_id" => _}} =
             CatalogCommands.run([
               file,
               "--chapter",
               r.chapter,
               "--server",
               @url,
               "--key",
               seed_file
             ])

    assert CatalogCommands.run([file, "--chapter", r.chapter, "--server", @url]) ==
             {:error, :catalog_key_unavailable}
  end

  test "preparation is signed by the granted catalog key; others and replays are refused", %{
    restaurant: r,
    gov: gov,
    device: device
  } do
    assert {:ok, _} = grant!(r, gov, device)
    path = CatalogCommands.path()

    body = %{
      "chapter_id" => r.chapter,
      "key_id" => device.key_id,
      "payload" => product(0, "a", 1)
    }

    head = Log.head()

    # Unsigned, signed by governance rather than the device, and by a board
    # key without the catalog action.
    assert {403, _} = post(path, body)
    assert {403, _} = post(path, body, [header(gov, device.key_id)])
    board = r.boards["board-1"]
    board_key = %{seed: board.seed, key_id: board.signer.key_id}
    assert {403, _} = post(path, %{body | "key_id" => board_key.key_id}, [header(board_key)])

    signed = [header(device)]
    assert {201, _} = post(path, body, signed)
    assert {403, _} = post(path, body, signed)
    assert {422, _} = post(path, Map.put(body, "extra", 1), [header(device)])
    assert Log.head() == head
  end

  test "a revoked catalog device can no longer prepare", %{
    restaurant: r,
    gov: gov,
    device: device
  } do
    assert {:ok, _} = grant!(r, gov, device)
    revoke = %{"merchant_id" => r.merchant, "key_id" => device.key_id}
    assert {:ok, _} = Management.approve(@url, r.chapter, "revoke-device", revoke, gov)

    assert {:error, {403, _}} =
             CatalogCommands.approve(@url, r.chapter, product(0, "steak", 3000), device)
  end

  # A `CoopGovernance` header for the catalog route, signed by `signer`'s seed
  # and naming `key_id`.
  defp header(%{seed: seed} = signer, key_id \\ nil) do
    request = %{
      method: "POST",
      path: CatalogCommands.path(),
      timestamp_ms: System.system_time(:millisecond),
      nonce: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false),
      key_id: key_id || signer.key_id
    }

    signature = request |> Read.signing_bytes() |> Crypto.sign(seed)

    {~c"authorization",
     String.to_charlist(CoopSubstrate.Governance.Authorization.encode(request, signature))}
  end

  defp post(path, body, headers \\ []) do
    {:ok, _} = Application.ensure_all_started(:inets)

    {:ok, {{_, status, _}, _, raw}} =
      :httpc.request(
        :post,
        {String.to_charlist(@url <> path), headers, ~c"application/json", Jason.encode!(body)},
        [],
        body_format: :binary
      )

    {status, raw}
  end
end
