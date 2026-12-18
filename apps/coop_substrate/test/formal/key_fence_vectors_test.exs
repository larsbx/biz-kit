unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule CoopSubstrate.Formal.KeyFenceVectorsTest do
  @moduledoc """
  `coop_substrate.key_fence` (formal/registry.json) through the append gate. Every committed
  vector of `BizKitKeyFence.P`, which formal/lean/BizKitKeyFenceCheck.lean proves P computes,
  is replayed by `FormalVectors.replay/2`, one test per vector, against the code's judge (the
  Log's live checks in the Log's order, `Procurement.live_check/2`, `Scf.live_check/2` and
  `GroupBuys.live_check/2`, then `Validity.check/2`) and fold (`AdmissionGate.handle_event/2`);
  the driver owns every comparison. This module is the adapter (formal_layer §4.2), which
  builds and reads and never decides a verdict:

    * genesis (`genesis/3`) declares each chapter's anchor governance key and opens the SCF
      books of entities e1 and e2 in both chapters, then folds the init's events unjudged;
    * γ (`gamma/4`) builds the envelope of an event at ι₀ or ι₁, signed by its chapter's
      anchor governance key, never a model key; versions and revisions come from the gate,
      an accountant grant expires an hour after the injected clock, a catalog event is a
      merchant's `CommerceCatalogGrantedV1`, and `frame <f>` is an
      envelope of the f-th of `frame_types/0`, which fold into the gate and which the fence
      does not read;
    * α_ev (`alpha_event/3`) reads an envelope back as its event; α (`alpha/2`) reads the
      gate's role keys, restaurant grants, dispatchers, every route or operator version
      admitted active, every key an SCF accountant grant bound while active (the index
      `Scf.key_events/3` reads) and every key a merchant's catalog grant bound while active
      (the index `GroupBuys.catalog_key_events/3` reads), for the model's keys only; π (`pi/1`) drops the ghosts
      (`fresh`, `deactivated`, revoked role keys);
    * ρ (`rho/3`) names the code's result; `:restaurant_key_already_granted` has two causes,
      so it asks `RestaurantCore.Admission.admit/3` first, and a fence refusal is the first
      rule of `KeyFence.conflicts/2`, whose refusal in `@refusals` it must be.

  Nothing outside this app is read. Establishes: on these histories, the gate refuses and
  folds as P, rule by rule. Not: other histories, envelopes outside γ's image, the live
  checks' refusals (γ never produces them), the Log's path beyond `Validity.check/2`,
  signatures, keys bound by event types the fence does not hold (`@unfenced`: member keys,
  task grants, group-buy keys, interview consents), an expired SCF accountant grant (each
  one γ builds expires an hour after the injected clock).
  """
  use ExUnit.Case, async: true

  require FormalVectors

  alias CoopSubstrate.{
    Crypto,
    GroupBuys,
    KeyFence,
    Log,
    LogCase,
    Procurement,
    ProcurementDispatch,
    Scf
  }

  alias CoopSubstrate.Projections.AdmissionGate
  alias CoopSubstrate.Protocol.{TypeRegistry, Validity}
  alias RestaurantCore.Admission, as: Restaurant

  @behaviour FormalVectors.Adapter

  @vectors Path.expand("../fixtures/formal/key_fence.vec", __DIR__)
  @now 1_800_000_000_000

  @chapters %{"a" => "chapter-genesis", "b" => "chapter-two"}
  # The SCF entities, each with a book open in both chapters from genesis.
  @entities ~w(e1 e2)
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
  @fenced ~w(CommerceCatalogGrantedV1 DispatchDispatcherGrantedV1 ProcurementDispatchRouteV1
             ProcurementOperatorGrantedV1 RestaurantDeviceGrantedV1 RestaurantDispatchGrantedV1
             RoleKeyDeclared ScfAccountantGrantedV1)
  @unfenced ~w(GroupBuyEscrowProviderAuthorizedV1 GroupBuyEscrowProviderPinnedV1
               GroupBuyMemberAuthorizedV1 GroupBuyPrivateReadV1 GroupBuySellerAuthorizedV1
               InterviewConsentGranted KeyRecoveryRotated KeyRotated MemberRegistered
               TaskDelegationGrantedV1 TaskOperatorGrantedV1 TaskReviewerGrantedV1
               TaskSuggesterGrantedV1)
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

  # The moduledoc's Not: item of that name, whose types are @unfenced: this test pins them. Of
  # the production types with a :pubkey field, the fence holds the key of exactly @fenced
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

  # The walks draw accountant claims at random: this pins that the committed file holds, on
  # fenced steps, the patterns that kill the SCF code mutants of
  # formal/mutants/coop_substrate.key_fence.json. Each step is read with the model state before
  # it (`binds`: the final state with the later steps' deltas undone) and each accountant
  # slot's current key and flag (`rows`: the accountant grants admitted before it).
  test "the committed coop vectors hold fenced accountant claims, admitted and refused, at both instances" do
    steps = fenced_steps(FormalVectors.read!(@vectors))
    at = &(steps |> Enum.filter(&1) |> Enum.map(fn step -> step.instance end) |> Enum.uniq())
    on = &match?(%{event: ["accountant", _, _, _, _, "on"]}, &1)
    ok = &(&1.verdict == ["ok"])
    refused = &(&1.verdict == ["fence", "holder_key_reuse"])

    assert Enum.sort(at.(&(on.(&1) and ok.(&1)))) == ~w(I0 I1)
    assert Enum.sort(at.(&(on.(&1) and refused.(&1)))) == ~w(I0 I1)
    assert at.(&match?(%{event: ["accountant", _, _, _, _, "off"], verdict: ["ok"]}, &1)) != []
    # Another holder refused against an accountant.
    assert at.(&(refused.(&1) and not on.(&1) and others(&1, :accountants) != [])) != []
    # E-SCF-1: an accountant refused by other accountant ids alone.
    assert at.(&(on.(&1) and refused.(&1) and others(&1, :all) == others(&1, :accountants))) != []
    # E-SCF-2: an accountant admitted on a key it holds for another entity.
    assert at.(&(on.(&1) and ok.(&1) and own_elsewhere?(&1))) != []
    # E-SCF-6: refused by accountants alone, none of whose current versions is active on the
    # key (each rotated away or gone off): a fence of the current rows admits it.
    assert at.(&(refused.(&1) and stale_only?(&1))) != []
    # E-SCF-7: admitted on a key an accountant of another holder holds in the other chapter:
    # a fence blind to the chapter refuses it.
    assert at.(&(ok.(&1) and others(&1, :other_chapter) != [])) != []
    # The ι₁ walks each take a pair of `twins i1` (BizKitKeyFenceVectors.lean), whose #guard
    # pins only the list: two active grants on one chapter's key, of one id in two entities or
    # of two ids in one entity. Of the 150 ι₁ vectors, 19 and 27 hold each; walks without
    # the accountant pairs hold 1 and 2.
    assert twinned(steps, :entities) >= 15
    assert twinned(steps, :ids) >= 15
  end

  # As the accountant test above, for the merchant catalog grants: the patterns that kill the
  # E-CAT code mutants of formal/mutants/coop_substrate.key_fence.json.
  test "the committed coop vectors hold fenced catalog claims, admitted and refused, at both instances" do
    steps = fenced_steps(FormalVectors.read!(@vectors))
    at = &(steps |> Enum.filter(&1) |> Enum.map(fn step -> step.instance end) |> Enum.uniq())
    on = &match?(%{event: ["catalog", _, _, _, "on"]}, &1)
    ok = &(&1.verdict == ["ok"])
    refused = &(&1.verdict == ["fence", "holder_key_reuse"])

    assert Enum.sort(at.(&(on.(&1) and ok.(&1)))) == ~w(I0 I1)
    assert Enum.sort(at.(&(on.(&1) and refused.(&1)))) == ~w(I0 I1)
    # E-CAT-2: an inactive version admitted on a key another holder holds.
    assert at.(
             &(match?(%{event: ["catalog", _, _, _, "off"], verdict: ["ok"]}, &1) and
                 others(%{&1 | claim: catalog_claim(&1.event)}, :all) != [])
           ) != []

    # Another holder refused against a catalog key.
    assert at.(&(refused.(&1) and not on.(&1) and others(&1, :catalogs) != [])) != []
    # E-CAT-1: a merchant refused by other merchants' catalog keys alone.
    assert at.(&(on.(&1) and refused.(&1) and others(&1, :all) == others(&1, :catalogs))) != []
    # A merchant re-granted on a key it holds already.
    assert at.(&(on.(&1) and ok.(&1) and own_catalog?(&1))) != []
    # E-CAT-4: refused by catalog keys alone, none of whose current versions is active on the key.
    assert at.(&(refused.(&1) and stale_catalogs_only?(&1))) != []
    # E-CAT-5: admitted on a key a merchant of another holder holds in the other chapter.
    assert at.(&(ok.(&1) and others(&1, :other_catalog_chapter) != [])) != []
    # The ι₁ walks' catalog twins: two merchants' active grants on one chapter's key. Of the
    # 150 ι₁ vectors, 9 hold one; walks without the catalog pairs hold none.
    assert twinned(steps, :merchants) >= 5
  end

  defp catalog_claim(["catalog", c, n, k, _]), do: {c, k, ["catalog", n]}

  defp fenced_steps(file) do
    for %{mode: "guarded"} = vector <- file.vectors,
        {step, before, rows} <- walk(vector),
        step.fenced do
      Map.merge(step, %{
        vector: vector.id,
        instance: vector.instance,
        claim: claim(step.event),
        binds: binds(before),
        rows: rows
      })
    end
  end

  defp walk(vector) do
    {befores, _} =
      vector.steps
      |> Enum.reverse()
      |> Enum.map_reduce(MapSet.new(vector.state), fn step, state ->
        before =
          state
          |> MapSet.difference(MapSet.new(step.added))
          |> MapSet.union(MapSet.new(step.removed))

        {before, before}
      end)

    {rows, _} = Enum.map_reduce(vector.steps, %{}, &{&2, row(&1, &2)})
    Enum.zip([vector.steps, Enum.reverse(befores), rows])
  end

  defp row(%{event: ["accountant", c, e, a, k, on], verdict: ["ok"]}, rows),
    do: Map.put(rows, {c, e, a}, {k, on})

  defp row(%{event: ["catalog", c, n, k, on], verdict: ["ok"]}, rows),
    do: Map.put(rows, {c, n}, {k, on})

  defp row(_step, rows), do: rows

  # A claim's chapter, key and holder, as the state's `k` lines name them; nil for none.
  defp claim(["declare", c, _s, k]), do: {c, k, ["core"]}
  defp claim(["device", c, _m, _i, k]), do: {c, k, ["core"]}
  defp claim(["dispatch", c, _m, _i, k, _t]), do: {c, k, ["core"]}
  defp claim(["dispatcher", c, k, x]), do: {c, k, ["dispatcher", x]}
  defp claim(["route", c, p, k, "on"]), do: {c, k, ["route", p]}
  defp claim(["operator", c, _p, _o, k, "on"]), do: {c, k, ["operator"]}
  defp claim(["accountant", c, _e, a, k, "on"]), do: {c, k, ["accountant", a]}
  defp claim(["catalog", c, n, k, "on"]), do: {c, k, ["catalog", n]}
  defp claim(_event), do: nil

  # The `k` lines as {chapter, key, holder, accountant or catalog slot or nil}.
  defp binds(state) do
    for ["k", c, k | rest] <- state do
      case rest do
        ["accountant", a, "accountant", e, a, _] -> {c, k, ["accountant", a], {c, e, a}}
        ["catalog", n, "catalog", n, _] -> {c, k, ["catalog", n], {c, n}}
        [h, x | _] when h in ~w(dispatcher route) -> {c, k, [h, x], nil}
        [h | _] -> {c, k, [h], nil}
      end
    end
  end

  # The binds of the claim's key that another holder holds: in its chapter (`:all`), the
  # accountants' or the catalogs' among them, or the accountants' or the catalogs' in the
  # other chapter.
  defp others(%{claim: nil}, _which), do: []

  defp others(%{claim: {c, k, holder}, binds: binds}, which) do
    for {bc, ^k, other, _slot} = bind <- binds,
        other != holder,
        if(which in [:other_chapter, :other_catalog_chapter], do: bc != c, else: bc == c),
        which == :all or
          (which in [:accountants, :other_chapter] and match?(["accountant", _], other)) or
          (which in [:catalogs, :other_catalog_chapter] and match?(["catalog", _], other)),
        do: bind
  end

  defp own_catalog?(%{event: ["catalog", c, n, k, _], binds: binds}),
    do: Enum.any?(binds, &match?({^c, ^k, ["catalog", ^n], _}, &1))

  defp stale_catalogs_only?(%{claim: {_c, k, _holder}, rows: rows} = step) do
    others = others(step, :all)

    others != [] and others == others(step, :catalogs) and
      Enum.all?(others, fn {_, _, _, slot} -> rows[slot] != {k, "on"} end)
  end

  defp stale_catalogs_only?(_step), do: false

  defp own_elsewhere?(%{event: ["accountant", c, e, a, k, _], binds: binds}),
    do: Enum.any?(binds, &match?({^c, ^k, ["accountant", ^a], {_, other, _}} when other != e, &1))

  defp stale_only?(%{claim: {_c, k, _holder}, rows: rows} = step) do
    others = others(step, :all)

    others != [] and others == others(step, :accountants) and
      Enum.all?(others, fn {_, _, _, slot} -> rows[slot] != {k, "on"} end)
  end

  defp stale_only?(_step), do: false

  # The ι₁ vectors with two active catalog claims of two merchants on one chapter's key.
  defp twinned(steps, :merchants) do
    steps
    |> Enum.filter(&match?(%{instance: "I1", event: ["catalog", _, _, _, "on"]}, &1))
    |> Enum.group_by(& &1.vector, fn %{event: [_, c, n, k, _]} -> {c, k, n} end)
    |> Enum.count(fn {_vector, claims} ->
      Enum.any?(claims, fn {c, k, n} ->
        Enum.any?(claims, &match?({^c, ^k, m} when m != n, &1))
      end)
    end)
  end

  # The ι₁ vectors with two active accountant claims on one chapter's key, of one id in two
  # entities (`:entities`) or of two ids in one entity (`:ids`).
  defp twinned(steps, shape) do
    pair = if shape == :entities, do: {true, false}, else: {false, true}

    steps
    |> Enum.filter(&match?(%{instance: "I1", event: ["accountant", _, _, _, _, "on"]}, &1))
    |> Enum.group_by(& &1.vector, fn %{event: [_, c, e, a, k, _]} -> {c, k, e, a} end)
    |> Enum.count(fn {_vector, claims} ->
      shapes = for {c, k, e, a} <- claims, {^c, ^k, e2, a2} <- claims, do: {e != e2, a != a2}
      pair in shapes
    end)
  end

  # The adapter's SCF clauses, pinned apart from the vectors that reach them. run.py runs
  # this file whole, and a failure here carries no driver tag; so these fold without
  # judging, and judge only events a live check refuses first, or whose verdict no E-SCF
  # mutant of formal/mutants/coop_substrate.key_fence.json moves.
  describe "SCF accountant clauses" do
    test "γ builds an accountant grant that α_ev reads back, at its next version", ctx do
      # In chapter b, a2 binds k3 for e2, rotates to k4, goes off and comes back on: γ reads
      # the row's version whether or not the row is active.
      steps = [
        ~w(accountant b e2 a2 k3 on),
        ~w(accountant b e2 a2 k4 on),
        ~w(accountant b e2 a2 k4 off),
        ~w(accountant b e2 a2 k4 on)
      ]

      {gate, versions} =
        Enum.reduce(steps, {genesis("plain", "I1", ctx), []}, fn event, {gate, versions} ->
          env = gamma(event, gate, 0, ctx)
          assert alpha_event(env, gate, ctx) == event
          # Scf.fold!/2 raises unless the grant is admissible at its signed time.
          {fold(env, gate), versions ++ [env.payload["expected_version"]]}
        end)

      assert versions == [0, 1, 2, 3]

      assert %{version: 4, active: true, pubkey: k4} =
               Scf.state(gate).grants[{chapter("b"), "e2", "a2"}]

      assert ctx.names[k4] == "k4"
    end

    test "α reads every key an accountant grant bound while active, under its accountant and entity",
         ctx do
      # In chapter a, a1 binds k1 for e1, renews it and binds it for e2, and a2 binds it for
      # e1 last: three pairs and two accountants on one key. α_ev reads each grant back.
      gate =
        [
          ~w(a e1 a1 k1 on),
          ~w(a e1 a1 k1 on),
          ~w(a e2 a1 k1 on),
          ~w(a e1 a1 k2 on),
          ~w(a e1 a1 k2 off),
          ~w(b e2 a2 k1 on),
          ~w(a e1 a2 k1 on)
        ]
        |> Enum.reduce(genesis("plain", "I1", ctx), fn [c, e, a, k, on], gate ->
          event = ["accountant", c, e, a, k, on]
          env = gamma(event, gate, 0, ctx)
          assert alpha_event(env, gate, ctx) == event
          fold(env, gate)
        end)

      assert alpha(gate, ctx) ==
               MapSet.new([
                 ~w(k a k1 accountant a1 accountant e1 a1),
                 ~w(k a k1 accountant a1 accountant e2 a1),
                 ~w(k a k2 accountant a1 accountant e1 a1),
                 ~w(k b k1 accountant a2 accountant e2 a2),
                 ~w(k a k1 accountant a2 accountant e1 a2)
               ])
    end

    test "the judge runs each of the Log's live checks before Validity.check/2", ctx do
      gate = genesis("seeded", "I0", ctx)

      grant = fn k, version ->
        sign(ctx, "a", "ScfAccountantGrantedV1", %{
          "entity_id" => "e1",
          "accountant_id" => "a1",
          "key_id" => "accountant-a1",
          "pubkey" => pubkey(ctx, k),
          "active" => true,
          "expires_at_ms" => @now + 3_600_000,
          "expected_version" => version
        })
      end

      operator =
        sign(ctx, "a", "ProcurementOperatorGrantedV1", %{
          "cooperative_id" => "c1",
          "operator_id" => "o2",
          "key_id" => "operator-o2",
          "pubkey" => pubkey(ctx, "k1"),
          "active" => true,
          "expires_at_ms" => @now + 3_600_000,
          "expected_version" => 5
        })

      # Signed at 0, never the group-buy clock's second.
      group_buy =
        LogCase.signed_event(
          LogCase.new_member("group_seller", "seller"),
          "GroupBuyContractAdmittedV1",
          %{"seller_id" => "s1", "campaign_id" => "g1", "consent" => {:bytes, <<0::256>>}},
          chapter_id: chapter("a"),
          timestamp_ms: 0
        )

      # Each pair: the judge's verdict, then Validity.check/2's alone; k1 carries the seeded
      # route and operator.
      assert Enum.map(
               [
                 grant.("k1", 5),
                 grant.("k2", 5),
                 grant.("k1", 0),
                 grant.("k2", 0),
                 operator,
                 group_buy
               ],
               &{judge(&1, gate), Validity.check(&1, gate)}
             ) == [
               {{:error, :stale_authority_version}, {:error, :key_not_separate}},
               {{:error, :stale_authority_version}, :ok},
               {{:error, :key_not_separate}, {:error, :key_not_separate}},
               {:ok, :ok},
               {{:error, :stale_authority_version}, {:error, :key_not_separate}},
               {{:error, :stale_admission_time},
                {:error, :invalid_or_expired_group_buy_credential}}
             ]
    end

    test "genesis opens books e1 and e2 in both chapters", ctx do
      books = for c <- ~w(a b), e <- ~w(e1 e2), do: {chapter(c), e}

      for init <- Map.keys(@inits), instance <- ~w(I0 I1) do
        assert init
               |> genesis(instance, ctx)
               |> Scf.state()
               |> Map.fetch!(:books)
               |> Map.keys()
               |> Enum.sort() ==
                 Enum.sort(books)
      end
    end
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

    books =
      for {c, _} <- @chapters, e <- @entities, reduce: declared do
        gate ->
          fold(sign(ctx, c, "ScfBookOpenedV1", %{"entity_id" => e, "first_year" => 2026}), gate)
      end

    @inits
    |> Map.fetch!(init)
    |> Enum.reduce(books, &fold(gamma(&1, &2, :genesis, ctx), &2))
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

  def gamma(["accountant", c, e, a, k, on], gate, _index, ctx) do
    row = Scf.state(gate).grants[{chapter(c), e, a}]

    sign(ctx, c, "ScfAccountantGrantedV1", %{
      "entity_id" => e,
      "accountant_id" => a,
      "key_id" => "accountant-" <> a,
      "pubkey" => pubkey(ctx, k),
      "active" => active(on),
      "expires_at_ms" => @now + 3_600_000,
      "expected_version" => version(row)
    })
  end

  def gamma(["catalog", c, n, k, on], gate, _index, ctx) do
    current = gate.group_buys.catalog_grants[{chapter(c), n}]

    sign(ctx, c, "CommerceCatalogGrantedV1", %{
      "merchant_id" => n,
      "key_id" => "catalog-" <> n,
      "pubkey" => pubkey(ctx, k),
      "active" => active(on),
      "expected_version" => version(current)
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

      "ScfAccountantGrantedV1" ->
        ["accountant", c, p["entity_id"], p["accountant_id"], key.(), on(p["active"])]

      "CommerceCatalogGrantedV1" ->
        ["catalog", c, p["merchant_id"], key.(), on(p["active"])]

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

    # Raw, not the current grant rows: the index is the only place the gate keeps a key an
    # accountant rotated away from.
    accountants =
      for {{ch, pubkey}, envs} <- Scf.state(gate).keys,
          %{payload: %{"entity_id" => e, "accountant_id" => a}} <- envs,
          do: ["k", chapter_atom(ch), key(ctx, pubkey), "accountant", a, "accountant", e, a]

    # Raw too: the catalog index keeps every key a merchant's grant bound while active.
    catalogs =
      for {{ch, pubkey}, envs} <- gate.group_buys.catalog_keys,
          %{payload: %{"merchant_id" => n}} <- envs,
          do: ["k", chapter_atom(ch), key(ctx, pubkey), "catalog", n, "catalog", n]

    MapSet.new(roles ++ grants ++ dispatchers ++ claims ++ accountants ++ catalogs)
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

  # The code's judge, the Log's live checks in the Log's order (Log's verify_validity/2), then
  # Validity.check/2; its fold; and ρ.

  @impl true
  def judge(env, gate) do
    with :ok <- Procurement.live_check(env, gate),
         :ok <- Scf.live_check(env, gate),
         :ok <- GroupBuys.live_check(env, gate),
         do: Validity.check(env, gate)
  end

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
