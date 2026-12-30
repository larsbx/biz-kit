defmodule StorefrontHost.MemberCertTest do
  @moduledoc """
  Contract tests for membership across homes
  (formal/quint/obligations/storefront_host_membership.qnt): a membership
  certificate signed by a cooperative key and issued only from the
  cooperative's membership records (`StorefrontHost.MemberCert`) and the
  buyer's rules V1-V5 in `StorefrontHost.Peers`.
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Feed, MemberCert, Peers}

  @actor "https://alpha.example/actor"
  @paid ~D[2027-01-31]
  @active ~D[2027-01-15]
  @grace ~D[2027-02-05]
  @lapsed ~D[2027-02-20]

  @chapter "chapter-1"

  setup do
    coop = Demo.keypair()
    seller = Demo.keypair()
    keys_ = %{"coop-1" => coop.public}
    cert = cert(coop, @actor, seller.public, @paid)
    keys = %{"demo-1" => Base.encode64(seller.public)}
    store = Demo.published(seller, @actor, "bakery")
    %{coop: coop, seller: seller, trust: keys_, cert: cert, keys: keys, store: store}
  end

  defp subject(actor, public),
    do: %{chapter: @chapter, entity: actor, actor: actor, fingerprint: Feed.fingerprint(public)}

  defp record(state, paid), do: %{state: state, paid_through: paid, grace_days: 14}

  defp cert(coop, actor, public, paid) do
    {:ok, cert} =
      MemberCert.issue(
        subject(actor, public),
        [record(:member, paid)],
        ~D[2026-12-17],
        "coop-1",
        Demo.signer(coop)
      )

    cert
  end

  # The bytes MemberCert signs, to test what verify refuses even when signed.
  defp resign_payload(doc),
    do:
      LicenceCore.Canonical.encode("biz-kit.member.v2", [
        doc["chapter"],
        doc["entity"],
        doc["actor"],
        doc["fingerprint"],
        doc["paid_through"],
        Integer.to_string(doc["grace_days"]),
        doc["issued_on"],
        doc["key_id"]
      ])

  defp feed(c, seq, store, cert),
    do: Feed.document(store, @actor, seq, Demo.signer(c.seller), cert)

  defp followed(c, today \\ @active) do
    {:ok, home} =
      Peers.follow_member(
        Peers.new("Beta Home", c.trust),
        @actor,
        "http://a",
        c.keys,
        c.cert,
        today
      )

    home
  end

  defp publish(store, release) do
    {:ok, store} =
      StorefrontCore.publish(
        store,
        Demo.listing(@actor, release, ["extension"]),
        Demo.manifest(release),
        Demo.host(@actor),
        Demo.price()
      )

    store
  end

  defp buy(store, holder, on) do
    {:ok, store} = StorefrontCore.checkout(store, "bakery", holder, "o-1", "tok")
    {store, :captured} = StorefrontCore.pay(store, "o-1", on)
    {:ok, doc} = StorefrontCore.deliver(store, "o-1", "tok")
    doc
  end

  describe "MemberCert" do
    test "verifies under the cooperative key and reads back what it vouches for", c do
      assert {:ok,
              %{chapter: @chapter, entity: @actor, actor: @actor, fingerprint: fp, membership: m}} =
               MemberCert.verify(c.cert, c.trust)

      assert fp == Feed.fingerprint(c.seller.public)
      assert m.home == @actor
      assert MembershipCore.Membership.status(m, @grace) == :grace
    end

    test "is issued only from a confirmed, paid-up member's records", c do
      sign = Demo.signer(c.coop)

      issue =
        &MemberCert.issue(subject(@actor, c.seller.public), &1, ~D[2026-12-17], "coop-1", sign)

      for state <- [:invited, :probationary, :in_cure, :hardship, :departed, :deceased] do
        assert issue.([record(state, @paid)]) == {:error, :not_member}
      end

      assert issue.([]) == {:error, :not_member}

      assert issue.([%{state: :member, paid_through: nil, grace_days: nil}]) ==
               {:error, :not_member}

      # C3: the best of the entity's members.
      assert {:ok, %{"paid_through" => "2027-03-01"}} =
               issue.([
                 record(:departed, ~D[2099-01-01]),
                 record(:member, @paid),
                 record(:member, ~D[2027-03-01])
               ])
    end

    test "any changed field, another cooperative or an unknown key id is refused", c do
      for changed <- [
            %{c.cert | "paid_through" => "2099-01-01"},
            %{c.cert | "actor" => "https://m.example/actor"},
            %{c.cert | "entity" => "E-other"},
            %{c.cert | "chapter" => "chapter-2"},
            %{c.cert | "grace_days" => 999}
          ] do
        assert MemberCert.verify(changed, c.trust) == {:error, :tampered}
      end

      assert MemberCert.verify(c.cert, %{"coop-1" => Demo.keypair().public}) ==
               {:error, :tampered}

      assert MemberCert.verify(c.cert, %{"other" => c.coop.public}) == {:error, :forged}
      assert MemberCert.verify(%{"schema" => "x"}, c.trust) == {:error, :malformed}
    end

    test "a certificate running past 9999-12-31 is malformed, even if signed", c do
      sign = Demo.signer(c.coop)

      for {paid, grace} <- [{"2027-01-31", 10 ** 30}, {"9999-12-31", 1}] do
        doc = %{c.cert | "paid_through" => paid, "grace_days" => grace}
        doc = %{doc | "signature" => Base.encode64(sign.(resign_payload(doc)))}
        assert MemberCert.verify(doc, c.trust) == {:error, :malformed}
      end
    end

    test "is not issued from records that would run past 9999-12-31", c do
      assert_raise ArgumentError, fn ->
        MemberCert.issue(
          subject(@actor, c.seller.public),
          [%{state: :member, paid_through: ~D[2027-01-31], grace_days: 10 ** 30}],
          ~D[2026-12-17],
          "coop-1",
          Demo.signer(c.coop)
        )
      end
    end

    test "a vendor-signed v1 certificate no longer counts", c do
      v1 =
        c.cert
        |> Map.drop(["chapter", "entity"])
        |> Map.put("schema", "biz-kit.member.v1")

      assert MemberCert.verify(v1, c.trust) == {:error, :malformed}
    end

    test "a seller's own key cannot vouch for itself", c do
      {:ok, self_signed} =
        MemberCert.issue(
          subject(@actor, c.seller.public),
          [record(:member, @paid)],
          ~D[2026-12-17],
          "coop-1",
          Demo.signer(c.seller)
        )

      assert MemberCert.verify(self_signed, c.trust) == {:error, :tampered}
    end
  end

  describe "V1 follow by certificate" do
    test "pins the key the certificate names, with no fingerprint handed over", c do
      assert Peers.pinned(followed(c), @actor) == {"demo-1", c.seller.public}
    end

    test "refuses a certificate for another actor, another key, or one already lapsed", c do
      other = cert(c.coop, "https://m.example/actor", c.seller.public, @paid)
      wrong_key = cert(c.coop, @actor, Demo.keypair().public, @paid)
      home = Peers.new("Beta Home", c.trust)

      assert Peers.follow_member(home, @actor, "http://a", c.keys, other, @active) ==
               {:error, :wrong_actor}

      assert Peers.follow_member(home, @actor, "http://a", c.keys, wrong_key, @active) ==
               {:error, :fingerprint}

      assert Peers.follow_member(home, @actor, "http://a", c.keys, c.cert, @lapsed) ==
               {:error, :lapsed}
    end

    test "a home that trusts no cooperative follows no one by certificate", c do
      assert Peers.follow_member(
               Peers.new("Beta Home"),
               @actor,
               "http://a",
               c.keys,
               c.cert,
               @active
             ) == {:error, :forged}
    end
  end

  describe "V2 shown only while a member" do
    test "a fingerprint-followed peer with no certificate shows nothing and sells nothing", c do
      {:ok, home} =
        Peers.follow(
          Peers.new("Beta Home", c.trust),
          @actor,
          "http://a",
          c.keys,
          Feed.fingerprint(c.seller.public)
        )

      assert Peers.ingest(home, @actor, feed(c, 1, c.store, nil), @active) ==
               {:error, :not_member}
    end

    test "a certificate carried in the feed makes a fingerprint-followed peer a member", c do
      {:ok, home} =
        Peers.follow(
          Peers.new("Beta Home", c.trust),
          @actor,
          "http://a",
          c.keys,
          Feed.fingerprint(c.seller.public)
        )

      {:ok, home} = Peers.ingest(home, @actor, feed(c, 1, c.store, c.cert), @active)
      assert [%{release: "bakery"}] = Peers.listings(home, @active)
    end

    test "listings show while active and in grace, and are withdrawn after", c do
      {:ok, home} = Peers.ingest(followed(c), @actor, feed(c, 1, c.store, c.cert), @active)
      assert [_] = Peers.listings(home, @active)
      assert [_] = Peers.listings(home, @grace)
      assert Peers.listings(home, @lapsed) == []

      assert Peers.ingest(home, @actor, feed(c, 2, c.store, c.cert), @lapsed) ==
               {:error, :not_member}
    end
  end

  describe "V3 no new listings in grace" do
    test "a feed adding a release in grace is refused; the same listings are accepted", c do
      {:ok, home} = Peers.ingest(followed(c), @actor, feed(c, 1, c.store, c.cert), @active)
      assert {:ok, _} = Peers.ingest(home, @actor, feed(c, 2, c.store, c.cert), @grace)

      more =
        Enum.reduce(
          ["bakery", "school"],
          Demo.store(c.seller, @actor, ["bakery", "school"]),
          &publish(&2, &1)
        )

      assert Peers.ingest(home, @actor, feed(c, 3, more, c.cert), @grace) == {:error, :grace}
      assert {:ok, _} = Peers.ingest(home, @actor, feed(c, 3, more, c.cert), @active)
    end
  end

  describe "V4 sold only while a member, owned for good" do
    test "a purchase made while the seller was a member installs after it lapses", c do
      {:ok, home} = Peers.ingest(followed(c), @actor, feed(c, 1, c.store, c.cert), @active)
      doc = buy(c.store, "Beta Home", @grace)
      assert {:ok, bought} = Peers.accept(home, @actor, "bakery", doc, @lapsed)

      # S4: lapse withdraws listings, never installs.
      assert [%{release: "bakery"}] = Peers.installed(bought)
      assert Peers.listings(bought, @lapsed) == []
    end

    test "a sale dated after the grace, or after today, is refused", c do
      {:ok, home} = Peers.ingest(followed(c), @actor, feed(c, 1, c.store, c.cert), @active)

      assert Peers.accept(home, @actor, "bakery", buy(c.store, "Beta Home", @lapsed), @lapsed) ==
               {:error, :not_member}

      assert Peers.accept(home, @actor, "bakery", buy(c.store, "Beta Home", @grace), @active) ==
               {:error, :not_member}
    end
  end

  describe "V5 renewal" do
    test "a certificate paid further replaces the held one; an older one never does", c do
      {:ok, home} = Peers.ingest(followed(c), @actor, feed(c, 1, c.store, c.cert), @active)
      renewed = cert(c.coop, @actor, c.seller.public, ~D[2027-12-31])
      {:ok, home} = Peers.ingest(home, @actor, feed(c, 2, c.store, renewed), @active)
      assert [_] = Peers.listings(home, @lapsed)

      {:ok, home} = Peers.ingest(home, @actor, feed(c, 3, c.store, c.cert), @active)
      assert [_] = Peers.listings(home, @lapsed)
    end

    test "a certificate for another key in a feed is refused", c do
      wrong_key = cert(c.coop, @actor, Demo.keypair().public, ~D[2027-12-31])

      assert Peers.ingest(followed(c), @actor, feed(c, 1, c.store, wrong_key), @active) ==
               {:error, :fingerprint}
    end
  end
end
