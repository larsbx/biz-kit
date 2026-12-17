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
  The largest amount the provider will charge in `currency`. Optional:
  without it, 99,999,999 minor units.
  """
  @callback max_charge(state :: term(), currency :: String.t()) :: pos_integer()
  @optional_callbacks max_charge: 2
  @max_charge 99_999_999

  @doc """
  Q2: a visible quote for `price_minor`, with the adapter's fee borne by
  `bearer`. A seller-borne fee is the fee on the price, which is what is
  charged. A buyer-borne fee is the fee on the total charged: the least
  total `t` with `t = price + fee(t)`, found from `t = price` by iterating,
  so the seller nets exactly the price. The totals only rise, so the
  iteration ends at that total or once it passes the provider's maximum
  charge, where no chargeable total nets the price: `{:error, :fee_unbounded}`.
  """
  @spec quote(module(), term(), integer(), String.t(), :buyer | :seller) ::
          {:ok, Quote.t()} | {:error, term()}
  def quote(adapter, state, price_minor, currency, :buyer) when is_integer(price_minor) do
    max =
      if Code.ensure_loaded?(adapter) and function_exported?(adapter, :max_charge, 2),
        do: adapter.max_charge(state, currency),
        else: @max_charge

    with {:ok, total} <- gross_up(adapter, state, price_minor, currency, price_minor, max),
         do: Quote.new(price_minor, currency, total - price_minor, :buyer)
  end

  def quote(adapter, state, price_minor, currency, bearer) do
    with {:ok, fee} <- adapter.fee(state, price_minor, currency),
         do: Quote.new(price_minor, currency, fee, bearer)
  end

  # The fee is non-decreasing, so the totals rise to the least fixed point,
  # which lies above every total passed on the way: one above `max` means
  # none at or below it. Each round rises by at least 1, so it terminates; a
  # fee that falls breaks the contract and is refused.
  defp gross_up(_adapter, _state, _price, _currency, total, max) when total > max,
    do: {:error, :fee_unbounded}

  defp gross_up(adapter, state, price, currency, total, max) do
    with {:ok, fee} <- adapter.fee(state, total, currency) do
      case price + fee do
        ^total -> {:ok, total}
        next when next < total -> {:error, :fee_decreasing}
        next -> gross_up(adapter, state, price, currency, next, max)
      end
    end
  end
end
