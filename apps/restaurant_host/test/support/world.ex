defmodule RestaurantHost.World do
  @moduledoc """
  A restaurant in a fresh Log chapter, so tests share the ledger without a
  reset: a declared governance key grants a storefront device (`checkout`) and
  one kitchen board (staff), as `RestaurantHost.DeviceGrants` would, and the
  host is configured to sign as them.
  """

  alias CoopSubstrate.{Crypto, Log, ULID}
  alias CoopSubstrate.Protocol.Envelope
  alias RestaurantHost.{DeviceGrants, Restaurant}

  @doc """
  Options: `grant: false` leaves the devices ungranted; `governance:` a signer
  (`%{key_id, pubkey, seed}`, e.g. from `CoopSubstrate.Harness.Ops`) to declare
  instead of a fresh key.
  """
  def build(opts \\ []) do
    chapter = "rh-" <> ULID.generate()

    gov =
      case opts[:governance] do
        nil -> key("governance")
        g -> %{seed: g.seed, signer: %{role: "governance", key_id: g.key_id, pubkey: g.pubkey}}
      end

    storefront = key("restaurant_device")
    board = key("restaurant_device")
    secret = "pair-" <> ULID.generate()

    append!(chapter, gov, "RoleKeyDeclared", %{
      "role" => "governance",
      "key_id" => gov.signer.key_id,
      "pubkey" => {:bytes, gov.signer.pubkey}
    })

    Application.put_env(:restaurant_host, :restaurant, %{
      chapter: chapter,
      merchant: "shop",
      currency: :USD,
      jurisdiction: "US-MI",
      delivery_enabled: Keyword.get(opts, :delivery_enabled, false),
      delivery_site: opts[:delivery_site],
      menu: [
        %{id: "margherita", name: "Margherita", sku: "MARG", price_minor: 1250},
        %{id: "pepperoni", name: "Pepperoni", sku: "PEPP", price_minor: 1400}
      ],
      storefront: %{
        device_id: "storefront",
        key_id: storefront.signer.key_id,
        seed: storefront.seed
      },
      boards: %{
        "board-1" => %{
          device_id: "board-1",
          key_id: board.signer.key_id,
          seed: board.seed,
          pairing_sha256: :crypto.hash(:sha256, secret)
        }
      }
    })

    r = Restaurant.current()

    if Keyword.get(opts, :grant, true) do
      for device <- ["storefront", "board-1"] do
        {:ok, d} = DeviceGrants.details(r, device)
        append!(chapter, gov, d.type, d.payload)
      end
    end

    %{restaurant: r, secret: secret, chapter: chapter, governance: gov}
  end

  @doc "Publish `items` as the restaurant's next signed menu, by its governance key."
  def publish_menu!(%{chapter: chapter, governance: gov}, items, expected_revision \\ 0) do
    append!(chapter, gov, "RestaurantMenuPublishedV1", %{
      "merchant_id" => "shop",
      "currency" => "USD",
      "expected_revision" => expected_revision,
      "items" => items
    })
  end

  @doc "Grant a fresh `catalog` device for the restaurant, by its governance key; returns it."
  def catalog_device!(%{chapter: chapter, governance: gov}) do
    device = key("restaurant_device")

    append!(chapter, gov, "RestaurantDeviceGrantedV1", %{
      "merchant_id" => "shop",
      "device_id" => "catalog",
      "key_id" => device.signer.key_id,
      "pubkey" => {:bytes, device.signer.pubkey},
      "actor" => "admin",
      "actions" => ["catalog"]
    })

    device
  end

  @doc "Replace one catalog product (`bizkit.catalog.product.v1`), signed by `device`."
  def put_product!(%{chapter: chapter}, device, product) do
    append!(chapter, device, "RestaurantCatalogProductPutV1", %{
      "merchant_id" => "shop",
      "product" => product
    })
  end

  @doc """
  Grant a fresh `stock` device and, with it, sign kitchen `recipes`
  (`{menu_item, stock_item, per_unit}`, one stock item each) and receive
  `stock` (`{stock_item, quantity}`, in `each`).
  """
  def stock!(%{chapter: chapter, governance: gov}, recipes, stock) do
    device = key("restaurant_device")

    append!(chapter, gov, "RestaurantDeviceGrantedV1", %{
      "merchant_id" => "shop",
      "device_id" => "larder",
      "key_id" => device.signer.key_id,
      "pubkey" => {:bytes, device.signer.pubkey},
      "actor" => "admin",
      "actions" => ["stock"]
    })

    for {menu_item, item, per_unit} <- recipes do
      append!(chapter, device, "RestaurantStockRecipePutV1", %{
        "merchant_id" => "shop",
        "item_id" => menu_item,
        "location" => "kitchen",
        "requirements" => [%{"item" => item, "unit" => "each", "per_unit" => per_unit}]
      })
    end

    for {item, quantity} <- stock do
      append!(chapter, device, "RestaurantStockCommandV1", %{
        "merchant_id" => "shop",
        "source_ref" => "delivery-note-" <> item,
        "command" => %{
          "schema" => "bizkit.inventory.command.v1",
          "op" => "receive",
          "id" => "receive-" <> item,
          "expected_version" => 0,
          "merchant" => "shop",
          "item" => item,
          "unit" => "each",
          "location" => "kitchen",
          "quantity" => quantity
        }
      })
    end

    device
  end

  defp key(role) do
    {pubkey, seed} = Crypto.generate_keypair()
    key_id = "k-" <> Base.encode16(binary_part(pubkey, 0, 6), case: :lower)
    %{seed: seed, signer: %{role: role, pubkey: pubkey, key_id: key_id}}
  end

  defp append!(chapter, member, type, payload) do
    {:ok, env} =
      Envelope.new(%{
        event_id: ULID.generate(),
        chapter_id: chapter,
        type: type,
        payload: payload,
        signers: [member.signer],
        auth_ref: nil,
        timestamp_ms: System.system_time(:millisecond)
      })

    {:ok, signed} = Envelope.sign(env, member.signer.key_id, member.seed)
    {:ok, _} = Log.append(signed)
  end
end
