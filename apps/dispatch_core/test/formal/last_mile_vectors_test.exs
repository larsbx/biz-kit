unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule DispatchCore.Formal.LastMileVectorsTest do
  @moduledoc """
  `dispatch_core.last_mile` (formal/registry.json) through `DispatchCore.LastMile.apply/4`.
  Every committed vector of `BizKitDispatchCoreLastMile.P`, which
  formal/lean/BizKitDispatchCoreLastMileCheck.lean proves P computes, is replayed by
  `FormalVectors.replay/2`, one test per vector, on the gate, a `LastMile.new/2` state: each
  fenced event is judged by `apply/4` and folded when admitted. The one step of a control
  vector, at `new/2`, is unfenced, and the code has no judge for it: `fold/2` runs
  `apply/4` on it when the model admits it, and nothing runs when the model refuses it. The
  driver owns every comparison. This module is the adapter (formal_layer §4.3), which builds
  and reads and never decides a verdict:

    * γ (`gamma/4`) builds the merchant, producer and event map `apply/4` is given: a send
      with a fresh id (`event-<step>`, `probe-<step>-<event>` at a probe, `nil` for `noid`)
      at the gate's version (one past it when `stale`); a resend, the gate's last admitted
      event under its id, or an event without an id when none is admitted; a malformed
      event, a map without `id` or `expected_version`;
    * α_ev (`alpha_event/3`) reads the event back: an id the gate has not seen is a send,
      the last admitted event under its id a resend; α (`alpha/2`) reads the gate's fields
      and each admitted event, at its expected version; π (`pi/1`) drops the ghosts
      `pickedUp` and `delivered`, which M records and the code does not;
    * ρ (`rho/3`) names the code's result: `ok` for `:accepted`, `duplicate` for a
      duplicate that leaves the gate as it was, and the error atom, from a fixed table.

  `judge/2` admits exactly `{:ok, _, :accepted}` and hands any other result to ρ whole;
  `fold/2` takes the state `apply/4` returns. Nothing outside this app is read.
  Establishes: on these histories, `apply/4` refuses, accepts and stores as P, check by
  check. Not: other histories, merchants, ids or refs; `:invalid_state`, which `new/2`
  never gives; producer authentication and evidence, which belong to the host.
  """
  use ExUnit.Case, async: true

  require FormalVectors

  alias DispatchCore.LastMile

  @behaviour FormalVectors.Adapter

  @vectors Path.expand("../fixtures/formal/last_mile.vec", __DIR__)

  @merchants %{"own" => "merchant-a", "other" => "merchant-b"}
  @producers %{"commerce" => :commerce, "dispatch" => :dispatch, "observer" => :observer}
  # Each op and the event key its ref is read from, as `transition/3` reads them.
  @refs %{
    picked_up: :pickup_ref,
    exception: :reason_ref,
    resolved: :resolution_ref,
    delivered: :delivery_proof_ref
  }
  @ops ~w(ready picked_up exception resolved delivered cancel cancel_confirmed uncertain)a
  # The refusals P names, fixed here rather than read from the code, so that another is
  # `unexpected`.
  @refusals ~w(wrong_merchant invalid_reference idempotency_conflict stale_last_mile_version
               terminal_delivery requires_transport_resolution invalid_transition_or_authority
               invalid_last_mile_event)a

  @merchant_tokens Map.new(@merchants, fn {token, m} -> {m, token} end)
  @producer_tokens Map.new(@producers, fn {token, p} -> {p, token} end)
  @op_tokens Map.new(@ops, &{Atom.to_string(&1), &1})

  FormalVectors.replay(@vectors, __MODULE__)

  test "the reader takes the committed vectors of I0, each probe a code per event" do
    file = FormalVectors.read!(@vectors)
    assert file.obligation == "dispatch_core.last_mile"
    assert file.vectors |> Enum.map(& &1.instance) |> Enum.uniq() == ["I0"]

    for vector <- file.vectors, step <- vector.steps, codes <- step.probes do
      assert length(codes) == length(Map.fetch!(file.alphabet, vector.instance))
      assert Enum.all?(codes, &Map.has_key?(file.codes, &1))
    end
  end

  @impl true
  def setup(_ctx), do: %{}

  @impl true
  def genesis("plain", "I0", _ctx) do
    {:ok, state} = LastMile.new(@merchants["own"], "delivery-1")
    state
  end

  # γ: construct only.

  @impl true
  def gamma(["send", o, i, c, p | op], gate, index, _ctx) do
    event =
      op
      |> op_fields()
      |> Map.merge(%{
        id: if(i == "id", do: fresh(index), else: flag!(i, "noid", nil)),
        expected_version:
          if(c == "current", do: gate.version, else: flag!(c, "stale", gate.version + 1))
      })

    envelope(o, p, event)
  end

  def gamma(["resend", o, p], gate, _index, _ctx) do
    event =
      case last(gate) do
        {_id, {_producer, event}} -> event
        nil -> %{expected_version: gate.version}
      end

    envelope(o, p, event)
  end

  def gamma(["malformed"], _gate, _index, _ctx), do: envelope("own", "commerce", %{})

  defp envelope(o, p, event),
    do: %{merchant: Map.fetch!(@merchants, o), producer: Map.fetch!(@producers, p), event: event}

  defp fresh({:probe, i, j}), do: "probe-#{i}-#{j}"
  defp fresh(i) when is_integer(i), do: "event-#{i}"

  defp flag!(token, token, value), do: value

  defp op_fields([op]), do: %{op: Map.fetch!(@op_tokens, op)}

  defp op_fields([op, ref]) do
    op = Map.fetch!(@op_tokens, op)
    %{:op => op, Map.fetch!(@refs, op) => if(ref == "nil", do: nil, else: ref)}
  end

  # The gate's last admitted event, the one its version counts last.
  defp last(gate),
    do:
      Enum.find(gate.seen, fn {_id, {_producer, event}} ->
        event.expected_version == gate.version - 1
      end)

  # α_ev and α: read only.

  @impl true
  def alpha_event(%{merchant: m, producer: p, event: event}, gate, _ctx) do
    o = Map.fetch!(@merchant_tokens, m)
    producer = Map.fetch!(@producer_tokens, p)

    case event do
      %{id: id, expected_version: _} when is_map_key(gate.seen, id) ->
        case last(gate) do
          {^id, {_producer, ^event}} -> ["resend", o, producer]
          _ -> unread(event)
        end

      %{id: id, expected_version: v, op: op} when id == nil or is_binary(id) ->
        id = if id == nil, do: "noid", else: "id"
        ["send", o, id, version(v, gate), producer | op_tokens(op, event)]

      %{expected_version: v} when map_size(event) == 1 and map_size(gate.seen) == 0 ->
        if v == gate.version, do: ["resend", o, producer], else: unread(event)

      _ when map_size(event) == 0 and o == "own" and p == :commerce ->
        ["malformed"]

      _ ->
        unread(event)
    end
  end

  defp version(v, %{version: v}), do: "current"
  defp version(v, %{version: current}) when v == current + 1, do: "stale"

  defp op_tokens(op, fields) do
    case Map.fetch(@refs, op) do
      {:ok, key} ->
        [Atom.to_string(op), ref_token(Map.fetch!(fields, key))]

      :error ->
        true = op in @ops
        [Atom.to_string(op)]
    end
  end

  defp ref_token(nil), do: "nil"
  defp ref_token(ref) when is_binary(ref), do: ref

  defp unread(event), do: ["unread", inspect(event)]

  @impl true
  def alpha(gate, _ctx) do
    fields = [
      ["phase", Atom.to_string(gate.phase)],
      ["pickup_ref", ref_token(gate.pickup_ref)],
      ["delivery_proof_ref", ref_token(gate.delivery_proof_ref)],
      ["exception_ref", ref_token(gate.exception_ref)],
      ["cancel_requested?", to_string(gate.cancel_requested?)],
      ["held?", to_string(gate.held?)],
      ["version", Integer.to_string(gate.version)]
    ]

    seen =
      for {_id, {p, event}} <- gate.seen,
          do: [
            "seen",
            Integer.to_string(event.expected_version),
            Map.fetch!(@producer_tokens, p) | op_tokens(event.op, event)
          ]

    MapSet.new(fields ++ seen)
  end

  # The ghosts of M the code does not hold.
  @impl true
  def pi(["pickedUp", _]), do: nil
  def pi(["delivered", _]), do: nil
  def pi(line), do: line

  # The code's judge and fold, verbatim, and ρ.

  @impl true
  def judge(%{merchant: m, producer: p, event: event}, gate) do
    case LastMile.apply(gate, m, p, event) do
      {:ok, _next, :accepted} -> :ok
      other -> {:error, other}
    end
  end

  @impl true
  def fold(%{merchant: m, producer: p, event: event}, gate) do
    {:ok, next, :accepted} = LastMile.apply(gate, m, p, event)
    next
  end

  @impl true
  def rho(:ok, _envelope, _gate), do: ["ok"]
  def rho({:error, {:ok, gate, :duplicate}}, _envelope, gate), do: ["duplicate"]

  def rho({:error, {:error, reason}}, _envelope, _gate) when reason in @refusals,
    do: [Atom.to_string(reason)]

  def rho(other, _envelope, _gate), do: ["unexpected", inspect(other)]

  # LastMile's events are maps with an `op`, not typed envelopes, and no function of the code
  # lists them: the inventory is empty, and the registry names no reviewed one.
  @impl true
  def types, do: []

  @impl true
  def frame_types, do: []
end
