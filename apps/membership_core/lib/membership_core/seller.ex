defmodule MembershipCore.Seller do
  @moduledoc """
  A selling home's listings and sales through its membership (M2, B1, S4).

  Publishing needs an active membership. Through the grace period the
  listings stay published and anyone may buy them. `sweep/2` withdraws every
  published listing once the home has lapsed and reports them, so the host
  can publish their tombstones; it withdraws nothing earlier. Nothing here
  removes a sale.
  """

  alias MembershipCore.Membership

  @enforce_keys [:membership]
  defstruct membership: nil, listings: %{}, sold: MapSet.new()

  @type t :: %__MODULE__{
          membership: Membership.t(),
          listings: %{String.t() => :published | :withdrawn},
          sold: MapSet.t(String.t())
        }

  @spec new(Membership.t()) :: t()
  def new(%Membership{} = membership), do: %__MODULE__{membership: membership}

  @doc "Publishes listing `id` (G3); a home that is not active is refused and nothing changes."
  @spec publish(t(), String.t(), Date.t()) :: {:ok, t()} | {:error, :not_active, t()}
  def publish(%__MODULE__{} = s, id, %Date{} = today) when is_binary(id) and id != "" do
    if MembershipCore.admit({:network, :publish}, s.membership, today),
      do: {:ok, %{s | listings: Map.put(s.listings, id, :published)}},
      else: {:error, :not_active, s}
  end

  @doc "Records a sale of listing `id` to anyone (G4, B1); only a published listing sells."
  @spec sell(t(), String.t()) :: {:ok, t()} | {:error, :not_listed, t()}
  def sell(%__MODULE__{} = s, id) do
    case s.listings do
      %{^id => :published} -> {:ok, %{s | sold: MapSet.put(s.sold, id)}}
      _ -> {:error, :not_listed, s}
    end
  end

  @doc """
  Withdraws every published listing if the home has lapsed (G5), returning the
  seller and the withdrawn ids, sorted. Sales are untouched (G6).
  """
  @spec sweep(t(), Date.t()) :: {t(), [String.t()]}
  def sweep(%__MODULE__{} = s, %Date{} = today) do
    gone =
      if Membership.status(s.membership, today) == :lapsed,
        do: for({id, :published} <- s.listings, do: id) |> Enum.sort(),
        else: []

    {%{s | listings: Map.merge(s.listings, Map.new(gone, &{&1, :withdrawn}))}, gone}
  end

  @doc """
  Replaces the seller's membership with `membership`, the one its cooperative
  now grants (`MembershipCore.Cooperative`); listings and sales are kept, and
  only the seller's own home is accepted.
  """
  @spec adopt(t(), Membership.t()) :: t()
  def adopt(%__MODULE__{membership: %Membership{home: home}} = s, %Membership{home: home} = m),
    do: %{s | membership: m}

  @doc "Renews the seller's membership (G7)."
  @spec renew(t(), Date.t(), pos_integer()) :: t()
  def renew(%__MODULE__{} = s, %Date{} = today, days),
    do: %{s | membership: Membership.renew(s.membership, today, days)}
end
