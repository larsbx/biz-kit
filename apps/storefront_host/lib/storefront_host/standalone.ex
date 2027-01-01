defmodule StorefrontHost.Standalone do
  @moduledoc """
  Gate N3 (docs/roadmap.md): a standalone product delivered over HTTP to a
  buyer with no Biz-kit.

    * `offer/7`: what a home offers at start. Its membership is the one its
      certificate vouches for, and only if the certificate names this
      seller and this home's own key. Its package is built only if the home
      sells the release in standalone form and that membership is active
      (K1, H1). A durable home keeps a package built while it was active and
      reloads it after a lapse, so a sale already made keeps its download (S4).
    * `bundle/3`: what `POST /orders/:id/package` answers for a delivered
      order sold on a day the seller was a member, as V4 installs it: the
      package, a runtime licence made out to the entitlement's holder and
      issued on its date (so every download of an order is the same
      document), and the entitlement itself (`PackageCore.Wire`).
    * `check/3`: the buyer's check of a bundle, `PackageCore.install_wire/5`
      on it. The verifier page's `BizKitPackage.check` gives the same verdict
      on every shared vector (test/fixtures/package_vectors.json).
  """

  alias MembershipCore.Membership
  alias PackageCore.{Package, Wire}
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Demo, Durable, Feed, MemberCert}

  @type offer :: %{package: Package.t() | nil, membership: Membership.t() | nil}

  @spec offer(
          String.t(),
          binary(),
          String.t(),
          [String.t()],
          map() | nil,
          Date.t(),
          Path.t() | nil,
          %{String.t() => binary()}
        ) ::
          offer()
  def offer(
        seller,
        public,
        release,
        forms,
        cert,
        %Date{} = today,
        dir \\ nil,
        trust \\ Demo.trust()
      ) do
    membership = vouched(seller, public, cert, trust)
    standalone = "standalone" in forms

    package =
      case (standalone and membership) && build(release, membership, today) do
        %Package{} = built -> keep(built, dir)
        _ -> standalone && dir && kept(dir)
      end

    %{package: package || nil, membership: membership}
  end

  @doc """
  The bundle for a delivered entitlement: the package, the entitlement as
  sold, and a runtime licence signed now by `shop`'s current key under that
  key's own id. A sale made before the home rotated its key keeps its
  entitlement under the retired key, which the home still serves (K2).
  """
  @spec bundle(offer(), map(), EntitlementCore.Shop.t()) :: {:ok, map()} | {:error, :standalone}
  def bundle(
        %{package: %Package{} = package, membership: %Membership{} = m},
        entitlement_doc,
        %EntitlementCore.Shop{key_id: key_id, signer: sign}
      ) do
    with {:ok, e} <- Receipt.decode(entitlement_doc),
         true <- e.release == package.release["id"],
         true <- Membership.status(m, e.issued_on) != :lapsed do
      licence =
        PackageCore.issue_licence(package, e.id, e.holder, e.seller, e.issued_on, key_id, sign)

      {:ok,
       %{
         "package" => Wire.package(package),
         "licence" => Wire.licence(licence),
         "entitlement" => entitlement_doc
       }}
    else
      _ -> {:error, :standalone}
    end
  end

  def bundle(_offer, _entitlement_doc, _shop), do: {:error, :standalone}

  @spec check(term(), %{String.t() => binary()}, String.t()) ::
          {:ok, PackageCore.Installed.t()} | {:error, atom()}
  def check(%{} = bundle, keys, holder) do
    entitlement =
      case Receipt.decode(bundle["entitlement"]) do
        {:ok, e} -> e
        error -> error
      end

    PackageCore.install_wire(bundle["package"], bundle["licence"], entitlement, holder, keys)
  end

  def check(_bundle, _keys, _holder), do: {:error, :malformed}

  # The membership `cert` vouches for, when it is this seller's and this key's.
  defp vouched(seller, public, cert, trust) do
    fingerprint = Feed.fingerprint(public)

    case MemberCert.verify(cert || %{}, trust) do
      {:ok, %{actor: ^seller, fingerprint: ^fingerprint, membership: m}} -> m
      _ -> nil
    end
  end

  defp build(release, membership, today) do
    case PackageCore.build(
           Demo.release(release),
           Demo.manifest(release),
           Demo.pins(),
           Demo.available(),
           MembershipCore.admit({:network, :publish}, membership, today)
         ) do
      {:ok, package} -> package
      {:error, _} -> nil
    end
  end

  defp keep(package, nil), do: package
  defp keep(package, dir), do: tap(package, &Durable.keep_package!(dir, &1))

  defp kept(dir) do
    case Durable.package(dir) do
      {:ok, package} -> package
      {:error, _} -> nil
    end
  end
end
