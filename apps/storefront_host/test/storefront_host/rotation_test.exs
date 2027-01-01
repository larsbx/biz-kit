defmodule StorefrontHost.RotationTest do
  @moduledoc """
  Contract tests for replacing a seller home's signing key (gate N4,
  formal/quint/obligations/storefront_host_rotation.qnt): rules K1-K2 of a
  buyer home (`StorefrontHost.Peers`), and the seller's side in
  `StorefrontHost.Durable`.
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Durable, Feed, MemberCert, Peers}

  @actor "https://alpha.example/actor"
  @d0 ~D[2026-12-01]
  @d1 ~D[2026-12-10]
  @paid ~D[2027-12-31]

  defp key(id), do: Map.put(Demo.keypair(), :id, id)
  defp store(pair), do: Demo.published(pair, @actor, "bakery")
  defp cert(pair, on), do: Demo.member(@actor, pair.public, @paid, on)
  defp keys(pairs), do: Map.new(pairs, &{&1.id, Base.encode64(&1.public)})

  defp checkpoint(pairs, on, paid \\ @paid) do
    rows =
      pairs
      |> Enum.with_index(1)
      |> Enum.map(fn {pair, epoch} -> [epoch, pair.id, Feed.fingerprint(pair.public)] end)

    member = Demo.member(@actor, List.last(pairs).public, paid, on)
    {:ok, doc} = MemberCert.checkpoint(member, rows, Demo.signer(Demo.vendor()))
    doc
  end

  defp feed(pair, seq, member),
    do: Feed.document(store(pair), @actor, seq, Demo.signer(pair), member)

  defp sold(pair, on, order) do
    {:ok, store} = StorefrontCore.checkout(store(pair), "bakery", "Beta Home", order, "tok")
    {store, :captured} = StorefrontCore.pay(store, order, on)
    {:ok, doc} = StorefrontCore.deliver(store, order, "tok")
    doc
  end

  setup do
    old = key("demo-1")
    new = key("key-2")
    member = cert(old, @d0)

    {:ok, home} =
      Peers.follow_member(
        Peers.new("Beta Home", Demo.trust()),
        @actor,
        "http://a",
        keys([old]),
        member,
        @d0
      )

    {:ok, home} = Peers.ingest(home, @actor, feed(old, 1, member), @d0)
    %{home: home, old: old, new: new}
  end

  # K1, the only way the pin moves: a feed under an unpinned key, with the
  # seller's keys and a vendor certificate for that key.
  defp rotated(home, pair, seq, member, on, served \\ nil),
    do: Peers.rotate(home, @actor, keys(served || [pair]), feed(pair, seq, member), on)

  test "K1: a feed under a new key is not ingested; it moves the pin on a vendor certificate",
       %{home: home, old: old, new: new} do
    assert {:error, :rotated} = Peers.ingest(home, @actor, feed(new, 2, cert(new, @d1)), @d1)

    assert {:error, :history_required} = rotated(home, new, 2, cert(new, @d1), @d1)
    signed = checkpoint([old, new], @d1)
    assert {:ok, moved} = rotated(home, new, 2, signed, @d1, [old, new])
    assert {"key-2", new.public} == Peers.pinned(moved, @actor)
    assert [%{release: "bakery"}] = Peers.listings(moved, @d1)
    assert {:ok, _} = Peers.ingest(moved, @actor, feed(new, 3, nil), @d1)
  end

  test "K1: refuses a key with no certificate, one for another key or actor, or an untrusted one",
       %{home: home, old: old, new: new} do
    other = Demo.keypair()

    rogue =
      MemberCert.issue(
        @actor,
        Feed.fingerprint(new.public),
        @paid,
        14,
        @d1,
        "biz-kit-demo-vendor",
        Demo.signer(Demo.keypair())
      )

    assert {:error, :uncertified} = rotated(home, new, 2, nil, @d1)
    assert {:error, :fingerprint} = rotated(home, new, 2, cert(other, @d1), @d1)
    assert {:error, :fingerprint} = rotated(home, new, 2, cert(old, @d1), @d1)

    assert {:error, :wrong_actor} =
             rotated(
               home,
               new,
               2,
               Demo.member("https://x.example/actor", new.public, @paid, @d1),
               @d1
             )

    assert {:error, :tampered} = rotated(home, new, 2, rogue, @d1)
    assert {:error, :rotated} == Peers.ingest(home, @actor, feed(new, 2, cert(new, @d1)), @d1)
  end

  test "K1: refuses a feed not signed by the served key, and a certificate older than the pin's",
       %{home: home, old: old, new: new} do
    forged = %{feed(new, 2, checkpoint([old, new], @d1)) | "seq" => 5}
    assert {:error, :tampered} = Peers.rotate(home, @actor, keys([new]), forged, @d1)
    assert {:error, :stale_cert} = rotated(home, new, 2, cert(new, Date.add(@d0, -1)), @d1)

    assert {:error, :not_followed} =
             Peers.rotate(
               Peers.new("x", Demo.trust()),
               @actor,
               keys([new]),
               feed(new, 1, cert(new, @d1)),
               @d1
             )
  end

  test "K1: a key the pin left never takes it back, under any id", %{
    home: home,
    old: old,
    new: new
  } do
    {:ok, moved} = rotated(home, new, 2, checkpoint([old, new], @d1), @d1)

    # The old key, stolen, with the vendor's genuine (older) certificate or a
    # fresh one, under its own id or another.
    assert {:error, :retired} = rotated(moved, old, 3, cert(old, @d1), @d1)
    assert {:error, :retired} = rotated(moved, %{old | id: "other"}, 3, cert(old, @d1), @d1)
    assert {:error, :retired} = Peers.ingest(moved, @actor, feed(old, 3, nil), @d1)
  end

  test "K1: a revoked or lapsed seller cannot move its pin", %{home: home, old: old, new: new} do
    {:ok, revoked} = Peers.learn(home, Demo.revocations(1, [{@actor, @d1}]))
    assert {:error, :revoked} = rotated(revoked, new, 2, checkpoint([old, new], @d1), @d1)

    lapsed = checkpoint([old, new], @d1, @d0)
    assert {:error, :not_member} = rotated(home, new, 2, lapsed, Date.add(@d1, 30))
  end

  test "K2: what was bought under the old key installs after the move; the new key's sales too",
       %{home: home, old: old, new: new} do
    before = sold(old, @d0, "o-1")
    same_day = sold(old, @d1, "o-2")
    after_move = sold(old, Date.add(@d1, 1), "o-3")
    under_new = sold(new, @d1, "o-4")

    {:ok, home} = Peers.remember(home, @actor, "bakery", before, @d0)
    {:ok, home} = Peers.remember(home, @actor, "bakery", same_day, @d1)
    assert Peers.installed(home) == []
    {:ok, moved} = rotated(home, new, 2, checkpoint([old, new], @d1), @d1)
    later = Date.add(@d1, 5)

    assert {:ok, h} = Peers.accept(moved, @actor, "bakery", before, later)
    assert {:ok, h} = Peers.accept(h, @actor, "bakery", same_day, later)
    assert {:ok, h} = Peers.accept(h, @actor, "bakery", under_new, later)
    assert [_] = Peers.installed(h)

    assert {:error, :retired} = Peers.accept(moved, @actor, "bakery", after_move, later)
    assert {:error, :rotated} = Peers.accept(home, @actor, "bakery", under_new, later)
  end

  test "K2: a stolen retired key cannot create evidence, even for an installed release", c do
    doc = sold(c.old, @d1, "paid")
    {:ok, paid} = Peers.accept(c.home, @actor, "bakery", doc, @d1)
    signed = checkpoint([c.old, c.new], @d1)
    {:ok, moved} = rotated(paid, c.new, 2, signed, @d1)

    for unseen <- [
          sold(c.old, @d1, "other"),
          sold(c.old, @d0, "paid"),
          %{doc | "signature" => sold(c.old, @d0, "different")["signature"]}
        ] do
      assert {:error, :retired} = Peers.accept(moved, @actor, "bakery", unseen, @d1)
    end

    assert {:ok, ^moved} = Peers.accept(moved, @actor, "bakery", doc, @d1)
    assert Peers.purchase_key(moved, @actor, "bakery", doc) == {c.old.id, c.old.public}
  end

  test "K1: skip two epochs, restart, refuse genuine stale certificates and aliases", c do
    a = key("middle-a")
    b = key("middle-b")
    all = [c.old, a, b, c.new]
    head = checkpoint(all, @d1)
    {:ok, moved} = rotated(c.home, c.new, 2, head, @d1)
    path = Path.join(c.tmp_dir, "peers.state")
    :ok = Peers.save!(moved, path)
    assert {:ok, ^moved} = Peers.restore(path)
    assert moved.peers[@actor].history == head["history"]

    for {k, i} <- [{a, 2}, {b, 3}] do
      genuine = checkpoint(Enum.take(all, i), @d1)
      assert {:error, :retired} = rotated(moved, k, 99, genuine, @d1)
      assert {:error, :retired} = rotated(moved, %{k | id: "alias"}, 99, genuine, @d1)
      assert {:error, :retired} = Peers.ingest(moved, @actor, feed(k, 99, genuine), @d1)
      assert {:error, :retired} = Peers.accept(moved, @actor, "bakery", sold(k, @d1, "x"), @d1)
    end

    # A partition can hide b and the head. A genuine shorter prefix is
    # locally admissible until the buyer learns the extension.
    {:ok, lagging} = rotated(c.home, a, 2, checkpoint([c.old, a], @d1), @d1)
    assert {:ok, _} = Peers.accept(lagging, @actor, "bakery", sold(a, @d1, "x"), @d1)
    assert {:ok, _} = rotated(lagging, c.new, 3, head, @d1)
  end

  test "K1: no fork, downgrade, gap, id substitution or reset by re-follow", c do
    middle = key("middle")
    head = checkpoint([c.old, middle, c.new], @d1)
    {:ok, moved} = rotated(c.home, c.new, 2, head, @d1)
    later = key("later")
    fork = checkpoint([c.old, key("other"), c.new, later], @d1)
    assert {:error, :history} = rotated(moved, later, 3, fork, @d1)
    assert {:error, :history} = rotated(c.home, c.new, 2, %{head | "epoch" => 4}, @d1)

    tampered = put_in(head, ["history", Access.at(1), Access.at(1)], "different")
    assert {:error, :tampered} = rotated(c.home, c.new, 2, tampered, @d1)
    assert {:error, :key_id} = rotated(c.home, %{c.new | id: "alias"}, 2, head, @d1)
    assert {:error, :stale} = rotated(c.home, c.new, 1, head, @d1)
    assert {:error, :future_cert} = rotated(c.home, c.new, 2, head, @d0)
    assert {:error, :history} = rotated(c.home, c.new, 2, checkpoint([c.new], @d1), @d1)

    for bad <- [
          Map.put(head, "extra", true),
          Map.put(head, "epoch", 3.0),
          Map.update!(head, "history", &List.delete_at(&1, 1)),
          put_in(head, ["history", Access.at(1), Access.at(0)], 3),
          put_in(head, ["history", Access.at(1), Access.at(1)], c.old.id),
          put_in(head, ["history", Access.at(1), Access.at(2)], Feed.fingerprint(c.old.public))
        ] do
      assert {:error, _} = MemberCert.verify(bad, Demo.trust())
    end

    replaced = Peers.trust(moved, Demo.trust())
    stripped = feed(c.new, 3, head["member"])
    assert {:error, :history_required} = Peers.ingest(replaced, @actor, stripped, @d1)
    other = checkpoint([c.old, key("fork"), c.new], @d1)
    assert {:error, :history} = Peers.ingest(replaced, @actor, feed(c.new, 3, other), @d1)
    assert {:ok, _} = Peers.ingest(replaced, @actor, feed(c.new, 3, head), @d1)

    for home <- [moved, Peers.unfollow(moved, @actor)] do
      keys = keys([c.old])
      fp = Feed.fingerprint(c.old.public)
      assert {:error, _} = Peers.follow(home, @actor, "http://a", keys, fp)
      old = cert(c.old, @d0)
      assert {:error, _} = Peers.follow_member(home, @actor, "http://a", keys, old, @d1)
    end
  end

  test "K1: a fresh follow and a re-subscription retain the complete prefix", c do
    middle = key("middle")
    signed = checkpoint([c.old, middle, c.new], @d1)

    for buyer <- [Peers.new("Beta Home", Demo.trust()), Peers.unfollow(c.home, @actor)] do
      assert {:ok, home} =
               Peers.follow_member(buyer, @actor, "http://a", keys([c.new]), signed, @d1)

      assert home.peers[@actor].history == signed["history"]
      assert Peers.listings(home, @d1) == []
      assert {:error, :retired} = rotated(home, middle, 7, cert(middle, @d1), @d1)
    end
  end

  test "K2: deferred evidence survives restart, withdrawal and delisting", c do
    doc = sold(c.old, @d1, "paid")
    {:ok, saved} = Peers.remember(c.home, @actor, "bakery", doc, @d1)
    head = checkpoint([c.old, c.new], @d1)
    {:ok, moved} = rotated(saved, c.new, 2, head, @d1)
    path = Path.join(c.tmp_dir, "buyer.state")
    :ok = Peers.save!(moved, path)
    {:ok, restored} = Peers.restore(path)
    buyer = Peers.unfollow(restored, @actor)

    {:ok, empty} = Peers.follow_member(buyer, @actor, "http://a", keys([c.new]), head, @d1)
    assert {:error, :stale} = Peers.ingest(empty, @actor, feed(c.new, 2, head), @d1)
    withdrawn = Peers.trust(empty, %{})
    assert {:ok, replay} = Peers.accept(withdrawn, @actor, "bakery", doc, @d1)
    assert [_] = Peers.installed(replay)
    {:ok, revoked} = Peers.learn(empty, Demo.revocations(1, [{@actor, @d1}]))
    assert {:error, :revoked} = Peers.accept(revoked, @actor, "bakery", doc, @d1)
  end

  test "S4: moving the pin removes no install", %{home: home, old: old, new: new} do
    {:ok, home} = Peers.accept(home, @actor, "bakery", sold(old, @d0, "o-1"), @d0)
    {:ok, moved} = rotated(home, new, 2, checkpoint([old, new], @d1), @d1)
    assert Peers.installed(moved) == Peers.installed(home)
  end

  test "a home saved before rotation existed restores and still installs", %{
    home: home,
    old: old,
    tmp_dir: dir
  } do
    path = Path.join(dir, "old.state")

    old_peer = home.peers[@actor] |> Map.drop([:pinned_on, :retired, :history])
    legacy = put_in(home.peers[@actor], old_peer) |> Map.drop([:anchors, :purchases])
    File.write!(path, :erlang.term_to_binary(legacy))
    assert {:ok, restored} = Peers.restore(path)
    assert {:ok, _} = Peers.accept(restored, @actor, "bakery", sold(old, @d0, "o-1"), @d0)
  end

  describe "a seller home's directory" do
    test "rotate!/1 replaces the key, keeps the old public key served, and signs anew",
         %{tmp_dir: dir} do
      {:ok, %{pair: first}} = Durable.open(dir, &Demo.published(&1, @actor, "bakery"))
      before = Durable.store!(dir, first)

      assert {:ok, second} = Durable.rotate!(dir)
      assert second.public != first.public
      assert second.id != Map.get(first, :id, "demo-1")

      {:ok, %{pair: reopened, store: store}} = Durable.open(dir, fn _ -> flunk("reseeded") end)
      assert reopened == second

      assert StorefrontCore.keys(store) ==
               Map.put(StorefrontCore.keys(before), second.id, second.public)

      assert store.shop.key_id == second.id

      {:ok, store} = StorefrontCore.checkout(store, "bakery", "Beta Home", "o-1", "tok")
      {store, :captured} = StorefrontCore.pay(store, "o-1", @d1)
      {:ok, doc} = StorefrontCore.deliver(store, "o-1", "tok")
      assert doc["key_id"] == second.id

      assert :ok =
               StorefrontCore.Receipt.verify(
                 doc,
                 "Beta Home",
                 doc["lock"],
                 StorefrontCore.keys(store)
               )

      assert Feed.document(store, @actor, 1, Demo.signer(second))["key_id"] == second.id
      assert File.stat!(Path.join(dir, "key.bin")).mode |> Bitwise.band(0o777) == 0o600
    end

    test "rotate!/1 refuses a directory with no home", %{tmp_dir: dir} do
      assert {:error, :enoent} = Durable.rotate!(Path.join(dir, "none"))
    end

    test "a home whose key was lost will not start, and rotate!/1 recovers it with its sales",
         %{tmp_dir: dir} do
      {:ok, %{pair: first}} = Durable.open(dir, &Demo.published(&1, @actor, "bakery"))
      File.rm!(Path.join(dir, "key.bin"))

      assert {:error, :no_key} = Durable.open(dir, fn _ -> flunk("reseeded") end)
      refute File.exists?(Path.join(dir, "key.bin"))

      assert {:ok, second} = Durable.rotate!(dir)
      assert second.public != first.public
      {:ok, %{store: store}} = Durable.open(dir, fn _ -> flunk("reseeded") end)
      assert Map.keys(StorefrontCore.keys(store)) == [second.id]
      assert [%{release: "bakery"}] = StorefrontCore.catalogue(store)
    end
  end

  @moduletag :tmp_dir
end
