defmodule PaymentPort.Checkout do
  @moduledoc """
  One order's checkout, at the seller's home (Q3-Q7). The order id is the
  idempotency key of every charge and the id of the entitlement issued for
  it, so the seller's ledger, the provider and the buyer's entitlement are
  reconciled by one id (S3).

  Statuses: `:quoted`, `:pending`, `:paid`, and the closed `:declined` and
  `:mismatch`. Only an outcome for this order (Q7) that captured exactly the
  quoted total in its currency (Q4) makes it `:paid`; a pending charge is
  reconciled, never assumed (Q5); and `entitle/3` issues one entitlement for
  a paid order (Q6).
  """

  alias EntitlementCore.Shop
  alias PaymentPort.Quote

  @enforce_keys [:order_id, :seller, :buyer, :release, :quote]
  defstruct @enforce_keys ++ [status: :quoted, outcome: nil, entitlement: nil]

  @type status :: :quoted | :pending | :paid | :declined | :mismatch
  @type t :: %__MODULE__{
          order_id: String.t(),
          seller: String.t(),
          buyer: String.t(),
          release: String.t(),
          quote: Quote.t(),
          status: status(),
          outcome: PaymentPort.outcome() | nil,
          entitlement: EntitlementCore.Entitlement.t() | nil
        }

  @spec new(String.t(), String.t(), String.t(), String.t(), Quote.t()) :: t()
  def new(order_id, seller, buyer, release, %Quote{} = quote),
    do: %__MODULE__{
      order_id: order_id,
      seller: seller,
      buyer: buyer,
      release: release,
      quote: quote
    }

  @doc """
  Charges a quoted or pending order through the seller's `adapter` under its
  key (Q3). A paid or closed order calls nothing. Returns the checkout, the
  adapter state and what happened.
  """
  @spec pay(t(), module(), term()) ::
          {t(), term(),
           :captured | :pending | :declined | :mismatch | :foreign | :already_paid | :closed}
  def pay(%__MODULE__{status: :paid} = c, _adapter, state), do: {c, state, :already_paid}

  def pay(%__MODULE__{status: s} = c, _adapter, state) when s in [:declined, :mismatch],
    do: {c, state, :closed}

  def pay(%__MODULE__{} = c, adapter, state) do
    {outcome, state} = adapter.charge(state, request(c))

    case take(c, outcome) do
      {:paid, c} -> {c, state, :captured}
      {event, c} -> {c, state, event}
    end
  end

  @doc "Q5: looks up a pending order's outcome under its key; any other order is unchanged."
  @spec reconcile(t(), module(), term()) ::
          {t(), term(), :paid | :pending | :declined | :mismatch | :foreign | :not_pending}
  def reconcile(%__MODULE__{status: :pending} = c, adapter, state) do
    {outcome, state} = adapter.lookup(state, c.order_id)

    case outcome do
      :unknown -> {c, state, :pending}
      outcome -> with {event, c} <- take(c, outcome), do: {c, state, event}
    end
  end

  def reconcile(%__MODULE__{} = c, _adapter, state), do: {c, state, :not_pending}

  @doc "Q6: the entitlement for a paid order, issued once under the order id."
  @spec entitle(t(), Shop.t(), Date.t()) ::
          {:ok | :again, t(), Shop.t(), EntitlementCore.Entitlement.t()}
          | {:error, :unpaid | atom()}
  def entitle(%__MODULE__{status: :paid, entitlement: nil} = c, shop, today) do
    case Shop.sell(shop, c.order_id, c.buyer, c.release, today) do
      {:ok, shop, e} -> {:ok, %{c | entitlement: e}, shop, e}
      {:error, reason, _shop} -> {:error, reason}
    end
  end

  def entitle(%__MODULE__{status: :paid, entitlement: e} = c, shop, _today),
    do: {:again, c, shop, e}

  def entitle(%__MODULE__{}, _shop, _today), do: {:error, :unpaid}

  defp request(c),
    do: %{
      key: c.order_id,
      seller: c.seller,
      amount_minor: c.quote.total,
      currency: c.quote.currency
    }

  # Q7, then Q4: what an outcome does to this checkout.
  defp take(c, %{key: key}) when key != c.order_id, do: {:foreign, c}

  defp take(c, %{status: :captured} = o) do
    if o.amount_minor == c.quote.total and o.currency == c.quote.currency,
      do: {:paid, %{c | status: :paid, outcome: o}},
      else: {:mismatch, %{c | status: :mismatch, outcome: o}}
  end

  defp take(c, %{status: :pending} = o), do: {:pending, %{c | status: :pending, outcome: o}}
  defp take(c, %{status: :declined} = o), do: {:declined, %{c | status: :declined, outcome: o}}
end
