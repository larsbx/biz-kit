defmodule StorefrontHost.Demo do
  @moduledoc """
  The demo seller: a fresh Ed25519 key, a shop selling one release, and the
  release's listing, published through `StorefrontCore.publish/5`, so it is
  shown only because `ListingCore.admit/3` admits it.

  The listing is honest about what it is: a generated sample whose host has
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
  # A generated release carries its custody receipt's digest; the demo's is
  # the digest of a sentence saying it is a sample, not a real receipt.
  @receipt :crypto.hash(
             :sha256,
             "biz-kit storefront demo: a sample release, no real custody receipt"
           )
           |> Base.encode16(case: :lower)

  def release, do: @release
  def seller, do: @seller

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

  @doc "The published store, signing with `pair`."
  def store(%{public: public} = pair) do
    shop = Shop.new(@seller, %{@release => fingerprint()}, @key_id, signer(pair))
    store = StorefrontCore.new(shop, TestAdapter, TestAdapter.new(@fee), %{@key_id => public})
    {:ok, store} = StorefrontCore.publish(store, listing(), manifest(), host(), @price)
    store
  end

  # What this host verified about the release: nothing beyond its identity.
  defp host,
    do: %{
      seller: @seller,
      stage: 0,
      proof_bank: "not_proven",
      custody_receipt: @receipt,
      reviewed: false
    }

  defp manifest,
    do: %{
      id: @release,
      contract_version: 1,
      version: "0.1.0",
      dependencies: [],
      capabilities: ["school.course.read"],
      requested_grants: [],
      commands: [],
      events: [],
      projections: [],
      migrations: [],
      deployment: :integrated,
      activation: :manual,
      health: :host
    }

  defp fingerprint do
    {:ok, digest} = ReleaseLock.fingerprint(manifest())
    digest
  end

  defp listing,
    do: %{
      "schema" => "bizkit.marketplace.listing.v1",
      "id" => "https://storefront-demo.example/listings/#{@release}",
      "seller" => @seller,
      "revision" => 1,
      "name" => "School (demo)",
      "summary" => "A sample extension: courses and lessons for a small school.",
      "category" => "software",
      "price" => %{"mode" => "quote"},
      "software" => %{
        "profile" => "bizkit.marketplace.software.v1",
        "release" => %{
          "id" => @release,
          "version" => "0.1.0",
          "contract_version" => 1,
          "source_commit" => String.duplicate("0", 40),
          "manifest_sha256" => fingerprint()
        },
        "components" => [%{"app" => "licence_core", "version" => "0.1.0"}],
        "forms" => ["extension"],
        "bundle" => [],
        "evidence" => %{"stage" => "I0", "proof_bank" => "not_proven"},
        "custody_receipt" => @receipt,
        "unreviewed" => true
      }
    }
end
