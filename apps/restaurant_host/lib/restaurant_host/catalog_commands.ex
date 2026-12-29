defmodule RestaurantHost.CatalogCommands do
  @moduledoc """
  Changing this restaurant's product catalog (`RestaurantCatalogProductPutV1`,
  behind `mix restaurant.catalog`) or its stock (`RestaurantStockCommandV1`,
  `RestaurantStockRecipePutV1` and `RestaurantStockAdjustedV1`, behind
  `mix restaurant.stock`) from the operator's machine, in the shape of
  `RestaurantHost.Management`:

    1. governance grants the operator's device (`mix restaurant.manage
       grant-catalog`, `grant-stock` or `grant-stock-adjust`: its key ID and
       public key, the one `catalog`, `stock` or `stock_adjust` action);
    2. the operator's machine asks the host to hold one event for that
       key, with a request signed by the same key (`Governance.Read`
       signing bytes), so only the device can prepare for itself;
    3. it signs only if the held bytes are exactly the product it read, and
       the host's own appender admits the signature.

  The device seed never leaves the operator's machine. The ledger, not the
  host, decides whether the product is admitted (`RestaurantCore.Admission`).
  """

  alias CoopSubstrate.{Commands, Crypto, Log}
  alias CoopSubstrate.Governance.{Authorization, Client, Read}
  alias RestaurantCore.Admission
  alias RestaurantHost.{DeviceGrants, Refusal, Restaurant}

  @role "restaurant_device"
  @path "/api/restaurant-catalog/products"
  @stock_path "/api/restaurant-stock"
  @adjust_path "/api/restaurant-stock-adjustments"
  @usage "restaurant.catalog|restaurant.stock FILE --chapter CHAPTER --server URL " <>
           "--key SEED_FILE | restaurant.catalog key --key SEED_FILE"

  def path, do: @path
  def stock_path, do: @stock_path
  def adjust_path, do: @adjust_path

  @doc """
  The event type, the action its device needs and the host path it is held
  at, by payload shape: a product put, a stock command, a recipe or a stock
  adjustment (waste or a count, which only a `stock_adjust` device signs).
  """
  def kind(%{"merchant_id" => _, "product" => product} = p)
      when map_size(p) == 2 and is_map(product),
      do: {:ok, "RestaurantCatalogProductPutV1", :catalog, @path}

  def kind(%{"merchant_id" => _, "source_ref" => _, "command" => command} = p)
      when map_size(p) == 3 and is_map(command),
      do: {:ok, "RestaurantStockCommandV1", :stock, @stock_path}

  def kind(%{"merchant_id" => _, "item_id" => _, "location" => _, "requirements" => r} = p)
      when map_size(p) == 4 and is_list(r),
      do: {:ok, "RestaurantStockRecipePutV1", :stock, @stock_path}

  def kind(%{"merchant_id" => _, "source_ref" => _, "adjustment" => adjustment} = p)
      when map_size(p) == 3 and is_map(adjustment),
      do: {:ok, "RestaurantStockAdjustedV1", :stock_adjust, @adjust_path}

  def kind(_), do: {:error, :bad_request}

  @doc """
  The held event of `payload` for the merchant's active device `key_id`,
  granted the action the payload's kind needs, at the path it was posted to.
  """
  def prepare(%Restaurant{} = r, key_id, payload, path \\ @path) do
    with {:ok, type, action, ^path} <- kind(payload),
         true <- payload["merchant_id"] == r.merchant or {:error, :bad_request},
         {:ok, signer} <- signer(r, key_id, action) do
      Commands.hold(owner(r), r.chapter, type, payload, signer)
    else
      {:ok, _, _, _} -> {:error, :bad_request}
      error -> error
    end
  end

  @doc "Submit the device's signature on a held put; it must verify under the held key."
  def submit(%Restaurant{} = r, id, <<_::512>> = signature)
      when is_binary(id) and byte_size(id) in 1..128,
      do: Commands.submit(owner(r), id, signature)

  def submit(_, _, _), do: {:error, :bad_request}

  @doc """
  Whether the `CoopGovernance` header on a request is signed by the merchant's
  active device `key_id` granted the path's action, for this method and path;
  spends its nonce.
  """
  def authorize(%Restaurant{} = r, key_id, header, method, path) do
    action =
      cond do
        String.starts_with?(path, @adjust_path) -> :stock_adjust
        String.starts_with?(path, @stock_path) -> :stock
        true -> :catalog
      end

    with {:ok, %{key_id: ^key_id} = request, signature} <-
           Authorization.parse(header, method, path),
         {:ok, %{pubkey: pubkey}} <- signer(r, key_id, action),
         :ok <- Read.authorize_key(request, signature, pubkey) do
      :ok
    else
      _ -> {:error, :forbidden}
    end
  end

  defp signer(r, key_id, action) do
    case DeviceGrants.identifier?(key_id) &&
           Admission.granted_key(Log.gate().restaurant, r.chapter, r.merchant, key_id, action) do
      <<_::256>> = pubkey -> {:ok, %{role: @role, pubkey: pubkey, key_id: key_id}}
      _ -> {:error, :forbidden}
    end
  end

  # Bound to the chapter and merchant, so a hold cannot be submitted through
  # another restaurant; only a signature under the held device key admits it.
  defp owner(r), do: {:restaurant_catalog, r.chapter, r.merchant}

  @doc "Sign only the exact locally read event, for this chapter, with the device key."
  def approve(base, chapter, payload, signer) do
    with {:ok, type, _action, path} <- kind(payload) do
      Client.sign_held(
        base <> path,
        Map.put(signer, :role, @role),
        &(&1["chapter_id"] == chapter and &1["type"] == type and &1["payload"] == payload),
        %{"chapter_id" => chapter, "payload" => payload}
      )
    end
  end

  def main(args) do
    case run(args) do
      {:ok, %{"event_id" => id}} ->
        IO.puts("Admitted #{id}")

      {:ok, _} ->
        :ok

      error ->
        IO.puts(:stderr, "Refused: #{Refusal.describe(error)}\nUsage: #{@usage}")
        System.halt(1)
    end
  end

  def run(["key" | args]) do
    with {[key: path], [], []} <- OptionParser.parse(args, strict: [key: :string]),
         {:ok, signer} <- load_signer(path) do
      IO.puts(
        Jason.encode!(%{
          "key_id" => signer.key_id,
          "pubkey" => Base.url_encode64(signer.pubkey, padding: false)
        })
      )

      {:ok, %{"key_id" => signer.key_id}}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_options}
    end
  end

  def run(args) do
    {opts, positional, invalid} =
      OptionParser.parse(args, strict: [chapter: :string, server: :string, key: :string])

    with [path] <- positional,
         [] <- invalid,
         chapter = opts[:chapter],
         true <- DeviceGrants.identifier?(chapter),
         {:ok, base} <- RestaurantHost.Management.server(opts[:server]),
         {:ok, signer} <- load_signer(opts[:key]),
         {:ok, input} <- File.read(path),
         {:ok, %{"merchant_id" => merchant} = payload} <- Jason.decode(input),
         {:ok, _, _, _} <- kind(payload),
         true <- DeviceGrants.identifier?(merchant) do
      approve(base, chapter, payload, signer)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_options}
    end
  end

  @doc "A device signer from a file holding its 32-byte seed as hex."
  def load_signer(path) when is_binary(path) do
    with {:ok, text} <- File.read(path),
         {:ok, <<_::256>> = seed} <- Base.decode16(String.trim(text), case: :mixed) do
      pubkey = Crypto.pubkey_from_seed(seed)
      {:ok, %{role: @role, key_id: key_id(pubkey), pubkey: pubkey, seed: seed}}
    else
      _ -> {:error, :catalog_key_unavailable}
    end
  end

  def load_signer(_), do: {:error, :catalog_key_unavailable}

  @doc "The key ID a catalog device's public key is granted under."
  def key_id(pubkey), do: "catalog-" <> Base.encode16(binary_part(pubkey, 0, 8), case: :lower)
end
