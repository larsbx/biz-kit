defmodule ScfHost.LoginGuard do
  @moduledoc """
  Authenticator (TOTP, RFC 6238: 6 digits, 30-second steps) sign-in for the
  one accountant, on a budget a guesser cannot use.

  * A code is accepted for its own step and the one before it (clock skew),
    and only once: a step that signed in can never sign in again.
  * Three misses are free. Each further miss locks code sign-in for a time
    that doubles from one minute up to a day; only a correct code (after the
    lock ends) resets the count. Guessing one in a million at that rate is
    hopeless, and the lock answers before the code is even looked at.
  * The console token is not subject to this lock, so a guesser who keeps the
    lock closed cannot lock the accountant out.

  State is in memory on this node. A restart clears it, which only resets the
  miss count, so the budget is per boot, not per attacker.
  """
  use Agent

  @period 30
  @free_misses 3
  @first_lock_ms 60_000
  @max_lock_ms 86_400_000

  def start_link(_), do: Agent.start_link(&initial/0, name: __MODULE__)

  @doc "Forget misses, locks and spent steps (tests, and nothing else)."
  def reset, do: Agent.update(__MODULE__, fn _ -> initial() end)

  @doc """
  Check `code` against `secret` (raw bytes) at `now_ms`:
  `:ok`, `{:error, :invalid}` or `{:error, :totp_locked}`.
  """
  def verify(secret, code, now_ms),
    do: Agent.get_and_update(__MODULE__, &decide(&1, secret, code, now_ms))

  @doc false
  def decide(state, secret, code, now_ms) do
    cond do
      now_ms < state.locked_until ->
        {{:error, :totp_locked}, state}

      step = accepted_step(secret, code, now_ms, state.last_step) ->
        {:ok, %{initial() | last_step: step}}

      true ->
        misses = state.misses + 1
        {{:error, :invalid}, %{state | misses: misses, locked_until: lock_until(misses, now_ms)}}
    end
  end

  defp initial, do: %{misses: 0, locked_until: 0, last_step: -1}

  defp lock_until(misses, _now) when misses <= @free_misses, do: 0

  defp lock_until(misses, now) do
    doublings = min(misses - @free_misses - 1, 11)
    now + min(@first_lock_ms * Integer.pow(2, doublings), @max_lock_ms)
  end

  defp accepted_step(secret, code, now_ms, last_step)
       when is_binary(secret) and is_binary(code) and byte_size(code) == 6 do
    now = div(now_ms, 1_000)

    Enum.find_value([now, now - @period], fn t ->
      step = div(t, @period)
      expected = NimbleTOTP.verification_code(secret, time: t, period: @period)
      if step > last_step and Plug.Crypto.secure_compare(expected, code), do: step
    end)
  end

  defp accepted_step(_, _, _, _), do: nil
end
