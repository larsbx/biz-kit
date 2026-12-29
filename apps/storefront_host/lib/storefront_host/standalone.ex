defmodule StorefrontHost.Standalone do
  @moduledoc """
  Gate N3 (docs/roadmap.md): a standalone product delivered over HTTP to a
  buyer with no Biz-kit.

    * `build/4`: a home's package of its release, built at start only if it
      sells the release in standalone form and its membership certificate is
      active (K1, H1). The same package goes to every buyer.
    * `bundle/3`: what `POST /orders/:id/package` answers for a delivered
      order: the package, a runtime licence made out to the entitlement's
      holder and issued on its date (so every download of an order is the
      same document), and the entitlement itself (`PackageCore.Wire`).
    * `check/3`: the buyer's check of a bundle, `PackageCore.install_wire/5`
      on it. The verifier page's `BizKitPackage.check` gives the same verdict
      on every shared vector (test/fixtures/package_vectors.json).

  A sale already made keeps its download whatever the seller's membership
  later does (S4): the package is built once, when the home starts.
  """

  alias PackageCore.Wire
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Demo, MemberCert}

  @spec build(String.t(), [String.t()], map() | nil, Date.t()) :: PackageCore.Package.t() | nil
  def build(release, forms, cert, %Date{} = today) do
    with true <- "standalone" in forms,
         {:ok, %{membership: membership}} <- MemberCert.verify(cert || %{}, Demo.trust()),
         {:ok, package} <-
           PackageCore.build(
             Demo.release(release),
             Demo.manifest(release),
             Demo.pins(),
             Demo.available(),
             MembershipCore.admit({:network, :publish}, membership, today)
           ) do
      package
    else
      _ -> nil
    end
  end

  @spec bundle(PackageCore.Package.t() | nil, map(), (binary() -> binary())) ::
          {:ok, map()} | {:error, :standalone}
  def bundle(package, entitlement_doc, sign) do
    with %PackageCore.Package{} <- package,
         {:ok, e} <- Receipt.decode(entitlement_doc),
         true <- e.release == package.release["id"] do
      licence =
        PackageCore.issue_licence(package, e.id, e.holder, e.seller, e.issued_on, e.key_id, sign)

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
end
