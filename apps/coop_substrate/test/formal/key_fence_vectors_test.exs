unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule CoopSubstrate.Formal.KeyFenceVectorsTest do
  @moduledoc """
  `coop_substrate.key_fence` (formal/registry.json) through the append gate. Every committed
  vector of `BizKitKeyFence.P`, which formal/lean/BizKitKeyFenceCheck.lean proves P computes,
  is replayed by `FormalVectors.replay/2`, one test per vector, against the code's judge
  (`Procurement.live_check/2`, then `Validity.check/2`; the Log also runs `Scf.live_check/2`
  and `GroupBuys.live_check/2`, `:ok` on every type of γ's image, between them) and fold
  (`AdmissionGate.handle_event/2`); the driver owns every comparison. This module is the
  adapter (formal_layer §4.2), which builds and reads and never decides a verdict:

    * γ (`gamma/4`) builds the envelope of an event at ι₀ or ι₁, signed by its chapter's
      anchor governance key, never a model key; versions and revisions come from the gate,
      and `frame <f>` is an envelope of the f-th of `frame_types/0`, which fold into the gate
      and which the fence does not read;
    * α_ev (`alpha_event/3`) reads an envelope back as its event; α (`alpha/2`) reads the
      gate's role keys, restaurant grants, dispatchers and every route or operator version
      admitted active, for the model's keys only; π (`pi/1`) drops the ghosts (`fresh`,
      `deactivated`, revoked role keys);
    * ρ (`rho/3`) names the code's result; `:restaurant_key_already_granted` has two causes,
      so it asks `RestaurantCore.Admission.admit/3` first, and a fence refusal is the first
      rule of `KeyFence.conflicts/2`, whose refusal in `@refusals` it must be.

  Nothing outside this app is read. Establishes: on these histories, the gate refuses and
  folds as P, rule by rule. Not: other histories, envelopes outside γ's image, the Log's
  other live checks and its path beyond `Validity.check/2`, signatures, keys bound by event
  types the fence does not hold (`@unfenced`: member keys, task grants, group-buy keys,
  interview consents, an SCF accountant's).
  """
  use ExUnit.Case, async: true

  require FormalVectors

  alias CoopSubstrate.{Crypto, KeyFence, Log, LogCase, Procurement, ProcurementDispatch, Scf}
  alias CoopSubstrate.Projections.AdmissionGate
  alias CoopSubstrate.Protocol.{TypeRegistry, Validity}
  alias RestaurantCore.Admission, as: Restaurant

  @behaviour FormalVectors.Adapter

  @vectors Path.expand("../fixtures/formal/key_fence.vec", __DIR__)
  @now 1_800_000_000_000

  @chapters %{"a" => "chapter-genesis", "b" => "chapter-two"}
  @tenants %{
    "t1" => "11111111-1111-4111-8111-111111111111",
    "t2" => "22222222-2222-4222-8222-222222222222"
  }
  # The instance table, as the file's header gives it from P's instances: a dispatcher atom
  # names a (tenant, key id), which P does not read and the generator pairs twins by.
  @dispatcher_line ~r/^# dispatcher (\S+) (\S+) tenant=(\S+) key_id=(\S+)$/m
  @dispatchers @dispatcher_line
               |> Regex.scan(File.read!(@vectors), capture: :all_but_first)
               |> Map.new(fn [_instance, x, t, i] -> {x, {t, i}} end)
  @keys ~w(k1 k2 k3 k4)
  @frame_types ~w(RestaurantMenuPublishedV1 ProcurementBusinessEnrolledV1)
  # Quint's PRE_FENCE, folded unjudged as an appender without the fence did.
  @inits %{"plain" => [], "seeded" => [~w(route a c1 k1 on), ~w(operator a c1 o1 k1 on)]}
  @grants ~w(RestaurantDeviceGrantedV1 RestaurantDispatchGrantedV1)
  @claims ~w(ProcurementDispatchRouteV1 ProcurementOperatorGrantedV1)
  # The operator-visible refusal of each fence rule, fixed here rather than read from
  # KeyFence.refusal/1, so that a changed refusal is `unexpected`.
  @refusals %{
    device_dispatch_key_reuse: :key_not_separate,
    device_role_key_reuse: :key_not_separate,
    dispatch_role_key_reuse: :key_not_separate,
    dispatch_cross_tenant_key_reuse: :key_not_separate,
    merchant_key_reuse: :restaurant_key_already_granted,
    holder_key_reuse: :key_not_separate
  }
  # The production types with a :pubkey field, by whether the fence holds the key they bind.
  @fenced ~w(DispatchDispatcherGrantedV1 ProcurementDispatchRouteV1 ProcurementOperatorGrantedV1
             RestaurantDeviceGrantedV1 RestaurantDispatchGrantedV1 RoleKeyDeclared)
  @unfenced ~w(GroupBuyEscrowProviderAuthorizedV1 GroupBuyEscrowProviderPinnedV1
               GroupBuyMemberAuthorizedV1 GroupBuyPrivateReadV1 GroupBuySellerAuthorizedV1
               InterviewConsentGranted KeyRecoveryRotated KeyRotated MemberRegistered
               ScfAccountantGrantedV1 TaskDelegationGrantedV1 TaskOperatorGrantedV1
               TaskReviewerGrantedV1 TaskSuggesterGrantedV1)
  # A payload field's value by its kind: every flag true, so a slot is active.
  @samples %{
    string: "s",
    int: 1,
    bool: true,
    any: %{},
    bytes: {:bytes, <<0::256>>},
    hash: {:bytes, <<0::256>>},
    pubkey: {:bytes, <<0::256>>}
  }

  @chapter_atoms Map.new(@chapters, fn {atom, id} -> {id, atom} end)
  @tenant_atoms Map.new(@tenants, fn {atom, id} -> {id, atom} end)
  @dispatcher_atoms Map.new(@dispatchers, fn {atom, entry} -> {entry, atom} end)

  FormalVectors.replay(@vectors, __MODULE__)

  test "the reader takes the committed vectors of both instances, each probe a code per event" do
    file = FormalVectors.read!(@vectors)
    assert file.obligation == "coop_substrate.key_fence"
    assert file.vectors |> Enum.map(& &1.instance) |> Enum.uniq() |> Enum.sort() == ["I0", "I1"]

    for vector <- file.vectors, step <- vector.steps, codes <- step.probes do
      assert length(codes) == length(Map.fetch!(file.alphabet, vector.instance))
      assert Enum.all?(codes, &Map.has_key?(file.codes, &1))
    end
  end

  test "TY pins the production type inventory, without the types test_helper.exs injects" do
    assert types() == TypeRegistry.types() -- ["TestBilateralEvent"]
  end

  test "TY holds every type the appender registers at boot" do
    assert Application.fetch_env!(:coop_substrate, :boot_event_types) == Log.event_types()
    assert Map.keys(Log.event_types()) -- types() == []
  end

  test "setup/1 has made every registration the appender makes at boot" do
    registered = TypeRegistry.types()
    :ok = Log.register_types!()
    assert TypeRegistry.types() == registered
  end

  # The moduledoc's Not: item of that name, whose types are @unfenced: this test and the next pin
  # them. Of the production types with a :pubkey field, the fence holds the key of exactly @fenced
  # (KeyFence.holder/1 of an active event); a new key-binding type, or a fenced one of @unfenced,
  # fails here until @unfenced names it. Nothing here reads registry.json: its not_established
  # item of that name is kept equal to @unfenced and the Not: item by review.
  test "keys bound by event types the fence does not hold: exactly the item's types" do
    holders =
      for type <- types(),
          {:ok, %{payload: p}} = TypeRegistry.spec(type),
          fields = Map.merge(p.optional, p.required),
          :pubkey in Map.values(fields) do
        payload = Map.new(fields, fn {field, kind} -> {field, Map.fetch!(@samples, kind)} end)
        {type, KeyFence.holder(%{type: type, chapter_id: chapter("a"), payload: payload})}
      end

    {held, unheld} = Enum.split_with(holders, &elem(&1, 1))
    assert {Enum.map(held, &elem(&1, 0)), Enum.map(unheld, &elem(&1, 0))} == {@fenced, @unfenced}
  end

  test "keys bound by event types the fence does not hold: no holder holds an SCF accountant's" do
    ctx = __MODULE__.setup(%{})
    key = ctx.keys["k1"]

    grant =
      sign(ctx, "a", "ScfAccountantGrantedV1", %{
        "entity_id" => "e1",
        "accountant_id" => "a1",
        "key_id" => "accountant-a1",
        "pubkey" => {:bytes, key},
        "active" => true,
        "expires_at_ms" => @now + 3_600_000,
        "expected_version" => 0
      })

    book = sign(ctx, "a", "ScfBookOpenedV1", %{"entity_id" => "e1", "first_year" => 2026})
    gate = Enum.reduce([book, grant], genesis("plain", "I0", ctx), &fold/2)
    declare = gamma(["declare", "a", "steward", "k1"], gate, 0, ctx)

    assert [%{pubkey: ^key, active: true}] = Map.values(Scf.state(gate).grants)
    assert KeyFence.holder(grant) == nil
    assert KeyFence.holdings(gate, chapter("a"), key) == []
    assert KeyFence.conflicts(declare, gate) == []
  end

  test "the dispatcher table is the header's, one entry per atom, for every instance" do
    text = File.read!(@vectors)
    instances = text |> FormalVectors.parse!() |> Map.fetch!(:alphabet)
    rows = Regex.scan(@dispatcher_line, text, capture: :all_but_first)

    named =
      for {_, events} <- instances, ["dispatcher" | _] = e <- events, uniq: true, do: List.last(e)

    assert rows |> Enum.map(&hd/1) |> Enum.uniq() |> Enum.sort() == Enum.sort(Map.keys(instances))
    assert Map.new(rows, fn [_instance, x, t, i] -> {x, {t, i}} end) == @dispatchers
    assert rows |> Enum.map(&tl/1) |> Enum.uniq() |> length() == map_size(@dispatchers)
    assert map_size(@dispatcher_atoms) == map_size(@dispatchers)
    assert Enum.sort(named) == Enum.sort(Map.keys(@dispatchers))
  end

  @impl true
  def setup(_ctx) do
    CoopSubstrate.ProcurementTestClock.set(@now)
    :ok = Log.register_types!()
    keys = Map.new(@keys, &{&1, Crypto.pubkey_from_seed(seed(&1))})

    %{
      anchors: Map.new(@chapters, fn {c, _} -> {c, anchor(c)} end),
      keys: keys,
      names: Map.new(keys, fn {k, pubkey} -> {pubkey, k} end)
    }
  end

  defp seed(name), do: :crypto.hash(:sha256, "coop_substrate.key_fence " <> name)

  defp anchor(c) do
    seed = seed("anchor " <> c)

    %{
      seed: seed,
      signer: %{role: "governance", key_id: "anchor", pubkey: Crypto.pubkey_from_seed(seed)}
    }
  end

  @impl true
  def genesis(init, _instance, ctx) do
    declared =
      Enum.reduce(@chapters, AdmissionGate.init(), fn {c, _}, gate ->
        %{key_id: key_id, pubkey: pubkey} = ctx.anchors[c].signer
        payload = %{"role" => "governance", "key_id" => key_id, "pubkey" => {:bytes, pubkey}}
        fold(sign(ctx, c, "RoleKeyDeclared", payload), gate)
      end)

    @inits
    |> Map.fetch!(init)
    |> Enum.reduce(declared, &fold(gamma(&1, &2, :genesis, ctx), &2))
  end

  # γ: construct only.

  @impl true
  def gamma(["declare", c, s, k], _gate, _index, ctx),
    do:
      sign(ctx, c, "RoleKeyDeclared", %{
        "role" => s,
        "key_id" => "slot-" <> s,
        "pubkey" => pubkey(ctx, k)
      })

  def gamma(["revoke_role", c, s], _gate, _index, ctx),
    do: sign(ctx, c, "RoleKeyRevoked", %{"role" => s, "key_id" => "slot-" <> s})

  def gamma(["device", c, m, i, k], _gate, _index, ctx),
    do:
      sign(ctx, c, "RestaurantDeviceGrantedV1", %{
        "merchant_id" => m,
        "device_id" => "device-#{m}-#{i}",
        "key_id" => i,
        "pubkey" => pubkey(ctx, k),
        "actor" => "staff",
        "actions" => ["accept"]
      })

  def gamma(["dispatch", c, m, i, k, t], _gate, _index, ctx),
    do:
      sign(ctx, c, "RestaurantDispatchGrantedV1", %{
        "merchant_id" => m,
        "tenant_id" => Map.fetch!(@tenants, t),
        "key_id" => i,
        "pubkey" => pubkey(ctx, k)
      })

  def gamma(["revoke_grant", c, m, i], _gate, _index, ctx),
    do: sign(ctx, c, "RestaurantDeviceRevokedV1", %{"merchant_id" => m, "key_id" => i})

  def gamma(["dispatcher", c, k, x], _gate, _index, ctx) do
    {t, key_id} = Map.fetch!(@dispatchers, x)

    sign(ctx, c, "DispatchDispatcherGrantedV1", %{
      "tenant_id" => Map.fetch!(@tenants, t),
      "dispatcher_id" => "dispatcher-" <> x,
      "key_id" => key_id,
      "pubkey" => pubkey(ctx, k)
    })
  end

  def gamma(["route", c, p, k, on], gate, _index, ctx) do
    route = ProcurementDispatch.route(Procurement.state(gate), chapter(c), p)

    sign(ctx, c, "ProcurementDispatchRouteV1", %{
      "cooperative_id" => p,
      "tenant_id" => @tenants["t1"],
      "site" => "North dock",
      "key_id" => "route-" <> p,
      "pubkey" => pubkey(ctx, k),
      "active" => active(on),
      "expected_version" => version(route)
    })
  end

  def gamma(["operator", c, p, o, k, on], gate, _index, ctx) do
    grant = Procurement.state(gate).grants[{chapter(c), p, o}]

    sign(ctx, c, "ProcurementOperatorGrantedV1", %{
      "cooperative_id" => p,
      "operator_id" => o,
      "key_id" => "operator-" <> o,
      "pubkey" => pubkey(ctx, k),
      "active" => active(on),
      "expires_at_ms" => @now + 3_600_000,
      "expected_version" => version(grant)
    })
  end

  def gamma(["frame", f], gate, _index, ctx),
    do: frame(Enum.fetch!(frame_types(), String.to_integer(f)), gate, ctx)

  defp frame("RestaurantMenuPublishedV1" = type, gate, ctx) do
    menu = Restaurant.menu(gate.restaurant, chapter("a"), "m1")

    sign(ctx, "a", type, %{
      "merchant_id" => "m1",
      "expected_revision" => if(menu, do: menu.revision, else: 0),
      "currency" => "EUR",
      "items" => [%{"id" => "tea", "sku" => "tea", "name" => "Tea", "price_minor" => 300}]
    })
  end

  defp frame("ProcurementBusinessEnrolledV1" = type, gate, ctx) do
    business = Procurement.state(gate).businesses[{chapter("a"), "c1", "b1"}]

    sign(ctx, "a", type, %{
      "cooperative_id" => "c1",
      "business_id" => "b1",
      "active" => true,
      "evidence_ref" => "enrolment",
      "expected_version" => version(business)
    })
  end

  defp sign(ctx, c, type, payload),
    do:
      LogCase.signed_event(Map.fetch!(ctx.anchors, c), type, payload,
        chapter_id: chapter(c),
        timestamp_ms: @now
      )

  defp chapter(c), do: Map.fetch!(@chapters, c)
  defp pubkey(ctx, k), do: {:bytes, Map.fetch!(ctx.keys, k)}
  defp active("on"), do: true
  defp active("off"), do: false
  defp version(nil), do: 0
  defp version(%{version: version}), do: version

  # α_ev and α: read only, every lookup total on the instance.

  @impl true
  def alpha_event(%{type: type, chapter_id: ch, payload: p}, _gate, ctx) do
    c = chapter_atom(ch)
    key = fn -> key(ctx, p["pubkey"]) end

    case type do
      "RoleKeyDeclared" ->
        ["declare", c, p["role"], key.()]

      "RoleKeyRevoked" ->
        ["revoke_role", c, p["role"]]

      "RestaurantDeviceGrantedV1" ->
        ["device", c, p["merchant_id"], p["key_id"], key.()]

      "RestaurantDispatchGrantedV1" ->
        ["dispatch", c, p["merchant_id"], p["key_id"], key.(), tenant(p["tenant_id"])]

      "RestaurantDeviceRevokedV1" ->
        ["revoke_grant", c, p["merchant_id"], p["key_id"]]

      "DispatchDispatcherGrantedV1" ->
        ["dispatcher", c, key.(), dispatcher(p["tenant_id"], p["key_id"])]

      "ProcurementDispatchRouteV1" ->
        ["route", c, p["cooperative_id"], key.(), on(p["active"])]

      "ProcurementOperatorGrantedV1" ->
        ["operator", c, p["cooperative_id"], p["operator_id"], key.(), on(p["active"])]

      frame ->
        ["frame", frame_types() |> Enum.find_index(&(&1 == frame)) |> Integer.to_string()]
    end
  end

  @impl true
  def alpha(gate, ctx) do
    anchors = Enum.map(ctx.anchors, fn {_, anchor} -> anchor.signer.pubkey end)

    roles =
      for {{ch, role}, ids} <- gate.role_keys,
          {_key_id, pubkey} <- ids,
          pubkey not in anchors,
          {c, k} = {chapter_atom(ch), key(ctx, pubkey)},
          line <- [["k", c, k, "core", "role"], ["r", "role", c, role, k]],
          do: line

    grants =
      for {{ch, m, i}, grant} <- gate.restaurant.grants,
          line <- grant_lines(chapter_atom(ch), m, i, key(ctx, grant.pubkey), grant),
          do: line

    dispatchers =
      for {{ch, tenant, key_id}, %{pubkey: pubkey}} <- gate.dispatch.dispatchers,
          x = dispatcher(tenant, key_id),
          do: ["k", chapter_atom(ch), key(ctx, pubkey), "dispatcher", x, "dispatcher", x]

    claims =
      for {_id, %{type: type, chapter_id: ch, payload: %{"active" => true} = p}} <-
            Procurement.state(gate).events,
          type in @claims,
          do: ["k", chapter_atom(ch), key(ctx, p["pubkey"]) | holding(type, p["cooperative_id"])]

    MapSet.new(roles ++ grants ++ dispatchers ++ claims)
  end

  defp grant_lines(c, m, i, k, grant) do
    side =
      if grant.actor == :dispatch, do: ["dispatch", tenant(grant.tenant)], else: ["device", "-"]

    revoked = if Map.get(grant, :revoked, false), do: [["x", "revoked", c, m, i]], else: []
    [["k", c, k, "core", "grant"], ["r", "grant", c, m, i, k | side] | revoked]
  end

  defp holding("ProcurementDispatchRouteV1", p), do: ["route", p, "route", p]
  defp holding("ProcurementOperatorGrantedV1", p), do: ["operator", "operator", p]

  defp chapter_atom(ch), do: Map.fetch!(@chapter_atoms, ch)
  defp key(ctx, {:bytes, pubkey}), do: key(ctx, pubkey)
  defp key(ctx, pubkey), do: Map.fetch!(ctx.names, pubkey)
  defp tenant(id), do: Map.fetch!(@tenant_atoms, id)
  defp dispatcher(tenant, key_id), do: Map.fetch!(@dispatcher_atoms, {tenant(tenant), key_id})
  defp on(true), do: "on"
  defp on(false), do: "off"

  @impl true
  def pi(["k" | _] = line) do
    {kept, [ghost]} = Enum.split(line, -1)
    true = ghost in ~w(fresh seed)
    kept
  end

  def pi([ghost | _]) when ghost in ~w(d kx rx), do: nil
  def pi(["r" | _] = line), do: line
  def pi(["x", "revoked" | _] = line), do: line

  # The code's judge, the Log's checks but Scf.live_check/2 and GroupBuys.live_check/2, its
  # fold, and ρ.

  @impl true
  def judge(env, gate),
    do: with(:ok <- Procurement.live_check(env, gate), do: Validity.check(env, gate))

  @impl true
  def fold(env, gate), do: AdmissionGate.handle_event(env, gate)

  @impl true
  def rho(:ok, _env, _gate), do: ["ok"]

  def rho({:error, :restaurant_key_already_granted} = result, %{type: type} = env, gate)
      when type in @grants do
    case Restaurant.admit(env, gate.role_keys, gate.restaurant) do
      {:error, :restaurant_key_already_granted} -> ["domain", "grant_key_id_used"]
      _ -> fence(result, env, gate)
    end
  end

  def rho({:error, reason} = result, env, gate)
      when reason in [:key_not_separate, :restaurant_key_already_granted],
      do: fence(result, env, gate)

  def rho({:error, {reason, _role, _key_id}}, _env, _gate) when is_atom(reason),
    do: ["domain", Atom.to_string(reason)]

  def rho({:error, reason}, _env, _gate) when is_atom(reason),
    do: ["domain", Atom.to_string(reason)]

  def rho(other, _env, _gate), do: unexpected(other)

  defp fence({:error, reason} = result, env, gate) do
    with [{rule, _held} | _] <- KeyFence.conflicts(env, gate),
         {:ok, ^reason} <- Map.fetch(@refusals, rule) do
      ["fence", Atom.to_string(rule)]
    else
      _ -> unexpected(result)
    end
  end

  defp unexpected(result), do: ["unexpected", inspect(result)]

  # TY pins the production inventory. Production's `:extra_event_types` are those
  # `Log.register_types!/0` registers at boot; test_helper.exs injects test-only ones.
  @impl true
  def types do
    extras = Application.get_env(:coop_substrate, :extra_event_types, %{})
    TypeRegistry.types() -- (Map.keys(extras) -- Map.keys(Log.event_types()))
  end

  @impl true
  def frame_types, do: @frame_types
end
