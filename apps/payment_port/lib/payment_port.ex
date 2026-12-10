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

  @doc "The provider's fee for charging `amount_minor` in `currency`."
  @callback fee(state :: term(), amount_minor :: non_neg_integer(), currency :: String.t()) ::
              {:ok, non_neg_integer()} | {:error, term()}

  @doc "Charges `request` under its idempotency key."
  @callback charge(state :: term(), request()) :: {outcome(), term()}

  @doc "The provider's current outcome for `key`, or `:unknown`."
  @callback lookup(state :: term(), key :: String.t()) :: {outcome() | :unknown, term()}

  @doc "Q2: a visible quote for `price_minor`, with the adapter's fee borne by `bearer`."
  @spec quote(module(), term(), integer(), String.t(), :buyer | :seller) ::
          {:ok, Quote.t()} | {:error, term()}
  def quote(adapter, state, price_minor, currency, bearer) do
    with {:ok, fee} <- adapter.fee(state, price_minor, currency),
         do: Quote.new(price_minor, currency, fee, bearer)
  end
end
