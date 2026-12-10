defmodule StorefrontCore.Test.Fixture do
  @moduledoc false
  # A seller's shop and signing key, a truthful software listing of its
  # release, what the host verified, and a payment adapter; each test (and
  # each replayed model step) overrides one fact. The listing mirrors
  # listing_core's own fixture.

  alias BizKit.Extension.ReleaseLock
  alias EntitlementCore.Shop
  alias PaymentPort.TestAdapter

  @seller "https://acme.example/actor"
  @key_id "acme-1"

  def seller, do: @seller
  def key_id, do: @key_id

  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  def signer(%{private: private}),
    do: fn payload -> :crypto.sign(:eddsa, :none, payload, [private, :ed25519]) end

  def shop(pair),
    do: Shop.new(@seller, %{"school" => fingerprint(manifest())}, @key_id, signer(pair))

  def adapter(script \\ %{}), do: TestAdapter.new(%{fixed: 30, basis_points: 290}, script)

  def store(pair, script \\ %{}),
    do: StorefrontCore.new(shop(pair), TestAdapter, adapter(script), %{@key_id => pair.public})

  def price, do: %{amount: 10_000, currency: "USD", bearer: :buyer}

  def manifest(capabilities \\ ["school.course.read"]) do
    %{
      id: "school",
      contract_version: 1,
      version: "0.1.0",
      dependencies: [],
      capabilities: capabilities,
      requested_grants: [],
      commands: [],
      events: [],
      projections: [],
      migrations: [],
      deployment: :integrated,
      activation: :manual,
      health: :host
    }
  end

  def fingerprint(manifest) do
    {:ok, digest} = ReleaseLock.fingerprint(manifest)
    digest
  end

  def host(overrides \\ %{}),
    do:
      Map.merge(
        %{
          seller: @seller,
          stage: 6,
          proof_bank: "not_proven",
          custody_receipt: nil,
          reviewed: false
        },
        overrides
      )

  def listing(manifest \\ manifest()) do
    %{
      "schema" => "bizkit.marketplace.listing.v1",
      "id" => "https://acme.example/listings/school",
      "seller" => @seller,
      "revision" => 1,
      "name" => "School",
      "summary" => "Courses and lessons for a small school.",
      "category" => "software",
      "price" => %{"mode" => "quote"},
      "software" => %{
        "profile" => "bizkit.marketplace.software.v1",
        "release" => %{
          "id" => "school",
          "version" => "0.1.0",
          "contract_version" => 1,
          "source_commit" => String.duplicate("ab", 20),
          "manifest_sha256" => fingerprint(manifest)
        },
        "components" => [
          %{"app" => "licence_core", "version" => "0.1.0"},
          %{"app" => "task_core", "version" => "0.3.0"}
        ],
        "forms" => ["extension"],
        "bundle" => [],
        "evidence" => %{"stage" => "I6", "proof_bank" => "not_proven"},
        "custody_receipt" => nil,
        "unreviewed" => false
      }
    }
  end

  @doc "A published store: the truthful listing of the shop's lock."
  def published(pair, script \\ %{}) do
    {:ok, store} =
      StorefrontCore.publish(store(pair, script), listing(), manifest(), host(), price())

    store
  end
end
