defmodule ListingCore.Test.Fixture do
  @moduledoc false
  # A truthful software listing, its manifest and what the host verified;
  # each test (and each replayed model step) overrides one fact.

  alias BizKit.Extension.ReleaseLock

  @seller "https://acme.example/actor"
  @commit String.duplicate("ab", 20)
  @components [
    %{"app" => "licence_core", "version" => "0.1.0"},
    %{"app" => "task_core", "version" => "0.3.0"}
  ]

  def seller, do: @seller
  def components, do: @components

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

  def listing(software \\ %{}) do
    %{
      "schema" => "bizkit.marketplace.listing.v1",
      "id" => "https://acme.example/listings/school",
      "seller" => @seller,
      "revision" => 1,
      "name" => "School",
      "summary" => "Courses and lessons for a small school.",
      "category" => "software",
      "price" => %{"mode" => "quote"},
      "software" => Map.merge(software(), software)
    }
  end

  def software do
    %{
      "profile" => "bizkit.marketplace.software.v1",
      "release" => %{
        "id" => "school",
        "version" => "0.1.0",
        "contract_version" => 1,
        "source_commit" => @commit,
        "manifest_sha256" => fingerprint(manifest())
      },
      "components" => @components,
      "forms" => ["extension"],
      "bundle" => [],
      "evidence" => %{"stage" => "I6", "proof_bank" => "not_proven"},
      "custody_receipt" => nil,
      "unreviewed" => false
    }
  end

  def release(overrides), do: Map.merge(software()["release"], overrides)
  def receipt, do: String.duplicate("cd", 32)
end
