defmodule PaymentPort do
  @moduledoc """
  The payment adapter port (docs/architecture/2026-12-09-payment-port-checkout.md;
  ADR 2026-12-09 owned software, S1, S3).

  A seller's home chooses its own adapter: a merchant-of-record provider,
  direct card processing or a regional rail. Biz-kit never holds funds,
  settles or is merchant of record: the port has no such operation. An
  adapter's state is passed in and returned, so an adapter is a pure value
  and `PaymentPort.Checkout` stays pure; a live adapter keeps its state
  outside and passes a handle.

  Adapters must honour the idempotency key: a second `charge/2` under a key
  answers the first outcome (or its settlement), never charges again.
  """

  alias PaymentPort.Quote

  @type status :: :captured | :pending | :declined
  @type request :: %{
          key: String.t(),
          seller: String.t(),
          amount_minor: non_neg_integer(),
          currency: String.t()
        }
  @type outcome :: %{
          key: String.t(),
          status: status(),
          amount_minor: non_neg_integer(),
          currency: String.t(),
          ref: String.t()
        }

  @doc """
  The provider's fee for charging `amount_minor` in `currency`. It must not
  decrease as the amount grows: `quote/5` grosses a buyer-borne fee up
  against it.
  """
  @callback fee(state :: term(), amount_minor :: non_neg_integer(), currency :: String.t()) ::
              {:ok, non_neg_integer()} | {:error, term()}

  @doc "Charges `request` under its idempotency key."
  @callback charge(state :: term(), request()) :: {outcome(), term()}

  @doc "The provider's current outcome for `key`, or `:unknown`."
  @callback lookup(state :: term(), key :: String.t()) :: {outcome() | :unknown, term()}

  @doc """
  Q2: a visible quote for `price_minor`, with the adapter's fee borne by
  `bearer`. A seller-borne fee is the fee on the price, which is what is
  charged. A buyer-borne fee is the fee on the total charged: the least
  total `t` with `t = price + fee(t)`, found from `t = price` by iterating,
  so the seller nets exactly the price. A fee that grows as fast as the
  amount has no such total: `{:error, :fee_unbounded}`.
  """
  @rounds 64
  @spec quote(module(), term(), integer(), String.t(), :buyer | :seller) ::
          {:ok, Quote.t()} | {:error, term()}
  def quote(adapter, state, price_minor, currency, :buyer) when is_integer(price_minor) do
    with {:ok, total} <- gross_up(adapter, state, price_minor, currency, price_minor, @rounds),
         do: Quote.new(price_minor, currency, total - price_minor, :buyer)
  end

  def quote(adapter, state, price_minor, currency, bearer) do
    with {:ok, fee} <- adapter.fee(state, price_minor, currency),
         do: Quote.new(price_minor, currency, fee, bearer)
  end

  # The fee is non-decreasing, so the totals rise to the least fixed point.
  defp gross_up(_adapter, _state, _price, _currency, _total, 0), do: {:error, :fee_unbounded}

  defp gross_up(adapter, state, price, currency, total, rounds) do
    with {:ok, fee} <- adapter.fee(state, total, currency) do
      case price + fee do
        ^total -> {:ok, total}
        next -> gross_up(adapter, state, price, currency, next, rounds - 1)
      end
    end
  end
end
