defmodule StorefrontHost.RevocationsTest do
  @moduledoc """
  Contract tests for early revocation (owner decision D3,
  formal/quint/obligations/storefront_host_revocation.qnt): the vendor's
  signed revocation list (`StorefrontHost.Revocations`) and rules R1-R3 of
  a buyer home (`StorefrontHost.Peers`).
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Feed, Peers, Revocations}

  @today ~D[2026-12-17]
  @actor "https://alpha.example/actor"
  @other "https://beta.example/actor"

  defp list(seq, entries, on \\ @today), do: Demo.revocations(seq, entries, on)

  describe "Revocations" do
    test "verifies a list signed by a trusted vendor key, entries sorted" do
      doc = list(2, [{@other, ~D[2026-12-20]}, {@actor, @today}])

      assert {:ok, %{seq: 2, entries: entries}} = Revocations.verify(doc, Demo.trust())
      assert entries == %{@actor => @today, @other => ~D[2026-12-20]}
      assert Enum.map(doc["entries"], & &1["actor"]) == [@actor, @other]
      assert Revocations.revoked?(entries, @actor, @today)
      refute Revocations.revoked?(entries, @actor, Date.add(@today, -1))
      refute Revocations.revoked?(entries, "https://gamma.example/actor", ~D[2099-01-01])
    end

    test "refuses an untrusted signer, any changed field and malformed documents" do
      doc = list(2, [{@actor, @today}])

      rogue =
        Revocations.issue(
          2,
          [{@actor, @today}],
          @today,
          "biz-kit-demo-vendor",
          Demo.signer(Demo.keypair())
        )

      assert {:error, :forged} = Revocations.verify(doc, %{})
      assert {:error, :tampered} = Revocations.verify(rogue, Demo.trust())

      for changed <- [
            %{doc | "seq" => 3},
            %{doc | "issued_on" => "2026-12-18"},
            %{doc | "entries" => [%{"actor" => @actor, "from" => "2026-12-18"}]},
            %{doc | "entries" => []}
          ] do
        assert {:error, :tampered} = Revocations.verify(changed, Demo.trust())
      end

      for bad <- [
            nil,
            %{},
            Map.delete(doc, "seq"),
            %{doc | "seq" => 0},
            %{doc | "seq" => "2"},
            %{doc | "entries" => [%{"actor" => @actor, "from" => "someday"}]},
            %{
              doc
              | "entries" => [
                  %{"actor" => @actor, "from" => "2026-12-17"},
                  %{"actor" => @actor, "from" => "2026-12-17"}
                ]
            },
            Map.put(doc, "extra", 1),
            %{doc | "issued_on" => %{}},
            %{doc | "signature" => [1]},
            %{doc | "entries" => [%{"actor" => @actor, "from" => %{}}]},
            %{doc | "entries" => ["not an entry"]},
            %{doc | "entries" => "none"}
          ] do
        assert {:error, :malformed} = Revocations.verify(bad, Demo.trust())
      end
    end
  end

  describe "a buyer home" do
    setup do
      pair = Demo.keypair()
      store = Demo.published(pair, @actor, "bakery")
      member = Demo.member(@actor, pair.public, ~D[2027-12-31], ~D[2026-12-01])
      feed = &Feed.document(store, @actor, &1, Demo.signer(pair), member)
      keys = %{"demo-1" => Base.encode64(pair.public)}

      {:ok, home} =
        Peers.follow_member(
          Peers.new("Beta Home", Demo.trust()),
          @actor,
          "http://a",
          keys,
          member,
          ~D[2026-12-01]
        )

      {:ok, home} = Peers.ingest(home, @actor, feed.(1), ~D[2026-12-01])
      %{home: home, store: store, feed: feed, keys: keys, member: member}
    end

    defp sold(store, on) do
      {:ok, store} = StorefrontCore.checkout(store, "bakery", "Beta Home", "o-#{on}", "tok")
      {store, :captured} = StorefrontCore.pay(store, "o-#{on}", on)
      {:ok, doc} = StorefrontCore.deliver(store, "o-#{on}", "tok")
      doc
    end

    test "R1: holds only a trusted list numbered above the held one", %{home: home} do
      assert {:ok, home} = Peers.learn(home, list(2, [{@actor, @today}]))
      assert Peers.revocations(home).seq == 2

      assert {:error, :stale} = Peers.learn(home, list(2, []))
      assert {:error, :stale} = Peers.learn(home, list(1, []))
      assert {:error, :forged} = Peers.learn(home, %{list(3, []) | "key_id" => "unknown"})
      assert {:ok, newer} = Peers.learn(home, list(3, [{@actor, @today}, {@other, @today}]))
      assert map_size(Peers.revocations(newer).entries) == 2
    end

    test "R2: from the revocation's day, no listing, feed or follow", %{
      home: home,
      feed: feed,
      keys: keys,
      member: member
    } do
      {:ok, home} = Peers.learn(home, list(1, [{@actor, @today}]))

      assert [%{release: "bakery"}] = Peers.listings(home, Date.add(@today, -1))
      assert [] = Peers.listings(home, @today)
      assert {:ok, _} = Peers.ingest(home, @actor, feed.(2), Date.add(@today, -1))
      assert {:error, :revoked} = Peers.ingest(home, @actor, feed.(2), @today)

      fresh = Peers.new("Gamma Home", Demo.trust())
      {:ok, fresh} = Peers.learn(fresh, list(1, [{@actor, @today}]))

      assert {:error, :revoked} =
               Peers.follow_member(fresh, @actor, "http://a", keys, member, @today)
    end

    test "R3: an entitlement dated before the revocation installs; one dated on or after it does not",
         %{home: home, store: store} do
      before = sold(store, Date.add(@today, -1))
      on = sold(store, @today)
      {:ok, home} = Peers.learn(home, list(1, [{@actor, @today}]))

      later = Date.add(@today, 30)
      assert {:ok, installed} = Peers.accept(home, @actor, "bakery", before, later)
      assert [%{release: "bakery"}] = Peers.installed(installed)
      assert {:error, :revoked} = Peers.accept(home, @actor, "bakery", on, later)
    end

    test "S4: a revocation learned later removes no install", %{home: home, store: store} do
      {:ok, home} = Peers.accept(home, @actor, "bakery", sold(store, @today), @today)
      {:ok, home} = Peers.learn(home, list(1, [{@actor, ~D[2026-12-01]}]))
      assert [%{release: "bakery"}] = Peers.installed(home)
    end

    test "a home saved before revocations existed restores with none held", %{
      home: home,
      tmp_dir: dir
    } do
      path = Path.join(dir, "old.state")
      old = home |> Map.from_struct() |> Map.delete(:revocations) |> Map.put(:__struct__, Peers)
      File.write!(path, :erlang.term_to_binary(old))
      assert {:ok, restored} = Peers.restore(path)
      assert Peers.revocations(restored) == %{seq: 0, entries: %{}}
    end
  end

  @moduletag :tmp_dir
end
