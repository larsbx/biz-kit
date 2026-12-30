defmodule StorefrontHost.PeersTest do
  @moduledoc """
  Contract tests for phase C4 (formal/quint/obligations/storefront_host_federation.qnt):
  a seller's signed feed (`StorefrontHost.Feed`) and a buyer home's view of
  the peers it follows (`StorefrontHost.Peers`), rules F1-F5. Each feed
  carries a demo membership certificate; the membership rules V1-V5 are
  tested in member_cert_test.exs.
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Feed, Peers}

  @today ~D[2026-12-17]
  @actor "https://alpha.example/actor"

  setup do
    pair = Demo.keypair()
    store = Demo.published(pair, @actor, "bakery")
    member = Demo.member(@actor, pair.public, ~D[2027-12-31], @today)
    feed = Feed.document(store, @actor, 5, Demo.signer(pair), member)
    keys = %{"demo-1" => Base.encode64(pair.public)}

    {:ok, peers} =
      Peers.follow(
        Peers.new("Beta Home", Demo.cooperative_keys()),
        @actor,
        "http://a",
        keys,
        Feed.fingerprint(pair.public)
      )

    %{pair: pair, store: store, feed: feed, keys: keys, peers: peers}
  end

  defp buy(store, holder) do
    {:ok, store} = StorefrontCore.checkout(store, "bakery", holder, "o-1", "tok")
    {store, :captured} = StorefrontCore.pay(store, "o-1", @today)
    {:ok, doc} = StorefrontCore.deliver(store, "o-1", "tok")
    doc
  end

  defp tamper(feed, f), do: Map.update!(feed, "listings", fn [l] -> [f.(l)] end)

  describe "Feed" do
    test "lists the store's shown pages, signed", %{feed: feed, pair: pair} do
      assert %{"schema" => "biz-kit.feed.v1", "actor" => @actor, "seq" => 5, "key_id" => "demo-1"} =
               feed

      assert [%{"release" => "bakery", "lock" => lock, "stage" => 0, "unreviewed" => true}] =
               feed["listings"]

      assert lock == Demo.fingerprint("bakery")
      assert Feed.verify(feed, %{"demo-1" => pair.public}) == :ok
    end

    test "any changed field breaks the signature", %{feed: feed, pair: pair} do
      keys = %{"demo-1" => pair.public}

      for changed <- [
            %{feed | "seq" => 6},
            %{feed | "actor" => "https://mallory.example/actor"},
            tamper(feed, &%{&1 | "lock" => String.duplicate("0", 64)}),
            tamper(feed, &%{&1 | "total" => 1}),
            tamper(feed, &%{&1 | "unreviewed" => false})
          ] do
        assert Feed.verify(changed, keys) == {:error, :tampered}
      end
    end

    test "a malformed feed is refused", %{pair: pair} do
      assert Feed.verify(%{"schema" => "other"}, %{"demo-1" => pair.public}) ==
               {:error, :malformed}
    end
  end

  describe "F1 follow" do
    test "pins the key whose fingerprint was given out of band", %{peers: peers, pair: pair} do
      assert Peers.pinned(peers, @actor) == {"demo-1", pair.public}
    end

    test "refuses keys that do not match the fingerprint", %{keys: keys} do
      other = Demo.keypair()

      assert Peers.follow(
               Peers.new("Beta Home", Demo.cooperative_keys()),
               @actor,
               "http://a",
               keys,
               Feed.fingerprint(other.public)
             ) ==
               {:error, :fingerprint}
    end

    test "an unfollowed actor's feed is refused", %{feed: feed} do
      assert Peers.ingest(Peers.new("Beta Home", Demo.cooperative_keys()), @actor, feed, @today) ==
               {:error, :not_followed}
    end
  end

  describe "F2, F3 ingest" do
    test "shows the listings of an accepted feed", %{peers: peers, feed: feed} do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)

      assert [%{actor: @actor, url: "http://a", release: "bakery", total: total}] =
               Peers.listings(peers, @today)

      assert total == hd(feed["listings"])["total"]
    end

    test "a feed signed by another key is refused and changes nothing", %{
      peers: peers,
      store: store
    } do
      forged = Feed.document(store, @actor, 9, Demo.signer(Demo.keypair()))
      assert Peers.ingest(peers, @actor, forged, @today) == {:error, :tampered}
      assert Peers.listings(peers, @today) == []
    end

    test "a feed naming another actor is refused", %{peers: peers, pair: pair, store: store} do
      other = Feed.document(store, "https://mallory.example/actor", 9, Demo.signer(pair))
      assert Peers.ingest(peers, @actor, other, @today) == {:error, :wrong_actor}
    end

    test "an older or equal feed never replaces a newer one", %{
      peers: peers,
      pair: pair,
      store: store,
      feed: feed
    } do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)
      assert Peers.ingest(peers, @actor, feed, @today) == {:error, :stale}

      assert Peers.ingest(
               peers,
               @actor,
               Feed.document(store, @actor, 4, Demo.signer(pair)),
               @today
             ) ==
               {:error, :stale}

      assert {:ok, _} =
               Peers.ingest(
                 peers,
                 @actor,
                 Feed.document(store, @actor, 6, Demo.signer(pair)),
                 @today
               )
    end
  end

  describe "F4 accept" do
    setup %{peers: peers, feed: feed} do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)
      %{peers: peers}
    end

    test "installs an entitlement made out to this home under the pinned key", %{
      peers: peers,
      store: store
    } do
      {:ok, peers} = Peers.accept(peers, @actor, "bakery", buy(store, "Beta Home"), @today)
      assert [%{actor: @actor, release: "bakery", lock: lock}] = Peers.installed(peers)
      assert lock == Demo.fingerprint("bakery")
    end

    test "refuses another holder's entitlement", %{peers: peers, store: store} do
      assert Peers.accept(peers, @actor, "bakery", buy(store, "Mallory Home"), @today) ==
               {:error, :wrong_holder}
    end

    test "refuses an entitlement signed by another key", %{peers: peers} do
      other = Demo.published(Demo.keypair(), @actor, "bakery")

      assert Peers.accept(peers, @actor, "bakery", buy(other, "Beta Home"), @today) ==
               {:error, :tampered}

      assert Peers.installed(peers) == []
    end

    test "refuses a release the accepted feed did not list", %{peers: peers, store: store} do
      assert Peers.accept(peers, @actor, "school", buy(store, "Beta Home"), @today) ==
               {:error, :not_listed}
    end

    test "refuses an entitlement whose lock is not the listed lock", %{peers: peers, pair: pair} do
      other = Demo.published(pair, @actor, "school")
      {:ok, s} = StorefrontCore.checkout(other, "school", "Beta Home", "o-2", "t")
      {s, :captured} = StorefrontCore.pay(s, "o-2", @today)
      {:ok, school} = StorefrontCore.deliver(s, "o-2", "t")
      assert Peers.accept(peers, @actor, "bakery", school, @today) == {:error, :lock_mismatch}
    end

    test "refuses before following", %{store: store} do
      assert Peers.accept(
               Peers.new("Beta Home", Demo.cooperative_keys()),
               @actor,
               "bakery",
               buy(store, "Beta Home"),
               @today
             ) ==
               {:error, :not_followed}
    end
  end

  describe "F5" do
    test "unfollowing keeps every install and drops the peer's listings", %{
      peers: peers,
      feed: feed,
      store: store
    } do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)
      {:ok, peers} = Peers.accept(peers, @actor, "bakery", buy(store, "Beta Home"), @today)
      peers = Peers.unfollow(peers, @actor)
      assert Peers.listings(peers, @today) == []
      assert [%{release: "bakery"}] = Peers.installed(peers)
      assert Peers.ingest(peers, @actor, feed, @today) == {:error, :not_followed}
    end

    @tag :tmp_dir
    test "state survives a save and restore", %{
      peers: peers,
      feed: feed,
      store: store,
      tmp_dir: dir
    } do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)
      {:ok, peers} = Peers.accept(peers, @actor, "bakery", buy(store, "Beta Home"), @today)
      path = Path.join(dir, "peers.state")
      :ok = Peers.save!(peers, path)
      assert Peers.restore(path) == {:ok, peers}
    end

    @tag :tmp_dir
    test "a home saved before cooperative membership keeps its installs, not its members",
         %{peers: peers, feed: feed, store: store, tmp_dir: dir} do
      {:ok, peers} = Peers.ingest(peers, @actor, feed, @today)
      {:ok, peers} = Peers.accept(peers, @actor, "bakery", buy(store, "Beta Home"), @today)
      assert [_] = Peers.listings(peers, @today)

      # The shape saved before this change: vendor keys under `trust`, and
      # memberships taken from vendor-signed certificates.
      legacy =
        peers
        |> Map.from_struct()
        |> Map.delete(:cooperative)
        |> Map.put(:trust, %{"vendor" => "key"})
        |> Map.put(:__struct__, Peers)

      path = Path.join(dir, "peers.state")
      File.write!(path, :erlang.term_to_binary(legacy))

      assert {:ok, restored} = Peers.restore(path)
      assert restored.cooperative == %{}
      assert Peers.installed(restored) == Peers.installed(peers)
      assert Peers.listings(restored, @today) == []

      assert Peers.accept(restored, @actor, "bakery", buy(store, "Beta Home"), @today) ==
               {:error, :not_member}
    end

    @tag :tmp_dir
    test "restore of nothing is an empty home", %{tmp_dir: dir} do
      assert Peers.restore(Path.join(dir, "none")) == {:error, :none}
    end
  end
end
