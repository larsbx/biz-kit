defmodule StorefrontHost.VendorTest do
  @moduledoc """
  Contract tests for the vendor's key custody (gate N4,
  docs/n4-key-custody.md): a key generated outside the repository, the
  trust a buyer bootstraps from, certificates and revocation lists signed
  with it, and a buyer replacing its vendor trust.
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Feed, MemberCert, Peers, Revocations, Vendor}

  @actor "https://alpha.example/actor"
  @today ~D[2026-12-17]

  test "keygen/2 writes a private key file only the owner reads, and the public trust", %{
    tmp_dir: dir
  } do
    assert {:ok, %{key: path, trust: trust}} = Vendor.keygen(dir, "vendor-2027")
    assert path == Path.join(dir, "vendor-2027.key")
    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600

    assert {:ok, %{"vendor-2027" => public}} = Vendor.trust(trust)
    assert {:ok, %{key_id: "vendor-2027", public: ^public}} = Vendor.load(path)

    refute File.read!(trust) =~
             path |> Vendor.load() |> elem(1) |> Map.get(:seed) |> Base.encode64()
  end

  test "keygen/2 adds a second key to the trust and never overwrites one", %{tmp_dir: dir} do
    {:ok, _} = Vendor.keygen(dir, "v1")
    first = File.read!(Path.join(dir, "v1.key"))
    {:ok, %{trust: trust}} = Vendor.keygen(dir, "v2")

    assert {:ok, keys} = Vendor.trust(trust)
    assert Map.keys(keys) == ["v1", "v2"]
    assert {:error, :exists} = Vendor.keygen(dir, "v1")
    assert File.read!(Path.join(dir, "v1.key")) == first
    assert {:error, :key_id} = Vendor.keygen(dir, "../escape")
  end

  test "load/1 refuses a damaged key file", %{tmp_dir: dir} do
    path = Path.join(dir, "bad.key")

    for bytes <- ["", "{}", ~s({"schema":"biz-kit.vendor-key.v1","key_id":"x","seed":"short"})] do
      File.write!(path, bytes)
      assert {:error, :malformed} = Vendor.load(path)
    end
  end

  test "a certificate and a revocation list signed with the custody key verify under its trust alone",
       %{tmp_dir: dir} do
    {:ok, %{key: key, trust: trust}} = Vendor.keygen(dir, "v1")
    {:ok, trust} = Vendor.trust(trust)
    {:ok, vendor} = Vendor.load(key)
    seller = Demo.keypair()

    cert =
      Vendor.certify(vendor, @actor, Feed.fingerprint(seller.public), ~D[2027-12-31], 14, @today)

    assert {:ok, %{actor: @actor, issued_on: @today}} = MemberCert.verify(cert, trust)
    assert {:error, :forged} = MemberCert.verify(cert, Demo.trust())

    list = Vendor.revoke(vendor, 1, [{@actor, @today}], @today)
    assert {:ok, %{seq: 1}} = Revocations.verify(list, trust)
    assert {:error, :forged} = Revocations.verify(list, Demo.trust())
  end

  test "a buyer replacing its vendor trust holds no membership vouched under it until it syncs again",
       %{tmp_dir: dir} do
    {:ok, %{key: key, trust: trust}} = Vendor.keygen(dir, "v1")
    {:ok, trust} = Vendor.trust(trust)
    {:ok, vendor} = Vendor.load(key)
    seller = Demo.keypair()
    store = Demo.published(seller, @actor, "bakery")

    cert =
      Vendor.certify(vendor, @actor, Feed.fingerprint(seller.public), ~D[2027-12-31], 14, @today)

    keys = %{"demo-1" => Base.encode64(seller.public)}

    {:ok, home} =
      Peers.follow_member(Peers.new("Beta Home", trust), @actor, "http://a", keys, cert, @today)

    {:ok, home} =
      Peers.ingest(
        home,
        @actor,
        Feed.document(store, @actor, 1, Demo.signer(seller), cert),
        @today
      )

    assert [_] = Peers.listings(home, @today)

    # The vendor key is withdrawn: nothing it vouched for counts any more.
    withdrawn = Peers.trust(home, Demo.trust())
    assert [] = Peers.listings(withdrawn, @today)

    assert {:error, :forged} =
             Peers.ingest(
               withdrawn,
               @actor,
               Feed.document(store, @actor, 2, Demo.signer(seller), cert),
               @today
             )

    # A rotated vendor key: the buyer trusts both, and the seller's next feed restores it.
    {:ok, %{trust: both}} = Vendor.keygen(dir, "v2")
    {:ok, both} = Vendor.trust(both)
    rotated = Peers.trust(home, both)
    assert [] = Peers.listings(rotated, @today)

    {:ok, rotated} =
      Peers.ingest(
        rotated,
        @actor,
        Feed.document(store, @actor, 2, Demo.signer(seller), cert),
        @today
      )

    assert [_] = Peers.listings(rotated, @today)
  end

  @moduletag :tmp_dir
end
