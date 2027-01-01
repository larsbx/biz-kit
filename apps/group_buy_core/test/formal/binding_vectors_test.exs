unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule GroupBuyCore.Formal.BindingVectorsTest do
  @moduledoc """
  `group_buy_core.binding` (formal/registry.json) through `GroupBuyCore.BindingRound.apply/4`.
  Every committed vector of `BizKitGroupBuyCoreBinding.P`, which
  formal/lean/BizKitGroupBuyCoreBindingCheck.lean proves P computes, is replayed by
  `FormalVectors.replay/2`, one test per vector, on the gate, a `BindingRound.new/2` state of
  the instance offer: each fenced event is judged by `apply/4` at the instance's `now` and
  folded when admitted. The one step of a control vector, at `new/2`, is unfenced, and the
  code has no judge for it: `fold/2` runs `apply/4` on it when the model admits it, and
  nothing runs when the model refuses it. The driver owns every comparison. This module is
  the adapter (formal_layer §4.3), which builds and reads and never decides a verdict:

    * γ (`gamma/4`) builds the actor and command map `apply/4` is given: a send under a
      fresh id (`event-<step>`, `probe-<step>-<event>` at a probe, `""` for `noid`), with an
      extra key when `loose`, at the gate's version (one past it when `stale`), its pledge or
      withdrawal built from fixed tables; a resend, the gate's last admitted command under its
      id, or (`other`) that command with another evidence ref, or a map without an id when
      none is admitted; a malformed event, an empty map;
    * α_ev (`alpha_event/3`) reads the envelope back through the same tables: an id the gate
      has not seen is a send, the last admitted command's id a resend; α (`alpha/2`) reads
      the gate's activation, version, each pledge's buyer and id, and each admitted command
      at its expected version; π (`pi/1`) drops the ghost `boundAtActivation`, the pledges
      the activating quote covered, of which the code keeps only the quote's hash;
    * ρ (`rho/3`) names the code's result: `ok` for `:accepted`, `duplicate` for a duplicate
      that leaves the gate as it was, and the error atom, from a fixed table.

  `judge/2` admits exactly `{:ok, _, :accepted}` and hands any other result to ρ whole;
  `fold/2` takes the state `apply/4` returns. Nothing outside this app is read.
  Establishes: on these histories, `apply/4` refuses, accepts and stores as P, check by
  check, at the instance offer and `now`. Not: other histories, offers, quantities, prices,
  times or identifiers; a pledge that lapses, since `now` is before every admitted pledge's
  expiry; the activation's time, threshold and quote hash, which P does not hold;
  `snapshot/2`; signatures, evidence and the host's admission.
  """
  use ExUnit.Case, async: true

  require FormalVectors

  alias GroupBuyCore.BindingRound

  @behaviour FormalVectors.Adapter

  @vectors Path.expand("../fixtures/formal/binding.vec", __DIR__)

  # The instance: the offer, its `now`, and the buyers and pledge ids the tokens name.
  @now 1_800_000_000
  @offer %{
    id: "https://shop.example/group-buys/parts",
    seller: "https://shop.example/actors/merchant",
    sku: "parts",
    unit: "piece",
    currency: "USD",
    revision: 3,
    expires_at: @now + 1_000,
    capacity: 3,
    solo_unit_minor: 10_000,
    tiers: [%{min_quantity: 2, unit_minor: 9_000}]
  }
  @buyers Map.new(~w(a b c d), &{&1, "https://buyers.example/actors/#{&1}"})
  @ids Map.new(~w(pa pb pc pd), &{&1, "https://buyers.example/pledges/#{&1}"})
  # Each flag of a command and the value that stands for it.
  @evidence %{"ev" => "evidence", "noev" => " "}
  @caps %{"ok" => 9_000, "below" => 8_999, "nocap" => 0}
  @expiries %{"live" => @now + 100, "expired" => @now}
  @revisions %{"valid" => 3, "invalid" => 2}
  @other_evidence "evidence-other"
  # The refusals P names, fixed here rather than read from the code, so that another is
  # `unexpected`.
  @refusals ~w(invalid_binding_command invalid_identifier idempotency_conflict
               stale_binding_version unauthorized_or_expired_pledge invalid_pledge
               price_ceiling_below_activation_tier expired_pledge already_binding
               duplicate_member_pledge invalid_pledges duplicate_pledge oversubscribed
               binding_pledge_cannot_be_withdrawn unknown_or_unauthorized_pledge)a

  @buyer_tokens Map.new(@buyers, fn {token, url} -> {url, token} end)
  @id_tokens Map.new(@ids, fn {token, url} -> {url, token} end)
  @evidence_tokens Map.new(@evidence, fn {token, v} -> {v, token} end)
  @cap_tokens Map.new(@caps, fn {token, v} -> {v, token} end)
  @expiry_tokens Map.new(@expiries, fn {token, v} -> {v, token} end)
  @revision_tokens Map.new(@revisions, fn {token, v} -> {v, token} end)

  FormalVectors.replay(@vectors, __MODULE__)

  test "the reader takes the committed vectors of I0, each probe a code per event" do
    file = FormalVectors.read!(@vectors)
    assert file.obligation == "group_buy_core.binding"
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
    {:ok, state} = BindingRound.new(@offer, @now)
    state
  end

  # γ: construct only.

  @impl true
  def gamma(["send", a, i, x, c | command], gate, index, _ctx) do
    fields =
      command
      |> command_fields()
      |> Map.merge(%{
        id: if(i == "id", do: fresh(index), else: flag!(i, "noid", "")),
        expected_version:
          if(c == "current", do: gate.version, else: flag!(c, "stale", gate.version + 1))
      })

    envelope(a, if(x == "exact", do: fields, else: flag!(x, "loose", Map.put(fields, :extra, 1))))
  end

  def gamma(["resend", a, s], gate, _index, _ctx) do
    command =
      case last(gate) do
        {_id, {_actor, command}} -> command
        nil -> %{expected_version: gate.version}
      end

    envelope(
      a,
      if(s == "same",
        do: command,
        else: flag!(s, "other", Map.put(command, :evidence_ref, @other_evidence))
      )
    )
  end

  def gamma(["malformed"], _gate, _index, _ctx), do: envelope("a", %{})

  defp envelope(a, command), do: %{actor: Map.fetch!(@buyers, a), command: command}

  defp fresh({:probe, i, j}), do: "probe-#{i}-#{j}"
  defp fresh(i) when is_integer(i), do: "event-#{i}"

  defp flag!(token, token, value), do: value

  defp command_fields(["pledge", b, i, ev, cap, expiry, revision]) do
    %{
      op: :pledge,
      pledge: %{
        id: Map.fetch!(@ids, i),
        buyer: Map.fetch!(@buyers, b),
        offer_id: @offer.id,
        offer_revision: Map.fetch!(@revisions, revision),
        quantity: 1,
        max_group_unit_minor: Map.fetch!(@caps, cap),
        expires_at: Map.fetch!(@expiries, expiry)
      },
      evidence_ref: Map.fetch!(@evidence, ev)
    }
  end

  defp command_fields(["withdraw", b, i, ev]) do
    %{
      op: :withdraw,
      buyer: Map.fetch!(@buyers, b),
      pledge_id: Map.fetch!(@ids, i),
      evidence_ref: Map.fetch!(@evidence, ev)
    }
  end

  # The gate's last admitted command, the one its version counts last.
  defp last(gate),
    do:
      Enum.find(gate.seen, fn {_id, {_actor, command}} ->
        command.expected_version == gate.version - 1
      end)

  # α_ev and α: read only.

  @impl true
  def alpha_event(%{actor: actor, command: command}, gate, _ctx) do
    a = Map.fetch!(@buyer_tokens, actor)

    case command do
      %{id: id} when is_map_key(gate.seen, id) ->
        case last(gate) do
          {^id, {_actor, ^command}} -> ["resend", a, "same"]
          {^id, {_actor, stored}} -> resend_other(a, command, stored)
          _ -> unread(command)
        end

      %{id: id, expected_version: v, op: _} when is_binary(id) ->
        i = if id == "", do: "noid", else: "id"
        x = if is_map_key(command, :extra), do: "loose", else: "exact"
        ["send", a, i, x, version(v, gate) | command_tokens(Map.delete(command, :extra))]

      %{expected_version: v} when map_size(gate.seen) == 0 and v == gate.version ->
        resend_other(a, command, %{expected_version: v})

      _ when map_size(command) == 0 and a == "a" ->
        ["malformed"]

      _ ->
        unread(command)
    end
  end

  defp resend_other(a, command, stored) do
    cond do
      command == stored -> ["resend", a, "same"]
      command == Map.put(stored, :evidence_ref, @other_evidence) -> ["resend", a, "other"]
      true -> unread(command)
    end
  end

  defp version(v, %{version: v}), do: "current"
  defp version(v, %{version: current}) when v == current + 1, do: "stale"

  defp command_tokens(%{op: :pledge, pledge: p, evidence_ref: ev} = command)
       when map_size(command) == 5 do
    [
      "pledge",
      Map.fetch!(@buyer_tokens, p.buyer),
      Map.fetch!(@id_tokens, p.id),
      Map.fetch!(@evidence_tokens, ev),
      Map.fetch!(@cap_tokens, p.max_group_unit_minor),
      Map.fetch!(@expiry_tokens, p.expires_at),
      Map.fetch!(@revision_tokens, p.offer_revision)
    ]
  end

  defp command_tokens(%{op: :withdraw, buyer: b, pledge_id: i, evidence_ref: ev} = command)
       when map_size(command) == 6 do
    [
      "withdraw",
      Map.fetch!(@buyer_tokens, b),
      Map.fetch!(@id_tokens, i),
      Map.fetch!(@evidence_tokens, ev)
    ]
  end

  defp unread(command), do: ["unread", inspect(command)]

  @impl true
  def alpha(gate, _ctx) do
    fields = [
      ["activated", to_string(gate.activated != nil)],
      ["version", Integer.to_string(gate.version)]
    ]

    pledges =
      for {_buyer, p} <- gate.pledges,
          do: ["pledges", Map.fetch!(@buyer_tokens, p.buyer), Map.fetch!(@id_tokens, p.id)]

    seen =
      for {_id, {actor, command}} <- gate.seen,
          do: [
            "seen",
            Integer.to_string(command.expected_version),
            Map.fetch!(@buyer_tokens, actor) | command_tokens(command)
          ]

    MapSet.new(fields ++ pledges ++ seen)
  end

  # The ghost of M the code does not hold.
  @impl true
  def pi(["boundAtActivation" | _]), do: nil
  def pi(line), do: line

  # The code's judge and fold, verbatim, and ρ.

  @impl true
  def judge(%{actor: actor, command: command}, gate) do
    case BindingRound.apply(gate, actor, command, @now) do
      {:ok, _next, :accepted} -> :ok
      other -> {:error, other}
    end
  end

  @impl true
  def fold(%{actor: actor, command: command}, gate) do
    {:ok, next, :accepted} = BindingRound.apply(gate, actor, command, @now)
    next
  end

  @impl true
  def rho(:ok, _envelope, _gate), do: ["ok"]
  def rho({:error, {:ok, gate, :duplicate}}, _envelope, gate), do: ["duplicate"]

  def rho({:error, {:error, reason}}, _envelope, _gate) when reason in @refusals,
    do: [Atom.to_string(reason)]

  def rho(other, _envelope, _gate), do: ["unexpected", inspect(other)]

  # BindingRound's commands are maps with an `op`, not typed envelopes, and no function of the
  # code lists them: the inventory is empty, and the registry names no reviewed one.
  @impl true
  def types, do: []

  @impl true
  def frame_types, do: []
end
