defmodule StorefrontCoreTest do
  use ExUnit.Case, async: true

  # The contract of the public storefront (decision
  # 2026-12-09-storefront-core-purchase, rules W1-W6): a page only for an
  # admitted listing of the lock the shop sells; anyone buys without an
  # account; a capture is entitled at once, once; only the order's token
  # fetches it, as a document that verifies offline; and a withdrawal never
  # strands a charge in flight.

  alias EntitlementCore.Shop
  alias PaymentPort.TestAdapter
  alias StorefrontCore.Receipt
  alias StorefrontCore.Test.Fixture

  @today ~D[2026-12-10]

  setup do
    %{pair: Fixture.keypair()}
  end

  defp buy(store, order \\ "o1", holder \\ "Corner Bakery") do
    {:ok, store} = StorefrontCore.checkout(store, "school", holder, order, "token-" <> order)
    StorefrontCore.pay(store, order, @today)
  end

  describe "W1 shown" do
    test "a truthful listing of the shop's lock is shown with its quote and evidence", %{
      pair: pair
    } do
      assert [page] = StorefrontCore.catalogue(Fixture.published(pair))
      assert %{release: "school", name: "School", stage: 6, unreviewed: false} = page
      assert %{total: 10_320, fee: 320, currency: "USD"} = page.quote
    end

    test "a listing ListingCore refuses is not shown", %{pair: pair} do
      store = Fixture.store(pair)

      assert {:error, :refused} =
               StorefrontCore.publish(
                 store,
                 Fixture.listing(),
                 Fixture.manifest(),
                 Fixture.host(%{stage: 3}),
                 Fixture.price()
               )
    end

    test "a truthful listing of another lock than the shop sells is not shown", %{pair: pair} do
      other = Fixture.manifest(["school.course.read", "school.grade.write"])

      assert {:error, :lock} =
               StorefrontCore.publish(
                 Fixture.store(pair),
                 Fixture.listing(other),
                 other,
                 Fixture.host(),
                 Fixture.price()
               )
    end

    test "a release the shop does not sell is not shown, nor a page twice", %{pair: pair} do
      {shop, true} = Shop.withdraw(Fixture.shop(pair), "school")
      store = StorefrontCore.new(shop, TestAdapter, Fixture.adapter(), %{})
      args = [Fixture.listing(), Fixture.manifest(), Fixture.host(), Fixture.price()]
      assert {:error, :unlisted} = apply(StorefrontCore, :publish, [store | args])

      assert {:error, :published} =
               apply(StorefrontCore, :publish, [Fixture.published(pair) | args])
    end

    test "the seller's verification keys are published", %{pair: pair} do
      assert StorefrontCore.keys(Fixture.published(pair)) == %{Fixture.key_id() => pair.public}
    end
  end

  describe "W2 no account" do
    test "anyone starts a checkout under a holder name of their choosing", %{pair: pair} do
      assert {:ok, _} =
               StorefrontCore.checkout(
                 Fixture.published(pair),
                 "school",
                 "Corner Bakery",
                 "o1",
                 "t"
               )
    end

    test "an empty, overlong or control-character holder is refused", %{pair: pair} do
      store = Fixture.published(pair)

      for holder <- ["", String.duplicate("x", 201), "a\nb", <<0xFF>>] do
        assert {:error, :holder} = StorefrontCore.checkout(store, "school", holder, "o1", "t")
      end
    end

    test "an order id is used once; a hidden page starts nothing", %{pair: pair} do
      {:ok, store} = StorefrontCore.checkout(Fixture.published(pair), "school", "B", "o1", "t")
      assert {:error, :taken} = StorefrontCore.checkout(store, "school", "B", "o1", "t")

      assert {:error, :hidden} =
               StorefrontCore.checkout(Fixture.store(pair), "school", "B", "o2", "t")
    end
  end

  describe "W3 capture" do
    test "a captured charge is entitled at once, to the holder, for the shop's lock", %{
      pair: pair
    } do
      {store, :captured} = buy(Fixture.published(pair))
      assert {:ok, doc} = StorefrontCore.deliver(store, "o1", "token-o1")
      assert {:ok, e} = Receipt.decode(doc)
      assert %{id: "o1", holder: "Corner Bakery", release: "school"} = e
      assert e.lock == Fixture.fingerprint(Fixture.manifest())
      assert Map.keys(Shop.sales(store.shop)) == ["o1"]
    end

    test "a declined charge is not entitled; a pending one waits for reconciliation", %{
      pair: pair
    } do
      {store, :declined} = buy(Fixture.published(pair, %{"o1" => :declined}))
      assert {:error, :unready} = StorefrontCore.deliver(store, "o1", "token-o1")

      {store, :pending} = buy(Fixture.published(pair, %{"o2" => :pending}), "o2")
      assert {:error, :unready} = StorefrontCore.deliver(store, "o2", "token-o2")
      store = %{store | payments: TestAdapter.settle(store.payments, "o2", :captured)}
      {store, :captured} = StorefrontCore.reconcile(store, "o2", @today)
      assert {:ok, _} = StorefrontCore.deliver(store, "o2", "token-o2")
    end

    test "paying again charges nothing and issues nothing more", %{pair: pair} do
      {store, :captured} = buy(Fixture.published(pair))
      assert {^store, :none} = StorefrontCore.pay(store, "o1", @today)
      assert [_] = TestAdapter.requests(store.payments)
    end
  end

  describe "W4 token" do
    test "only the order's own token fetches its entitlement", %{pair: pair} do
      {store, :captured} = buy(Fixture.published(pair))
      assert {:error, :token} = StorefrontCore.deliver(store, "o1", "token-o2")
      assert {:error, :token} = StorefrontCore.deliver(store, "o9", "token-o9")
    end

    test "the token is checked before readiness is told", %{pair: pair} do
      {store, :declined} = buy(Fixture.published(pair, %{"o1" => :declined}))
      assert {:error, :token} = StorefrontCore.deliver(store, "o1", "wrong")
    end

    test "the store keeps a digest of the token, not the token", %{pair: pair} do
      {:ok, store} =
        StorefrontCore.checkout(Fixture.published(pair), "school", "B", "o1", "secret-token")

      refute inspect(store.orders, limit: :infinity) =~ "secret-token"
    end
  end

  describe "W5 withdraw" do
    test "withdrawing hides the page and cancels an uncharged checkout at once", %{pair: pair} do
      {:ok, store} = StorefrontCore.checkout(Fixture.published(pair), "school", "B", "o1", "t")
      assert {store, :withdrawn} = StorefrontCore.withdraw(store, "school")
      assert StorefrontCore.catalogue(store) == []
      assert {^store, :none} = StorefrontCore.pay(store, "o1", @today)
      refute MapSet.member?(Shop.listed(store.shop), "school")
    end

    test "a pending charge defers the shop's withdrawal and is honoured", %{pair: pair} do
      {store, :pending} = buy(Fixture.published(pair, %{"o1" => :pending}))
      assert {store, :deferred} = StorefrontCore.withdraw(store, "school")
      assert StorefrontCore.catalogue(store) == []
      assert MapSet.member?(Shop.listed(store.shop), "school")

      store = %{store | payments: TestAdapter.settle(store.payments, "o1", :captured)}
      {store, :captured} = StorefrontCore.reconcile(store, "o1", @today)
      assert {:ok, _} = StorefrontCore.deliver(store, "o1", "token-o1")
      refute MapSet.member?(Shop.listed(store.shop), "school")
    end

    test "withdrawing a page not shown does nothing", %{pair: pair} do
      store = Fixture.store(pair)
      assert {^store, :none} = StorefrontCore.withdraw(store, "school")
    end
  end

  describe "W6 verifiable offline" do
    test "the delivered document verifies against the published key, as JSON", %{pair: pair} do
      {store, :captured} = buy(Fixture.published(pair))
      {:ok, doc} = StorefrontCore.deliver(store, "o1", "token-o1")
      doc = doc |> Jason.encode!() |> Jason.decode!()
      lock = Fixture.fingerprint(Fixture.manifest())
      assert :ok = Receipt.verify(doc, "Corner Bakery", lock, StorefrontCore.keys(store))
    end

    test "an altered document or another holder does not verify", %{pair: pair} do
      {store, :captured} = buy(Fixture.published(pair))
      {:ok, doc} = StorefrontCore.deliver(store, "o1", "token-o1")
      lock = Fixture.fingerprint(Fixture.manifest())
      keys = StorefrontCore.keys(store)

      assert {:error, :tampered} =
               Receipt.verify(%{doc | "release" => "other"}, "Corner Bakery", lock, keys)

      assert {:error, :wrong_holder} = Receipt.verify(doc, "Someone", lock, keys)

      assert {:error, :malformed} =
               Receipt.verify(%{doc | "signature" => "!"}, "Corner Bakery", lock, keys)

      assert {:error, :malformed} = Receipt.verify(%{}, "Corner Bakery", lock, keys)
    end
  end
end
