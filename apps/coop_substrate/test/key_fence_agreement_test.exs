defmodule CoopSubstrate.KeyFenceAgreementTest do
  @moduledoc """
  P2: the key audit is the chapter key fence replayed. Over generated
  histories an appender without the fence could have committed, key IDs
  reused included, the audit finds a collision at exactly the positions where
  the append gate refuses with a fence refusal, and its first finding there
  names the rule that refusal comes from. A history the fence admitted audits
  clean. Pure: no Log, no database.
  """
  use ExUnit.Case, async: false
  use ExUnitProperties

  import CoopSubstrate.LogCase, only: [new_member: 0, new_member: 1, signed_event: 4]

  alias CoopSubstrate.{Constants, KeyFence, Procurement, ProcurementDispatch, Scf}
  alias CoopSubstrate.{ProcurementTestClock, RestaurantKeyAudit}
  alias CoopSubstrate.Projections.AdmissionGate
  alias CoopSubstrate.Protocol.{Envelope, Validity}

  @chapters ~w(chapter-genesis chapter-two)
  @tenants ~w(11111111-1111-1111-1111-111111111111 22222222-2222-2222-2222-222222222222)
  @fence [{:error, :key_not_separate}, {:error, :restaurant_key_already_granted}]
  @restaurant Map.keys(RestaurantCore.Admission.event_types())
  @dispatch Map.keys(DispatchCore.Admission.event_types())
  @scf Map.keys(Scf.event_types())
  @grants ~w(RestaurantDeviceGrantedV1 RestaurantDispatchGrantedV1)
  @now 1_800_000_000_000

  # The claim classes each rule can find, every one of which P2 must see, so a
  # filter that hides one class's refusals fails the run.
  @found_by %{
    holder_key_reuse:
      ~w(restaurant_device restaurant_dispatch governance_key role_key dispatcher)a ++
        ~w(procurement_route procurement_operator scf_accountant)a,
    merchant_key_reuse: ~w(restaurant_device restaurant_dispatch)a,
    device_dispatch_key_reuse: ~w(restaurant_device restaurant_dispatch)a,
    device_role_key_reuse: ~w(restaurant_device governance_key role_key)a,
    dispatch_role_key_reuse: ~w(restaurant_dispatch governance_key role_key)a,
    dispatch_cross_tenant_key_reuse: ~w(restaurant_dispatch)a
  }

  setup do
    ProcurementTestClock.set(@now)
    :ok = Procurement.register_types!()
    :ok = Scf.register_types!()
  end

  property "P2: the audit finds a collision exactly where the fence refuses" do
    pool = pool()
    {:ok, seen} = Agent.start_link(fn -> MapSet.new() end)

    check all(intents <- list_of(intent(), max_length: 30), max_runs: 200) do
      history = history(intents, pool, &(&1 in [:ok | @fence]))
      findings = audit(history).historical_violations
      rules = Enum.group_by(findings, & &1.event.global_seq, & &1.rule)

      refused =
        for {env, verdict} <- history, verdict != :ok, into: %{}, do: {env.global_seq, verdict}

      assert Enum.sort(Map.keys(rules)) == Enum.sort(Map.keys(refused))

      for {position, [rule | _]} <- rules,
          do: assert(refused[position] == {:error, KeyFence.refusal(rule)})

      covered = MapSet.union(MapSet.new(findings, &{&1.event.class, &1.rule}), reused(history))
      Agent.update(seen, &MapSet.union(&1, covered))

      assert audit(history(intents, pool, &(&1 == :ok))).violation_count == 0
    end

    # Every rule finds every claim class it can, and each kind of key ID is
    # bound twice somewhere.
    assert Enum.sort(Map.keys(@found_by)) == Enum.sort(KeyFence.rules())
    pairs = for {rule, classes} <- @found_by, class <- classes, do: {class, rule}
    assert MapSet.subset?(MapSet.new(pairs ++ ~w(role grant dispatcher)a), Agent.get(seen, & &1))
  end

  defp audit(history) do
    events = for {env, _verdict} <- history, do: env
    audit = Enum.reduce(events, RestaurantKeyAudit.init(), &RestaurantKeyAudit.handle_event/2)
    RestaurantKeyAudit.report(audit, %{global_seq: length(events), global_hash: nil})
  end

  # Each chapter's governance key is declared first, then its SCF books e1 and
  # e2 are opened; chapter-genesis's governance key is one of the four keys
  # every claim draws from.
  defp pool do
    govs = Map.new(@chapters, &{&1, new_member("governance")})
    gov = govs["chapter-genesis"]

    declarations =
      for {ch, g} <- govs,
          do: {:event, declaration(govs, ch, g.signer.key_id, pubkey(g), "governance")}

    books =
      for ch <- @chapters,
          entity <- ~w(e1 e2),
          do:
            {:event,
             sign(govs, ch, "ScfBookOpenedV1", %{"entity_id" => entity, "first_year" => 2026})}

    genesis = declarations ++ books

    %{
      govs: govs,
      genesis: genesis,
      keys: Enum.map([gov | for(_ <- 1..3, do: new_member())], &pubkey/1)
    }
  end

  # Key IDs come from small pools, so a role key ID is declared again after its
  # revocation, and a grant or dispatcher key ID serves two merchants or tenants.
  defp intent do
    chapter = member_of(@chapters)
    key = integer(0..3)
    tenant = member_of(@tenants)
    merchant = member_of(~w(m1 m2))
    grant = member_of(~w(g1 g2 g3))
    active = frequency([{3, constant(true)}, {1, constant(false)}])
    role = member_of(Constants.declarable_roles())

    frequency([
      {2, tuple({constant(:role), chapter, key, role, member_of(~w(r1 r2))})},
      {2, tuple({constant(:revoke_role), chapter, integer(0..7)})},
      {1, tuple({constant(:device), chapter, key, merchant, grant})},
      {2, tuple({constant(:dispatch), chapter, key, merchant, tenant, grant})},
      {1, tuple({constant(:revoke_grant), chapter, integer(0..7)})},
      {1, tuple({constant(:dispatcher), chapter, key, tenant, member_of(~w(d1 d2))})},
      {1, tuple({constant(:route), chapter, key, member_of(~w(c1 c2)), active})},
      {2,
       tuple(
         {constant(:operator), chapter, key, member_of(~w(c1 c2)), member_of(~w(o1 o2)), active}
       )},
      {2,
       tuple(
         {constant(:accountant), chapter, key, member_of(~w(e1 e2)), member_of(~w(a1 a2)), active}
       )}
    ])
  end

  # The genesis, then each intent as a signed event against the gate the kept
  # events leave, positioned as the Log assigns it and judged as the append
  # gate judges it: `[{event, verdict}]`. An event is kept once its own domain
  # admits it, as any appender would, and `keep?` accepts the verdict. A domain
  # refusal must be the append gate's own, so the filter hides no refusal of
  # the fence's. Without the fence, its refusals would have been committed.
  defp history(intents, pool, keep?) do
    (pool.genesis ++ intents)
    |> Enum.reduce({[], AdmissionGate.init()}, fn intent, {kept, gate} ->
      with %Envelope{} = env <- event(intent, gate, pool),
           env = position(env, kept),
           :ok <- as_gate(domain(env, gate), env, gate),
           verdict = Validity.check(env, gate),
           true <- keep?.(verdict) do
        {[{env, verdict} | kept], AdmissionGate.handle_event(env, gate)}
      else
        _ -> {kept, gate}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # The event's own domain, which every appender applies. A grant's refuses a
  # key ID its merchant already holds with the fence's own refusal, so the
  # verdict alone cannot tell the two apart. A role key's domain is Validity's,
  # which refuses before the fence and never with a fence refusal, so `keep?`
  # drops it.
  defp domain(%{type: type} = env, gate) when type in @restaurant do
    with {:ok, _} <- RestaurantCore.Admission.admit(env, gate.role_keys, gate.restaurant),
         do: :ok
  end

  defp domain(%{type: type} = env, gate) when type in @dispatch,
    do: DispatchCore.Admission.check(env, gate)

  defp domain(%{type: type} = env, gate) when type in @scf, do: Scf.live_check(env, gate)

  defp domain(env, gate), do: Procurement.live_check(env, gate)

  defp as_gate(:ok, _env, _gate), do: :ok
  defp as_gate(refused, env, gate), do: ^refused = Validity.check(env, gate)

  # The kinds of key ID bound twice in a chapter: a role key ID declared again,
  # a grant key ID under two merchants, a dispatcher key ID under two tenants.
  defp reused(history) do
    for {{kind, _, _}, [_, _ | _]} <- Enum.group_by(history, &key_id(elem(&1, 0))),
        into: MapSet.new(),
        do: kind
  end

  defp key_id(%{type: "RoleKeyDeclared", chapter_id: ch, payload: p}),
    do: {:role, ch, {p["role"], p["key_id"]}}

  defp key_id(%{type: type, chapter_id: ch, payload: p}) when type in @grants,
    do: {:grant, ch, p["key_id"]}

  defp key_id(%{type: "DispatchDispatcherGrantedV1", chapter_id: ch, payload: p}),
    do: {:dispatcher, ch, p["key_id"]}

  defp key_id(_env), do: nil

  defp position(env, kept) do
    {:ok, stream} = Envelope.stream_id(env)

    Envelope.with_log_assignment(env, %{
      stream_id: stream,
      stream_seq: Enum.count(kept, fn {e, _} -> e.stream_id == stream end) + 1,
      global_seq: length(kept) + 1,
      prev_stream_hash: nil,
      prev_global_hash: nil
    })
  end

  defp event({:event, env}, _gate, _pool), do: env

  defp event({:role, ch, k, role, id}, _gate, pool),
    do: declaration(pool.govs, ch, id, key(pool, k), role)

  defp event({:device, ch, k, merchant, id}, _gate, pool) do
    sign(pool.govs, ch, "RestaurantDeviceGrantedV1", %{
      "merchant_id" => merchant,
      "device_id" => id,
      "key_id" => id,
      "pubkey" => key(pool, k),
      "actor" => "staff",
      "actions" => ["accept"]
    })
  end

  defp event({:dispatch, ch, k, merchant, tenant, id}, _gate, pool) do
    sign(pool.govs, ch, "RestaurantDispatchGrantedV1", %{
      "merchant_id" => merchant,
      "tenant_id" => tenant,
      "key_id" => id,
      "pubkey" => key(pool, k)
    })
  end

  defp event({:dispatcher, ch, k, tenant, id}, _gate, pool) do
    sign(pool.govs, ch, "DispatchDispatcherGrantedV1", %{
      "tenant_id" => tenant,
      "dispatcher_id" => id,
      "key_id" => id,
      "pubkey" => key(pool, k)
    })
  end

  defp event({:route, ch, k, coop, active}, gate, pool) do
    current = ProcurementDispatch.route(Procurement.state(gate), ch, coop)

    sign(pool.govs, ch, "ProcurementDispatchRouteV1", %{
      "cooperative_id" => coop,
      "tenant_id" => hd(@tenants),
      "site" => "North dock",
      "key_id" => "route-" <> coop,
      "pubkey" => key(pool, k),
      "active" => active,
      "expected_version" => if(current, do: current.version, else: 0)
    })
  end

  defp event({:operator, ch, k, coop, op, active}, gate, pool) do
    current = Procurement.state(gate).grants[{ch, coop, op}]

    sign(pool.govs, ch, "ProcurementOperatorGrantedV1", %{
      "cooperative_id" => coop,
      "operator_id" => op,
      "key_id" => "operator-" <> op,
      "pubkey" => key(pool, k),
      "active" => active,
      "expires_at_ms" => @now + 3_600_000,
      "expected_version" => if(current, do: current.version, else: 0)
    })
  end

  defp event({:accountant, ch, k, entity, id, active}, gate, pool) do
    current = Scf.state(gate).grants[{ch, entity, id}]

    sign(pool.govs, ch, "ScfAccountantGrantedV1", %{
      "entity_id" => entity,
      "accountant_id" => id,
      "key_id" => "accountant-" <> id,
      "pubkey" => key(pool, k),
      "active" => active,
      "expires_at_ms" => @now + 3_600_000,
      "expected_version" => if(current, do: current.version, else: 0)
    })
  end

  # A revocation picks one of the chapter's current role keys, never genesis.
  defp event({:revoke_role, ch, n}, gate, pool) do
    genesis = pool.govs[ch].signer.key_id

    declared =
      for {{^ch, role}, ids} <- gate.role_keys,
          key_id <- Map.keys(ids),
          key_id != genesis,
          do: {role, key_id}

    with {role, key_id} <- pick(declared, n),
         do: sign(pool.govs, ch, "RoleKeyRevoked", %{"role" => role, "key_id" => key_id})
  end

  defp event({:revoke_grant, ch, n}, gate, pool) do
    active =
      for {{^ch, merchant, key_id}, grant} <- gate.restaurant.grants,
          not Map.get(grant, :revoked, false),
          do: {merchant, key_id}

    with {merchant, key_id} <- pick(active, n),
         do:
           sign(pool.govs, ch, "RestaurantDeviceRevokedV1", %{
             "merchant_id" => merchant,
             "key_id" => key_id
           })
  end

  defp pick([], _n), do: nil
  defp pick(choices, n), do: Enum.at(Enum.sort(choices), rem(n, length(choices)))

  defp declaration(govs, ch, key_id, pubkey, role),
    do:
      sign(govs, ch, "RoleKeyDeclared", %{"role" => role, "key_id" => key_id, "pubkey" => pubkey})

  defp key(pool, k), do: Enum.at(pool.keys, k)
  defp pubkey(member), do: {:bytes, member.signer.pubkey}

  defp sign(govs, ch, type, payload),
    do: signed_event(govs[ch], type, payload, chapter_id: ch, timestamp_ms: @now)
end
