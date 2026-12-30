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

  @cooperative_key "biz-kit-demo-cooperative"
  @chapter "chapter-demo"

  def release, do: @release
  def seller, do: @seller
  def key_id, do: @key_id
  def price, do: @price

  @doc """
  The demo cooperative's key pair, from a fixed seed so that separately
  started homes agree on it: it signs the demo membership certificates
  (`StorefrontHost.MemberCert`) and is what `cooperative_keys/0` trusts. A
  public demo key, never a real cooperative's.
  """
  def cooperative do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519, :binary.copy(<<9>>, 32))
    %{public: public, private: private}
  end

  @doc "The cooperative keys a demo home trusts for membership: the demo cooperative's alone."
  def cooperative_keys, do: %{@cooperative_key => cooperative().public}

  @doc "The demo cooperative's chapter."
  def chapter, do: @chapter

  @doc """
  A demo membership certificate for `seller`, a business of the demo chapter
  whose home signs with `public`: issued from one confirmed member's record
  paid through `paid_through` with 14 days of grace, as the cooperative's Log
  would hold it, and signed by the demo cooperative.
  """
  def member(seller, public, paid_through, today \\ Date.utc_today()) do
    {:ok, cert} =
      StorefrontHost.MemberCert.issue(
        %{
          chapter: @chapter,
          entity: seller,
          actor: seller,
          fingerprint: StorefrontHost.Feed.fingerprint(public)
        },
        [%{state: :member, paid_through: paid_through, grace_days: 14}],
        today,
        @cooperative_key,
        signer(cooperative())
      )

    cert
  end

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
  def store(pair), do: published(pair, @seller, @release)

  @doc "`seller`'s store with `release` published as a truthful I0 extension, signing with `pair`."
  def published(pair, seller, release, forms \\ ["extension"]) do
    {:ok, store} =
      StorefrontCore.publish(
        store(pair, seller, [release]),
        listing(seller, release, forms),
        manifest(release),
        host(seller),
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

  @doc """
  Writes a sample install directory for `StorefrontHost.Install` (phase C0):
  a licence for the home "Demo Home" signed by a fresh vendor key and that
  key as `trust.json`; an entitlement to the demo release bought from the
  demo store and the store's keys as `keys.json`; and `install.json`, which
  names the home, the release line and the package's lock; and the demo
  cooperative's keys as `cooperative.json`. There is no `member.json`, so the
  home is lapsed until `member_file/2` writes one. Every key is fresh, so nothing here is a real
  licence.
  """
  def install_files(dir) do
    home = "Demo Home"
    {vendor, seller} = {keypair(), keypair()}
    vendor_key = "biz-kit-demo-vendor"

    certificate = %LicenceCore.Certificate{
      id: "demo-licence-1",
      licensee: home,
      line: 1,
      issued_on: ~D[2026-12-17],
      key_id: vendor_key,
      signature: <<>>
    }

    certificate = %{
      certificate
      | signature: signer(vendor).(LicenceCore.Certificate.payload(certificate))
    }

    {:ok, store} = StorefrontCore.checkout(store(seller), @release, home, "demo-order-1", "tok")
    {store, :captured} = StorefrontCore.pay(store, "demo-order-1", ~D[2026-12-17])
    {:ok, entitlement} = StorefrontCore.deliver(store, "demo-order-1", "tok")

    files = %{
      "licence.json" => StorefrontHost.Install.licence_document(certificate),
      "trust.json" => %{vendor_key => Base.encode64(vendor.public)},
      "entitlement.json" => entitlement,
      "keys.json" => %{@key_id => Base.encode64(seller.public)},
      "cooperative.json" => Map.new(cooperative_keys(), fn {id, k} -> {id, Base.encode64(k)} end),
      "install.json" => %{
        "home" => home,
        "line" => 1,
        "seller" => @seller,
        "lock" => fingerprint(@release)
      }
    }

    Enum.each(files, fn {name, doc} -> File.write!(Path.join(dir, name), Jason.encode!(doc)) end)
  end

  @doc """
  Writes `member.json` into the install directory `dir`: the demo
  cooperative's certificate for the home `install.json` names, as a business
  of the demo chapter paid through `paid_through`.
  """
  def member_file(dir, %Date{} = paid_through) do
    home =
      dir |> Path.join("install.json") |> File.read!() |> Jason.decode!() |> Map.fetch!("home")

    cert = member(home, keypair().public, paid_through, ~D[2026-12-17])
    File.write!(Path.join(dir, "member.json"), Jason.encode!(cert))
  end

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
