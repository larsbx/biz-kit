defmodule CoopSubstrate.RestaurantStock do
  @moduledoc """
  The appender's clock fence for restaurant stock (`RestaurantCore.Stock`).

  Stock holds expire in ledger time: the signed `timestamp_ms` of the event
  that places, steps or moves stock. Replay must not consult a clock, so the
  fold trusts that timestamp; this live check, run once before append, keeps
  it honest. A stock command or adjustment (an adjustment names an item the
  merchant keeps, so its merchant tracks stock), and a stock-tracking
  merchant's placement or step, signed more than `skew_ms/0` from the
  appender's clock is refused (`:stale_admission_time`): a device cannot back-date a placement to dodge
  expiry, nor post-date one to expire other orders' holds. Merchants without
  stock, and recipes (which carry no time), are not fenced.
  """

  alias CoopSubstrate.Protocol.Envelope
  alias RestaurantCore.Admission

  @skew_ms 120_000
  @device_stock ~w(RestaurantStockCommandV1 RestaurantStockAdjustedV1)
  @timed ~w(RestaurantOrderPlacedV1 RestaurantOrderStepV1) ++ @device_stock

  def skew_ms, do: @skew_ms

  @doc false
  def live_check(env, gate, now_ms \\ System.system_time(:millisecond))

  def live_check(%Envelope{type: type, chapter_id: ch, payload: p} = env, gate, now_ms)
      when type in @timed do
    tracked =
      type in @device_stock or
        Admission.stock_tracked?(gate.restaurant, ch, p["merchant_id"])

    if tracked and abs(env.timestamp_ms - now_ms) > @skew_ms,
      do: {:error, :stale_admission_time},
      else: :ok
  end

  def live_check(_, _, _), do: :ok
end
