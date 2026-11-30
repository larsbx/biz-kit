unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule RestaurantCore.Formal.KeyFenceVectorsTest do
  @moduledoc """
  `restaurant_core.key_fence` (formal/registry.json) through RestaurantCore's own judge. Every
  committed vector of `BizKitKeyFence.P` on the restaurant link's events, which
  formal/lean/BizKitKeyFenceCheck.lean proves P computes, is replayed by
  `FormalVectors.replay/2`, one test per vector: a grant or its revocation is judged by
  `Admission.check/2` and folded by `Admission.fold/2`, a role declaration is judged by
  `Admission.role_key_conflicts/3`; the driver owns every comparison. This module is the
  adapter (formal_layer §4.3 C11), which builds and reads and never decides a verdict:

    * γ (`gamma/4`) builds the envelope of an event at ι₀ or ι₁, signed by its chapter's
      anchor governance key, never a model key;
    * α_ev (`alpha_event/3`) reads an envelope back as its event; α (`alpha/2`) reads the
      gate's restaurant grants, revoked or not, for the model's keys only; π (`pi/1`) drops
      the role keys and the ghost `rx` lines;
    * ρ (`rho/3`) names the code's result; `:restaurant_key_already_granted` has two causes,
      so it asks `Admission.admit/3` first, and a fence refusal is the first rule of
      `Admission.key_conflicts/2`, whose refusal in `@refusals` it must be.

  Role keys are the gate's environment, not compared: `fold/2` writes a declaration into
  `role_keys` and forgets a revoked one, as coop_substrate's Membership does, and
  coop_substrate.key_fence links that fold. No RestaurantCore function judges a role
  revocation, and the vectors revoke declared slots only, so `judge/2` admits one. Nothing
  outside this app is read. Establishes: on these histories, RestaurantCore refuses and folds
  as P, rule by rule. Not: other histories, role-slot refusals, signatures.
  """
  use ExUnit.Case, async: true

  require FormalVectors

  alias RestaurantCore.Admission

  @behaviour FormalVectors.Adapter

  @vectors Path.expand("../fixtures/formal/key_fence.vec", __DIR__)

  @chapters %{"a" => "chapter-a", "b" => "chapter-b"}
  @tenants %{
    "t1" => "11111111-1111-4111-8111-111111111111",
    "t2" => "22222222-2222-4222-8222-222222222222"
  }
  @keys ~w(k1 k2 k3 k4)
  @declare "RoleKeyDeclared"
  @revoke_role "RoleKeyRevoked"
  @device_grant "RestaurantDeviceGrantedV1"
  @dispatch_grant "RestaurantDispatchGrantedV1"
  @revoke_grant "RestaurantDeviceRevokedV1"
  @grants [@device_grant, @dispatch_grant]
  # The refusal of each key rule, fixed here rather than read from Admission.refusal/1, so
  # that a changed refusal is `unexpected`.
  @refusals %{
    device_dispatch_key_reuse: :key_not_separate,
    device_role_key_reuse: :key_not_separate,
    dispatch_role_key_reuse: :key_not_separate,
    dispatch_cross_tenant_key_reuse: :key_not_separate,
    merchant_key_reuse: :restaurant_key_already_granted
  }

  @chapter_atoms Map.new(@chapters, fn {atom, id} -> {id, atom} end)
  @tenant_atoms Map.new(@tenants, fn {atom, id} -> {id, atom} end)

  FormalVectors.replay(@vectors, __MODULE__)

  test "the reader takes the committed vectors of both instances, each probe a code per event" do
    file = FormalVectors.read!(@vectors)
    assert file.obligation == "restaurant_core.key_fence"
    assert file.vectors |> Enum.map(& &1.instance) |> Enum.uniq() |> Enum.sort() == ["I0", "I1"]

    for vector <- file.vectors, step <- vector.steps, codes <- step.probes do
      assert length(codes) == length(Map.fetch!(file.alphabet, vector.instance))
      assert Enum.all?(codes, &Map.has_key?(file.codes, &1))
    end
  end

  @impl true
  def setup(_ctx) do
    keys = Map.new(@keys, &{&1, bytes("key " <> &1)})

    %{
      anchors:
        Map.new(@chapters, fn {c, _} ->
          {c, %{role: "governance", key_id: "anchor", pubkey: bytes("anchor " <> c)}}
        end),
      keys: keys,
      names: Map.new(keys, fn {k, pubkey} -> {pubkey, k} end)
    }
  end

  defp bytes(name), do: :crypto.hash(:sha256, "restaurant_core.key_fence " <> name)

  @impl true
  def genesis("plain", _instance, ctx) do
    %{
      role_keys:
        Map.new(ctx.anchors, fn {c, anchor} ->
          {{chapter(c), "governance"}, %{anchor.key_id => anchor.pubkey}}
        end),
      restaurant: Admission.init()
    }
  end

  # γ: construct only.

  @impl true
  def gamma(["declare", c, s, k], _gate, _index, ctx),
    do:
      envelope(ctx, c, @declare, %{
        "role" => s,
        "key_id" => "slot-" <> s,
        "pubkey" => pubkey(ctx, k)
      })

  def gamma(["revoke_role", c, s], _gate, _index, ctx),
    do: envelope(ctx, c, @revoke_role, %{"role" => s, "key_id" => "slot-" <> s})

  def gamma(["device", c, m, i, k], _gate, _index, ctx),
    do:
      envelope(ctx, c, @device_grant, %{
        "merchant_id" => m,
        "device_id" => "device-#{m}-#{i}",
        "key_id" => i,
        "pubkey" => pubkey(ctx, k),
        "actor" => "staff",
        "actions" => ["accept"]
      })

  def gamma(["dispatch", c, m, i, k, t], _gate, _index, ctx),
    do:
      envelope(ctx, c, @dispatch_grant, %{
        "merchant_id" => m,
        "tenant_id" => Map.fetch!(@tenants, t),
        "key_id" => i,
        "pubkey" => pubkey(ctx, k)
      })

  def gamma(["revoke_grant", c, m, i], _gate, _index, ctx),
    do: envelope(ctx, c, @revoke_grant, %{"merchant_id" => m, "key_id" => i})

  defp envelope(ctx, c, type, payload),
    do: %{
      type: type,
      chapter_id: chapter(c),
      signers: [Map.fetch!(ctx.anchors, c)],
      payload: payload
    }

  defp chapter(c), do: Map.fetch!(@chapters, c)
  defp pubkey(ctx, k), do: {:bytes, Map.fetch!(ctx.keys, k)}

  # α_ev and α: read only, every lookup total on the instance.

  @impl true
  def alpha_event(%{type: type, chapter_id: ch, payload: p}, _gate, ctx) do
    c = chapter_atom(ch)
    key = fn -> key(ctx, p["pubkey"]) end

    case type do
      @declare ->
        ["declare", c, p["role"], key.()]

      @revoke_role ->
        ["revoke_role", c, p["role"]]

      @device_grant ->
        ["device", c, p["merchant_id"], p["key_id"], key.()]

      @dispatch_grant ->
        ["dispatch", c, p["merchant_id"], p["key_id"], key.(), tenant(p["tenant_id"])]

      @revoke_grant ->
        ["revoke_grant", c, p["merchant_id"], p["key_id"]]
    end
  end

  @impl true
  def alpha(gate, ctx) do
    for {{ch, m, i}, grant} <- gate.restaurant.grants,
        line <- grant_lines(chapter_atom(ch), m, i, key(ctx, grant.pubkey), grant),
        into: MapSet.new(),
        do: line
  end

  defp grant_lines(c, m, i, k, grant) do
    side =
      if grant.actor == :dispatch, do: ["dispatch", tenant(grant.tenant)], else: ["device", "-"]

    revoked = if Map.get(grant, :revoked, false), do: [["x", "revoked", c, m, i]], else: []
    [["r", "grant", c, m, i, k | side] | revoked]
  end

  defp chapter_atom(ch), do: Map.fetch!(@chapter_atoms, ch)
  defp key(ctx, {:bytes, pubkey}), do: key(ctx, pubkey)
  defp key(ctx, pubkey), do: Map.fetch!(ctx.names, pubkey)
  defp tenant(id), do: Map.fetch!(@tenant_atoms, id)

  # Role keys are environment and `rx` lines ghosts: neither is compared.
  @impl true
  def pi(["r", "grant" | _] = line), do: line
  def pi(["x", "revoked" | _] = line), do: line
  def pi(["r", "role" | _]), do: nil
  def pi(["rx" | _]), do: nil

  # The code's judge and fold, verbatim, the role keys' environment, and ρ.

  @impl true
  def judge(%{type: @declare, chapter_id: ch, payload: p}, gate) do
    case Admission.role_key_conflicts(gate, ch, p["pubkey"]) do
      [] -> :ok
      conflicts -> {:error, {:role_key_conflicts, conflicts}}
    end
  end

  def judge(%{type: @revoke_role}, _gate), do: :ok
  def judge(env, gate), do: Admission.check(env, gate)

  @impl true
  def fold(%{type: @declare, chapter_id: ch, payload: %{"pubkey" => {:bytes, key}} = p}, gate),
    do: put_in(gate, [:role_keys, Access.key({ch, p["role"]}, %{}), p["key_id"]], key)

  def fold(%{type: @revoke_role, chapter_id: ch, payload: p}, gate),
    do:
      update_in(
        gate,
        [:role_keys, Access.key({ch, p["role"]}, %{})],
        &Map.delete(&1, p["key_id"])
      )

  def fold(env, gate), do: %{gate | restaurant: Admission.fold(env, gate)}

  @impl true
  def rho(:ok, _env, _gate), do: ["ok"]

  def rho({:error, :restaurant_key_already_granted} = result, %{type: type} = env, gate)
      when type in @grants do
    case Admission.admit(env, gate.role_keys, gate.restaurant) do
      {:error, :restaurant_key_already_granted} -> ["domain", "grant_key_id_used"]
      _ -> fence(result, env, gate)
    end
  end

  def rho({:error, reason} = result, env, gate)
      when reason in [:key_not_separate, :restaurant_key_already_granted],
      do: fence(result, env, gate)

  def rho({:error, {:role_key_conflicts, [{rule, _held} | _]}}, _env, _gate)
      when is_map_key(@refusals, rule),
      do: ["fence", Atom.to_string(rule)]

  def rho({:error, reason}, _env, _gate) when is_atom(reason),
    do: ["domain", Atom.to_string(reason)]

  def rho(other, _env, _gate), do: unexpected(other)

  defp fence({:error, reason} = result, env, gate) do
    with [{rule, _held} | _] <- Admission.key_conflicts(env, gate),
         {:ok, ^reason} <- Map.fetch(@refusals, rule) do
      ["fence", Atom.to_string(rule)]
    else
      _ -> unexpected(result)
    end
  end

  defp unexpected(result), do: ["unexpected", inspect(result)]

  @impl true
  def types, do: Map.keys(Admission.event_types())

  @impl true
  def frame_types, do: []
end
