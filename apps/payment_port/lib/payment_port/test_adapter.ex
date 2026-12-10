defmodule PaymentPort.TestAdapter do
  @moduledoc """
  A deterministic adapter with no live provider, for tests and the formal
  replay. Its fee is `fixed + amount * basis_points / 10000`. Each key's
  first charge answers its script (default `:captured`): `:captured`,
  `:pending`, `:declined`, `:captured_wrong` (one minor unit more),
  `:captured_other_currency` or `:foreign` (answers for another key). Later
  charges under a key answer the stored outcome, honouring idempotency, and
  `settle/3` resolves a pending charge as a provider's webhook would.
  """

  @behaviour PaymentPort

  defstruct fee: %{fixed: 0, basis_points: 0}, script: %{}, outcomes: %{}, requests: []

  def new(fee, script \\ %{}), do: %__MODULE__{fee: fee, script: script}

  @impl true
  def fee(%__MODULE__{fee: f}, amount, _currency),
    do: {:ok, f.fixed + div(amount * f.basis_points, 10_000)}

  @impl true
  def charge(%__MODULE__{} = s, request) do
    s = %{s | requests: s.requests ++ [request]}

    case Map.fetch(s.outcomes, request.key) do
      {:ok, outcome} ->
        {outcome, s}

      :error ->
        outcome = answer(Map.get(s.script, request.key, :captured), request)
        {outcome, %{s | outcomes: Map.put(s.outcomes, request.key, outcome)}}
    end
  end

  @impl true
  def lookup(%__MODULE__{} = s, key), do: {Map.get(s.outcomes, key, :unknown), s}

  @doc "The provider settles the pending charge under `key` as `result`."
  def settle(%__MODULE__{outcomes: outcomes} = s, key, result) do
    %{status: :pending} = pending = Map.fetch!(outcomes, key)
    request = %{key: key, amount_minor: pending.amount_minor, currency: pending.currency}
    %{s | outcomes: Map.put(outcomes, key, answer(result, request))}
  end

  @doc "Every charge request received, in order."
  def requests(%__MODULE__{requests: r}), do: r

  @doc "The keys the provider has captured, with their outcome."
  def captures(%__MODULE__{outcomes: o}),
    do: for({k, %{status: :captured} = v} <- o, into: %{}, do: {k, v})

  defp answer(result, req) do
    base = %{
      key: req.key,
      amount_minor: req.amount_minor,
      currency: req.currency,
      ref: "ref-" <> req.key
    }

    case result do
      :captured -> Map.put(base, :status, :captured)
      :pending -> Map.put(base, :status, :pending)
      :declined -> Map.put(base, :status, :declined)
      :captured_wrong -> %{Map.put(base, :status, :captured) | amount_minor: req.amount_minor + 1}
      :captured_other_currency -> %{Map.put(base, :status, :captured) | currency: "XXX"}
      :foreign -> %{Map.put(base, :status, :captured) | key: req.key <> "-other"}
    end
  end
end
