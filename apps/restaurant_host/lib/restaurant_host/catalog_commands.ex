defmodule RestaurantHost.CatalogCommands do
  @moduledoc """
  Changing this restaurant's product catalog (`RestaurantCatalogProductPutV1`)
  from the operator's machine, behind `mix restaurant.catalog`, in the shape of
  `RestaurantHost.Management`:

    1. governance grants the operator's catalog device
       (`mix restaurant.manage grant-catalog`: its key ID and public key, the
       `catalog` action);
    2. the operator's machine asks the host to hold one product put for that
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

  @type_name "RestaurantCatalogProductPutV1"
  @role "restaurant_device"
  @path "/api/restaurant-catalog/products"
  @usage "restaurant.catalog FILE --chapter CHAPTER --server URL --key SEED_FILE | " <>
           "restaurant.catalog key --key SEED_FILE"

  def path, do: @path

  @doc "The held put of `payload` for the merchant's active catalog device `key_id`."
  def prepare(%Restaurant{} = r, key_id, %{"merchant_id" => merchant, "product" => product} = p)
      when map_size(p) == 2 and is_map(product) do
    with true <- merchant == r.merchant or {:error, :bad_request},
         {:ok, signer} <- signer(r, key_id),
         do: Commands.hold(owner(r), r.chapter, @type_name, p, signer)
  end

  def prepare(_, _, _), do: {:error, :bad_request}

  @doc "Submit the device's signature on a held put; it must verify under the held key."
  def submit(%Restaurant{} = r, id, <<_::512>> = signature)
      when is_binary(id) and byte_size(id) in 1..128,
      do: Commands.submit(owner(r), id, signature)

  def submit(_, _, _), do: {:error, :bad_request}

  @doc """
  Whether the `CoopGovernance` header on a request is signed by the merchant's
  active catalog device `key_id`, for this method and path; spends its nonce.
  """
  def authorize(%Restaurant{} = r, key_id, header, method, path) do
    with {:ok, %{key_id: ^key_id} = request, signature} <-
           Authorization.parse(header, method, path),
         {:ok, %{pubkey: pubkey}} <- signer(r, key_id),
         :ok <- Read.authorize_key(request, signature, pubkey) do
      :ok
    else
      _ -> {:error, :forbidden}
    end
  end

  defp signer(r, key_id) do
    case DeviceGrants.identifier?(key_id) &&
           Admission.granted_key(Log.gate().restaurant, r.chapter, r.merchant, key_id, :catalog) do
      <<_::256>> = pubkey -> {:ok, %{role: @role, pubkey: pubkey, key_id: key_id}}
      _ -> {:error, :forbidden}
    end
  end

  # Bound to the chapter and merchant, so a hold cannot be submitted through
  # another restaurant; only a signature under the held device key admits it.
  defp owner(r), do: {:restaurant_catalog, r.chapter, r.merchant}

  @doc "Sign only the exact locally read product put, for this chapter, with the device key."
  def approve(base, chapter, payload, signer) do
    Client.sign_held(
      base <> @path,
      Map.put(signer, :role, @role),
      &(&1["chapter_id"] == chapter and &1["type"] == @type_name and &1["payload"] == payload),
      %{"chapter_id" => chapter, "payload" => payload}
    )
  end

  def main(args) do
    case run(args) do
      {:ok, %{"event_id" => id}} ->
        IO.puts("Admitted catalog product #{id}")

      {:ok, _} ->
        :ok

      error ->
        IO.puts(:stderr, "Catalog command refused: #{Refusal.describe(error)}\nUsage: #{@usage}")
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
         {:ok, %{"merchant_id" => merchant, "product" => %{}} = payload} <- Jason.decode(input),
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
