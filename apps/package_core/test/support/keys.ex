defmodule PackageCore.Test.Keys do
  @moduledoc false
  # Test-only key custody and fixtures: a host's signer is not part of
  # package_core. Two products, each a locked release of an extension with
  # two pinned components.

  alias BizKit.Extension.ReleaseLock
  alias EntitlementCore.Entitlement

  @seller "acme"
  @today ~D[2026-12-09]

  def seller, do: @seller
  def today, do: @today

  def keypair do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    %{public: public, private: private}
  end

  def signer(%{private: private}),
    do: fn payload -> :crypto.sign(:eddsa, :none, payload, [private, :ed25519]) end

  def manifest(product, extra \\ []) do
    %{
      id: product,
      contract_version: 1,
      version: "0.1.0",
      dependencies: [],
      capabilities: ["#{product}.read" | extra],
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

  def release(product) do
    {:ok, digest} = ReleaseLock.fingerprint(manifest(product))

    %{
      "id" => product,
      "version" => "0.1.0",
      "contract_version" => 1,
      "source_commit" => String.duplicate("ab", 20),
      "manifest_sha256" => digest
    }
  end

  def pins,
    do: [
      %{"app" => "licence_core", "version" => "0.1.0"},
      %{"app" => "task_core", "version" => "0.3.0"}
    ]

  def available,
    do: %{
      "licence_core" => {"0.1.0", "licence_core beam bytes"},
      "task_core" => {"0.3.0", "task_core beam bytes"}
    }

  def package(product) do
    {:ok, package} =
      PackageCore.build(release(product), manifest(product), pins(), available(), true)

    package
  end

  @doc "An entitlement to `product` for `holder`, signed by `pair` under `key_id`."
  def entitlement(id, holder, product, key_id, pair) do
    Entitlement.sign(
      %Entitlement{
        id: id,
        holder: holder,
        seller: @seller,
        release: product,
        lock: release(product)["manifest_sha256"],
        issued_on: @today,
        key_id: key_id,
        signature: <<>>
      },
      signer(pair)
    )
  end

  @doc "A runtime licence to `package` for `holder`, signed by `pair` under `key_id`."
  def licence(id, holder, package, key_id, pair),
    do: PackageCore.issue_licence(package, id, holder, @seller, @today, key_id, signer(pair))
end
