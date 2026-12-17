defmodule PaymentPortTest do
  use ExUnit.Case, async: true

  # The contract of the payment port and checkout (decision
  # 2026-12-09-payment-port-checkout, rules Q1-Q7): the seller's own adapter
  # charges a visible quote under the order's idempotency key, and an
  # entitlement is issued only for an order paid exactly, once.

  alias PaymentPort.{Checkout, Quote, TestAdapter}
  alias PaymentPort.Test.Keys

  @today ~D[2026-12-10]

  defp adapter(script \\ %{}), do: TestAdapter.new(%{fixed: 30, basis_points: 290}, script)

  defp quoted(bearer \\ :buyer, order \\ "o1") do
    {:ok, quote} = PaymentPort.quote(TestAdapter, adapter(), 10_000, "USD", bearer)
    Checkout.new(order, "acme", "b1", "school", quote)
  end

  describe "Q1 the seller's adapter" do
    test "a charge is the seller's, for the quote's total, under the order's key" do
      {_c, state, :captured} = Checkout.pay(quoted(), TestAdapter, adapter())

      assert [%{key: "o1", seller: "acme", amount_minor: 10_329, currency: "USD"}] =
               TestAdapter.requests(state)
    end
  end

  describe "Q2 the quote" do
    test "a buyer-borne fee is the provider's fee on the total charged; the seller nets the price" do
      assert {:ok, %Quote{price: 10_000, fee: 329, total: 10_329, seller_net: 10_000} = q} =
               PaymentPort.quote(TestAdapter, adapter(), 10_000, "USD", :buyer)

      assert TestAdapter.fee(adapter(), q.total, "USD") == {:ok, q.fee}
    end

    test "a buyer-borne total always nets the seller exactly the price" do
      for fixed <- [0, 30, 99],
          bp <- [0, 1, 290, 999, 4_999, 9_000, 9_900],
          price <- [0, 1, 99, 10_000, 123_457] do
        a = TestAdapter.new(%{fixed: fixed, basis_points: bp})
        {:ok, q} = PaymentPort.quote(TestAdapter, a, price, "USD", :buyer)
        {:ok, fee} = TestAdapter.fee(a, q.total, "USD")
        assert {q.total - fee, q.fee} == {price, fee}, inspect({fixed, bp, price})
      end
    end

    test "a slowly converging buyer-borne fee is still quoted at its least total" do
      a = TestAdapter.new(%{fixed: 30, basis_points: 9_000})

      assert {:ok, %Quote{total: 100_291, fee: 90_291, seller_net: 10_000}} =
               PaymentPort.quote(TestAdapter, a, 10_000, "USD", :buyer)
    end

    test "a total above the provider's maximum charge is refused, not truncated" do
      a = TestAdapter.new(%{fixed: 30, basis_points: 9_990})

      assert {:error, :fee_unbounded} =
               PaymentPort.quote(TestAdapter, a, 10_000_000, "USD", :buyer)
    end

    test "a fee that grows as fast as the total cannot be borne by the buyer" do
      a = TestAdapter.new(%{fixed: 30, basis_points: 10_000})
      assert {:error, :fee_unbounded} = PaymentPort.quote(TestAdapter, a, 10_000, "USD", :buyer)
    end

    test "a seller-borne fee is taken from the price; the buyer pays the price" do
      assert {:ok, %Quote{total: 10_000, seller_net: 9_680}} =
               PaymentPort.quote(TestAdapter, adapter(), 10_000, "USD", :seller)
    end

    test "a seller-borne fee above the price is refused, as are malformed quotes" do
      assert {:error, :fee_exceeds_price} = Quote.new(100, "USD", 101, :seller)
      assert {:error, :invalid} = Quote.new(-1, "USD", 0, :buyer)
      assert {:error, :invalid} = Quote.new(100, "usd", 0, :buyer)
      assert {:error, :invalid} = Quote.new(100, "USD", 0, :nobody)
    end
  end

  describe "Q3 idempotent" do
    test "paying a paid order calls no adapter and pays nothing more" do
      {c, state, :captured} = Checkout.pay(quoted(), TestAdapter, adapter())
      assert {^c, ^state, :already_paid} = Checkout.pay(c, TestAdapter, state)
      assert length(TestAdapter.requests(state)) == 1
    end

    test "retrying a pending charge reuses its key; the provider answers once" do
      {c, state, :pending} = Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :pending}))
      {c, state, :pending} = Checkout.pay(c, TestAdapter, state)
      assert Enum.map(TestAdapter.requests(state), & &1.key) == ["o1", "o1"]
      assert TestAdapter.captures(state) == %{}
      assert c.status == :pending
    end
  end

  describe "Q4 exact" do
    test "a capture of another amount is a mismatch, never paid" do
      assert {%Checkout{status: :mismatch}, _, :mismatch} =
               Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :captured_wrong}))
    end

    test "a capture in another currency is a mismatch" do
      assert {%Checkout{status: :mismatch}, _, :mismatch} =
               Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :captured_other_currency}))
    end

    test "a declined or mismatched order is closed: paying it again calls nothing" do
      {c, state, :declined} = Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :declined}))
      assert {^c, ^state, :closed} = Checkout.pay(c, TestAdapter, state)
    end
  end

  describe "Q5 pending" do
    test "a pending charge is paid only once the provider has captured it" do
      {c, state, :pending} = Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :pending}))
      assert {^c, ^state, :pending} = Checkout.reconcile(c, TestAdapter, state)

      state = TestAdapter.settle(state, "o1", :captured)
      assert {%Checkout{status: :paid}, _, :paid} = Checkout.reconcile(c, TestAdapter, state)
    end

    test "a pending charge that settles at another amount, or declines, is not paid" do
      {c, state, :pending} = Checkout.pay(quoted(), TestAdapter, adapter(%{"o1" => :pending}))

      assert {%Checkout{status: :mismatch}, _, :mismatch} =
               Checkout.reconcile(
                 c,
                 TestAdapter,
                 TestAdapter.settle(state, "o1", :captured_wrong)
               )

      assert {%Checkout{status: :declined}, _, :declined} =
               Checkout.reconcile(c, TestAdapter, TestAdapter.settle(state, "o1", :declined))
    end

    test "reconciling an order that is not pending changes nothing" do
      c = quoted()
      assert {^c, _, :not_pending} = Checkout.reconcile(c, TestAdapter, adapter())
    end
  end

  describe "Q6 entitle" do
    test "a paid order is entitled once, under the order id" do
      {c, _state, :captured} = Checkout.pay(quoted(), TestAdapter, adapter())
      assert {:ok, c, shop, e} = Checkout.entitle(c, Keys.shop(), @today)
      assert e.id == "o1" and e.holder == "b1" and e.release == "school"
      assert Map.keys(EntitlementCore.Shop.sales(shop)) == ["o1"]

      assert {:again, ^c, ^shop, ^e} = Checkout.entitle(c, shop, @today)
    end

    test "an unpaid order is never entitled" do
      shop = Keys.shop()

      for script <- [%{}, %{"o1" => :pending}, %{"o1" => :declined}, %{"o1" => :captured_wrong}] do
        c = quoted()
        assert {:error, :unpaid} = Checkout.entitle(c, shop, @today)

        if script != %{} do
          {c, _, _} = Checkout.pay(c, TestAdapter, adapter(script))
          assert {:error, :unpaid} = Checkout.entitle(c, shop, @today)
        end
      end
    end
  end

  describe "Q7 foreign outcome" do
    test "an adapter answering for another order is refused and changes nothing" do
      c = quoted()
      state = adapter(%{"o1" => :foreign})
      assert {^c, _, :foreign} = Checkout.pay(c, TestAdapter, state)
    end
  end
end
