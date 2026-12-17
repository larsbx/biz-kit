defmodule StorefrontHost.Demo do
  @moduledoc """
  The demo seller: a fresh Ed25519 key, a shop selling its releases, and
  their listings, published through `StorefrontCore.publish/5`, so a listing
  is shown only because `ListingCore.admit/3` admits it.

  A listing is honest about what it is: a generated sample whose host has
  verified nothing (stage I0) and has not reviewed it, so it is labelled
  unreviewed. Its fee is the test adapter's (30 + 2.9%), borne by the buyer.
  """

  alias BizKit.Extension.ReleaseLock
  alias EntitlementCore.Shop
  alias PaymentPort.TestAdapter

  @seller "https://storefront-demo.example/actor"
  @key_id "demo-1"
  @domain "biz-kit."
  @release "school"
  @price %{amount: 10_000, currency: "USD", bearer: :buyer}
  @fee %{fixed: 30, basis_points: 290}
  @pins [%{"app" => "licence_core", "version" => "0.1.0"}]
  # A generated release carries its custody receipt's digest; the demo's is
  # the digest of a sentence saying it is a sample, not a real receipt.
  @receipt :crypto.hash(
             :sha256,
             "biz-kit storefront demo: a sample release, no real custody receipt"
           )
           |> Base.encode16(case: :lower)

  def release, do: @release
  def seller, do: @seller
  def key_id, do: @key_id
  def price, do: @price

  @doc "A fresh signing key pair."
  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  @doc """
  The signing function of `pair`. Like `LicenceCore.Canonical`, it signs
  only payloads in Biz-kit's own signing domain, so it can never sign a
  `hawala`-prefixed message; any other payload is refused by a
  `FunctionClauseError`. The key stays with the host.
  """
  def signer(%{private: private}),
    do: fn @domain <> _ = payload -> :crypto.sign(:eddsa, :none, payload, [private, :ed25519]) end

  @doc "The demo's published store, signing with `pair`."
  def store(pair) do
    {:ok, store} =
      StorefrontCore.publish(
        store(pair, @seller, [@release]),
        listing(@seller, @release, ["extension"]),
        manifest(@release),
        host(@seller),
        @price
      )

    store
  end

  @doc "`seller`'s empty store selling `releases`, signing with `pair`."
  def store(%{public: public} = pair, seller, releases) do
    shop = Shop.new(seller, Map.new(releases, &{&1, fingerprint(&1)}), @key_id, signer(pair))
    StorefrontCore.new(shop, TestAdapter, TestAdapter.new(@fee), %{@key_id => public})
  end

  @doc "What `seller`'s host verified about a release: nothing beyond its identity."
  def host(seller),
    do: %{
      seller: seller,
      stage: 0,
      proof_bank: "not_proven",
      custody_receipt: @receipt,
      reviewed: false
    }

  def manifest(release),
    do: %{
      id: release,
      contract_version: 1,
      version: "0.1.0",
      dependencies: [],
      capabilities: ["#{release}.read"],
      requested_grants: [],
      commands: [],
      events: [],
      projections: [],
      migrations: [],
      deployment: :integrated,
      activation: :manual,
      health: :host
    }

  @doc "The release lock: the manifest's fingerprint."
  def fingerprint(release) do
    {:ok, digest} = ReleaseLock.fingerprint(manifest(release))
    digest
  end

  def release(id),
    do: %{
      "id" => id,
      "version" => "0.1.0",
      "contract_version" => 1,
      "source_commit" => String.duplicate("0", 40),
      "manifest_sha256" => fingerprint(id)
    }

  @doc "The components a release pins, and the bytes the host has of each."
  def pins, do: @pins
  def available, do: %{"licence_core" => {"0.1.0", "licence_core beam bytes (demo)"}}

  @doc "`seller`'s listing of `release` in `forms`; a standalone form bundles its pins."
  def listing(seller, release, forms) do
    host = URI.parse(seller).host

    %{
      "schema" => "bizkit.marketplace.listing.v1",
      "id" => "https://#{host}/listings/#{release}",
      "seller" => seller,
      "revision" => 1,
      "name" => "#{String.capitalize(release)} (demo)",
      "summary" => "A sample extension generated for the storefront demo.",
      "category" => "software",
      "price" => %{"mode" => "quote"},
      "software" => %{
        "profile" => "bizkit.marketplace.software.v1",
        "release" => release(release),
        "components" => @pins,
        "forms" => forms,
        "bundle" => if(forms == ["extension"], do: [], else: @pins),
        "evidence" => %{"stage" => "I0", "proof_bank" => "not_proven"},
        "custody_receipt" => @receipt,
        "unreviewed" => true
      }
    }
  end
end
