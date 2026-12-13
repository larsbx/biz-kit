defmodule PaymentPort.Quote do
  @moduledoc """
  Q2: what both parties see before a charge. The fee is the seller's
  adapter's, passed through visibly: borne by the buyer it is added to the
  total (`PaymentPort.quote/5` computes it on that total); borne by the
  seller it is taken from the price. In both cases `total = seller_net + fee`.
  """

  @enforce_keys [:price, :fee, :bearer, :total, :seller_net, :currency]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          price: non_neg_integer(),
          fee: non_neg_integer(),
          bearer: :buyer | :seller,
          total: non_neg_integer(),
          seller_net: non_neg_integer(),
          currency: String.t()
        }

  @spec new(integer(), String.t(), integer(), atom()) ::
          {:ok, t()} | {:error, :invalid | :fee_exceeds_price}
  def new(price, currency, fee, bearer)
      when is_integer(price) and price >= 0 and is_integer(fee) and fee >= 0 and
             bearer in [:buyer, :seller] and is_binary(currency) do
    cond do
      not Regex.match?(~r/\A[A-Z]{3}\z/, currency) ->
        {:error, :invalid}

      bearer == :seller and fee > price ->
        {:error, :fee_exceeds_price}

      bearer == :buyer ->
        {:ok,
         %__MODULE__{
           price: price,
           fee: fee,
           bearer: bearer,
           total: price + fee,
           seller_net: price,
           currency: currency
         }}

      true ->
        {:ok,
         %__MODULE__{
           price: price,
           fee: fee,
           bearer: bearer,
           total: price,
           seller_net: price - fee,
           currency: currency
         }}
    end
  end

  def new(_price, _currency, _fee, _bearer), do: {:error, :invalid}
end
