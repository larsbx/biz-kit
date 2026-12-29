defmodule PackageCore do
  @moduledoc """
  Standalone packaging (docs/architecture/2026-12-09-package-core-standalone.md):
  a self-contained release of a locked extension and exactly its pinned
  Biz-kit components, which a buyer with no Biz-kit installs offline from its
  entitlement and runtime licence (ADR 2026-12-09 owned software, P1, S2-S4).

    * `build/5` (K1): only while the seller's membership is active, from a
      release that is its manifest's lock, bundling exactly the pins.
    * `issue_licence/7`: the runtime licence issued with a sale.
    * `install/5` (K2-K5): the lock, every component's digest, the
      entitlement (`EntitlementCore.verify/4`) and the runtime licence, in
      that order; the first failing check is the reason.
    * `install_wire/5` (N3): `install/5` on the JSON documents a buyer
      downloads (`PackageCore.Wire`), the lock checked by hashing.
    * `permits?/2` (K6): an install permits running its product only.

  Pure functions: no network, clock, seller, listing or membership at
  install (K7). The host keeps the signing key; `issue_licence/7` takes a
  signer function.
  """

  alias BizKit.Extension.ReleaseLock
  alias EntitlementCore.Entitlement
  alias LicenceCore.Canonical
  alias PackageCore.{Installed, Package, RuntimeLicence, Wire}

  @type build_error :: :lapsed | :lock | :bundle
  @type install_error ::
          :lock
          | :component
          | :entitlement
          | :licence_forged
          | :licence_holder
          | :licence_product
          | :licence_scope

  @doc "Packages `release` (K1). `available` maps each app to `{version, bytes}`."
  @spec build(map(), map(), [map()], %{String.t() => {String.t(), binary()}}, boolean()) ::
          {:ok, Package.t()} | {:error, build_error()}
  def build(release, manifest, pins, available, seller_active) do
    cond do
      not seller_active ->
        {:error, :lapsed}

      not locked?(release, manifest) ->
        {:error, :lock}

      not Enum.all?(pins, &pinned?(&1, available)) ->
        {:error, :bundle}

      true ->
        payloads = Map.new(pins, &{&1["app"], elem(available[&1["app"]], 1)})
        pinned = Enum.map(pins, &Map.put(&1, "sha256", Package.digest(payloads[&1["app"]])))
        {:ok, %Package{release: release, manifest: manifest, pins: pinned, payloads: payloads}}
    end
  end

  @doc "The runtime licence to `package` for `holder`, signed by the host's `signer`."
  @spec issue_licence(
          Package.t(),
          String.t(),
          String.t(),
          String.t(),
          Date.t(),
          String.t(),
          (binary() -> binary())
        ) ::
          RuntimeLicence.t()
  def issue_licence(%Package{} = package, id, holder, seller, issued_on, key_id, signer) do
    RuntimeLicence.sign(
      %RuntimeLicence{
        id: id,
        holder: holder,
        seller: seller,
        product: package.release["id"],
        source_commit: package.release["source_commit"],
        lock: package.release["manifest_sha256"],
        pins: package.pins,
        scope: "run",
        issued_on: issued_on,
        key_id: key_id,
        signature: <<>>
      },
      signer
    )
  end

  @doc "Installs `package` for `holder` (K2-K5), with the seller's pinned `keys`."
  @spec install(Package.t(), term(), term(), String.t(), %{String.t() => binary()}) ::
          {:ok, Installed.t()} | {:error, install_error()}
  def install(%Package{} = package, entitlement, licence, holder, keys) do
    cond do
      not locked?(package.release, package.manifest) ->
        {:error, :lock}

      true ->
        bound(package, entitlement, licence, holder, keys)
    end
  end

  @doc """
  Installs a package and runtime licence in their wire forms (`PackageCore.Wire`,
  gate N3): `install/5`, with the lock checked by hashing the package's
  shipped preimage. A document that does not decode is `:malformed`.
  """
  @spec install_wire(term(), term(), term(), String.t(), %{String.t() => binary()}) ::
          {:ok, Installed.t()} | {:error, install_error() | :malformed}
  def install_wire(package_doc, licence_doc, entitlement, holder, keys) do
    with {:ok, package, preimage} <- Wire.decode_package(package_doc),
         {:ok, licence} <- Wire.decode_licence(licence_doc) do
      cond do
        not preimage_locked?(package.release, preimage) ->
          {:error, :lock}

        true ->
          bound(package, entitlement, licence, holder, keys)
      end
    end
  end

  # K3-K5, after the lock (K2): what a locked package's install shares
  # whichever form it came in.
  defp bound(package, entitlement, licence, holder, keys) do
    lock = package.release["manifest_sha256"]

    cond do
      not components?(package) ->
        {:error, :component}

      not entitled?(entitlement, package, holder, keys) ->
        {:error, :entitlement}

      reason = licence_fault(licence, package, holder, keys) ->
        {:error, reason}

      true ->
        {:ok,
         %Installed{
           holder: holder,
           seller: licence.seller,
           product: package.release["id"],
           lock: lock,
           pins: package.pins
         }}
    end
  end

  @doc "K6: an install permits running its own product, and nothing else."
  @spec permits?(Installed.t(), {atom(), String.t()}) :: boolean()
  def permits?(%Installed{product: product}, {:run, product}), do: true
  def permits?(%Installed{}, _use), do: false

  defp pinned?(%{"app" => app, "version" => version}, available),
    do: match?({^version, bytes} when is_binary(bytes), available[app])

  defp preimage_locked?(release, preimage),
    do: Package.digest(preimage) == release["manifest_sha256"]

  defp locked?(release, manifest),
    do:
      release["id"] == manifest[:id] and release["version"] == manifest[:version] and
        ReleaseLock.fingerprint(manifest) == {:ok, release["manifest_sha256"]}

  defp components?(%Package{pins: pins, payloads: payloads}),
    do:
      Enum.sort(Map.keys(payloads)) == Enum.sort(Enum.map(pins, & &1["app"])) and
        Enum.all?(pins, &(Package.digest(payloads[&1["app"]]) == &1["sha256"]))

  defp entitled?(%Entitlement{} = e, package, holder, keys),
    do:
      EntitlementCore.verify(e, holder, package.release["manifest_sha256"], keys) == :ok and
        e.release == package.release["id"]

  defp entitled?(_, _, _, _), do: false

  # K5: the first fault of a runtime licence, or nil when it is this
  # holder's own licence to run exactly this package: its product at the
  # source commit and lock the release pins (S2), with exactly its pins.
  defp licence_fault(licence, package, holder, keys) do
    cond do
      not signed_licence?(licence, keys) -> :licence_forged
      licence.holder != holder -> :licence_holder
      not for_package?(licence, package) -> :licence_product
      licence.scope != "run" -> :licence_scope
      true -> nil
    end
  end

  defp signed_licence?(licence, keys),
    do:
      RuntimeLicence.well_formed?(licence) and Map.has_key?(keys, licence.key_id) and
        Canonical.signed_by?(
          RuntimeLicence.payload(licence),
          licence.signature,
          keys[licence.key_id]
        )

  defp for_package?(licence, package),
    do:
      licence.product == package.release["id"] and
        licence.source_commit == package.release["source_commit"] and
        licence.lock == package.release["manifest_sha256"] and licence.pins == package.pins
end
