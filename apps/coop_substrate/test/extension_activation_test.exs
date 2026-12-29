defmodule CoopSubstrate.ExtensionActivationTest do
  @moduledoc """
  Rules P11 and P12 of the domain port: a switched domain is admitted only where a signed
  decision turned its running release on (docs/architecture/2026-12-23-extension-activation.md).
  """
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{Domains, Log}
  alias ProofBankCore.{Activations, Approvals, DomainSpec}

  @ch "chapter-genesis"
  @spec_file Path.expand("../../proof_bank_core/test/fixtures/bakery.json", __DIR__)
  @document File.read!(@spec_file)

  # The bakery as a module one can turn on and off.
  defmodule Ovens do
    defdelegate event_types, to: OvenDomain
    defdelegate init, to: OvenDomain
    defdelegate check(env, view), to: OvenDomain
    defdelegate fold(env, view), to: OvenDomain
    defdelegate key_claim(env), to: OvenDomain
    defdelegate key_holdings(state, chapter, key), to: OvenDomain

    def extension,
      do: Application.get_env(:coop_substrate, :test_release) || raise("no release")

    def winds_down?(%{payload: p}),
      do: p["order_id"] == "last" || (p["order_id"] == "odd" && :odd)
  end

  # The bakery's events name no tenant, so the switch is given one.
  defmodule Switch do
    defdelegate event_types, to: Activations
    defdelegate init, to: Activations
    defdelegate check(env, view), to: Activations
    defdelegate fold(env, view), to: Activations
    defdelegate reads, to: Activations

    def enabled?(_, %{payload: %{"order_id" => "unsure"}}, _), do: :unsure

    def enabled?(state, env, release),
      do: Activations.enabled?(state, put_in(env.payload["tenant_id"], "t"), release)
  end

  @domains [specifications: Approvals, extensions: Switch, ovens: Ovens]
  @switch [by: :extensions, slots: [:ovens]]

  setup do
    saved =
      for key <- [:domains, :domain_switch], do: {key, Application.get_env(:coop_substrate, key)}

    on_exit(fn ->
      for {key, value} <- saved, do: Application.put_env(:coop_substrate, key, value)
      Application.delete_env(:coop_substrate, :test_release)
      truncate_store!()
      restart_log()
    end)

    {:ok, spec} = DomainSpec.parse(@document)

    release = %{
      id: "ovens",
      version: "1.0.0",
      specification: DomainSpec.digest(spec),
      requires: []
    }

    %{
      gov: new_member("governance"),
      baker: new_member("oven_operator"),
      spec: spec,
      release: release
    }
  end

  defp boot(release, domains \\ @domains, switch \\ @switch) do
    Application.put_env(:coop_substrate, :domains, domains)
    Application.put_env(:coop_substrate, :domain_switch, switch)
    Application.put_env(:coop_substrate, :test_release, release)
    :ok = Supervisor.terminate_child(CoopSubstrate.Supervisor, Log)
    Supervisor.restart_child(CoopSubstrate.Supervisor, Log)
  end

  defp append(actor, {type, payload}), do: append(actor, type, payload)
  defp append(actor, type, payload), do: Log.append(signed_event(actor, type, payload))

  defp key(actor),
    do: %{"key_id" => actor.signer.key_id, "pubkey" => {:bytes, actor.signer.pubkey}}

  # Governance and an approved text; nothing is on yet.
  defp approved!(%{gov: gov, spec: spec, release: release}) do
    {:ok, _} = boot(release)
    {:ok, _} = append(gov, "RoleKeyDeclared", Map.put(key(gov), "role", "governance"))
    {:ok, _} = append(gov, Approvals.propose("t", spec))
    {:ok, _} = append(gov, Approvals.decide("t", release.specification, "approve", 0))
  end

  defp grant(%{gov: gov, baker: baker}),
    do: append(gov, "OvenKeyGrantedV1", Map.put(key(baker), "oven_id", "o1"))

  defp reserve(%{baker: baker}, slot, order \\ "bread") do
    append(baker, "OvenSlotReservedV1", %{"oven_id" => "o1", "slot" => slot, "order_id" => order})
  end

  @off {:error, {:reject, 0, {:extension_not_enabled, "ovens"}}}

  describe "P11 a switched domain" do
    test "has no events until its release is enabled, and none after it is disabled", ctx do
      %{gov: gov, release: release} = ctx
      approved!(ctx)
      head = Log.head()
      assert @off = grant(ctx)
      assert Log.head() == head

      {:ok, _} = append(gov, Activations.enable("t", release, 0))
      assert {:ok, _} = grant(ctx)
      assert {:ok, _} = reserve(ctx, "09:00")

      {:ok, _} = append(gov, Activations.disable("t", "ovens", 1))
      assert @off = reserve(ctx, "10:00")
    end

    test "stays as decided over a restart, and its history is read while it is off", ctx do
      %{gov: gov, release: release} = ctx
      approved!(ctx)
      {:ok, _} = append(gov, Activations.enable("t", release, 0))
      {:ok, _} = grant(ctx)
      {:ok, _} = reserve(ctx, "09:00")
      {:ok, _} = append(gov, Activations.disable("t", "ovens", 1))
      before = Log.gate()

      restart_log()
      assert Log.gate() == before
      assert Log.gate().ovens.slots == %{{@ch, "o1", "09:00"} => "bread"}
      assert @off = reserve(ctx, "10:00")
    end

    test "still winds down while it is off, under its own rules", ctx do
      approved!(ctx)
      {:ok, _} = append(ctx.gov, Activations.enable("t", ctx.release, 0))
      {:ok, _} = grant(ctx)
      {:ok, _} = append(ctx.gov, Activations.disable("t", "ovens", 1))

      assert {:ok, _} = reserve(ctx, "09:00", "last")
      assert {:error, {:reject, 0, :oven_slot_taken}} = reserve(ctx, "09:00", "last")
    end

    test "is off unless the answer is plainly yes", ctx do
      approved!(ctx)
      {:ok, _} = append(ctx.gov, Activations.enable("t", ctx.release, 0))
      {:ok, _} = grant(ctx)
      assert @off = reserve(ctx, "09:00", "unsure")
      {:ok, _} = append(ctx.gov, Activations.disable("t", "ovens", 1))
      assert @off = reserve(ctx, "09:00", "odd")
    end

    test "is off when another release runs, until that one is enabled; rolling back is the same",
         ctx do
      %{gov: gov, release: release} = ctx
      approved!(ctx)
      {:ok, _} = append(gov, Activations.enable("t", release, 0))
      {:ok, _} = grant(ctx)

      next = %{release | version: "2.0.0"}
      {:ok, _} = boot(next)
      assert @off = reserve(ctx, "09:00")
      {:ok, _} = append(gov, Activations.enable("t", next, 1))
      assert {:ok, _} = reserve(ctx, "09:00")

      {:ok, _} = boot(release)
      assert @off = reserve(ctx, "10:00")
      {:ok, _} = append(gov, Activations.enable("t", release, 2))
      assert {:ok, _} = reserve(ctx, "10:00")
    end

    test "is on for the rest of the batch that enables it", ctx do
      approved!(ctx)
      {type, payload} = Activations.enable("t", ctx.release, 0)
      grant = signed_event(ctx.gov, "OvenKeyGrantedV1", Map.put(key(ctx.baker), "oven_id", "o1"))
      enable = signed_event(ctx.gov, type, payload)

      assert {:error, {:reject, 0, {:extension_not_enabled, "ovens"}}} =
               Log.append([grant, enable])

      assert {:ok, [_, _]} = Log.append([enable, grant])
    end

    test "leaves a domain that is not switched alone", ctx do
      {:ok, _} = boot(ctx.release, @domains, by: :extensions, slots: [])
      {:ok, _} = append(ctx.gov, "RoleKeyDeclared", Map.put(key(ctx.gov), "role", "governance"))
      assert {:ok, _} = grant(ctx)
    end

    test "is listed with the release that runs, as is one not switched yet", ctx do
      for {slots, switched} <- [{[:ovens], true}, {[], false}] do
        {:ok, _} = boot(ctx.release, @domains, by: :extensions, slots: slots)
        assert Domains.releases() == %{ovens: %{release: ctx.release, switched: switched}}
      end
    end

    test "is not interrupted when it is enabled first and switched after", ctx do
      {:ok, _} = boot(ctx.release, @domains, by: :extensions, slots: [])
      %{gov: gov, spec: spec, release: release} = ctx
      {:ok, _} = append(gov, "RoleKeyDeclared", Map.put(key(gov), "role", "governance"))
      {:ok, _} = append(gov, Approvals.propose("t", spec))
      {:ok, _} = append(gov, Approvals.decide("t", release.specification, "approve", 0))
      {:ok, _} = append(gov, Activations.enable("t", release, 0))
      {:ok, _} = boot(release)
      assert {:ok, _} = grant(ctx)
    end
  end

  defmodule NoRelease do
    defdelegate event_types, to: OvenDomain
    defdelegate init, to: OvenDomain
    defdelegate check(env, view), to: OvenDomain
    defdelegate fold(env, view), to: OvenDomain
    defdelegate key_claim(env), to: OvenDomain
    defdelegate key_holdings(state, chapter, key), to: OvenDomain
  end

  describe "P8 a bad switch stops boot" do
    for {why, domains, switch, offender} <- [
          {"decided by no listed domain", [ovens: Ovens], [by: :extensions, slots: [:ovens]],
           "slot :extensions"},
          {"decided by a domain that cannot", [ovens: Ovens, specifications: Approvals],
           [by: :specifications, slots: [:ovens]], "enabled?/3"},
          {"over a domain not listed", [specifications: Approvals, extensions: Switch],
           [by: :extensions, slots: [:ovens]], "slot :ovens"},
          {"over a domain that names no release",
           [specifications: Approvals, extensions: Switch, ovens: NoRelease],
           [by: :extensions, slots: [:ovens]], "extension/0"},
          {"over itself", [specifications: Approvals, extensions: Switch],
           [by: :extensions, slots: [:extensions]], "its own"},
          {"over what it reads", [specifications: Approvals, extensions: Switch],
           [by: :extensions, slots: [:specifications]], "its own"},
          {"whose domain reads one not listed", [extensions: Switch, ovens: Ovens],
           [by: :extensions, slots: [:ovens]], "reads slot :specifications"}
        ] do
      test why, ctx do
        assert {:error, {%ArgumentError{message: message}, _}} =
                 boot(ctx.release, unquote(domains), unquote(switch))

        assert message =~ unquote(offender)
      end
    end
  end

  test "X2 on the ledger: revoking the text blocks enabling, not what already runs", ctx do
    %{gov: gov, release: release} = ctx
    approved!(ctx)
    {:ok, _} = append(gov, Activations.enable("t", release, 0))
    {:ok, _} = append(gov, Approvals.decide("t", release.specification, "revoke", 1))
    assert {:ok, _} = grant(ctx)
    {:ok, _} = append(gov, Activations.disable("t", "ovens", 1))

    assert {:error, {:reject, 0, {:specification_is, :REVOKED}}} =
             append(gov, Activations.enable("t", release, 2))
  end

  test "Dispatch, as it is: nothing begins while it is off, and what is open can end", ctx do
    %{gov: gov} = ctx
    dispatcher = new_member("dispatch_dispatcher")
    release = DispatchCore.Admission.extension()

    {:ok, spec} =
      "../../dispatch_core/priv/spec/assignments.json"
      |> Path.expand(__DIR__)
      |> File.read!()
      |> DomainSpec.parse()

    domains = [
      dispatch: DispatchCore.Admission,
      specifications: Approvals,
      extensions: Activations
    ]

    {:ok, _} = boot(nil, domains, by: :extensions, slots: [:dispatch])

    grant = fn tenant ->
      append(
        gov,
        "DispatchDispatcherGrantedV1",
        Map.merge(key(dispatcher), %{"tenant_id" => tenant, "dispatcher_id" => "d1"})
      )
    end

    plan = fn id ->
      append(dispatcher, "DispatchAssignmentPlannedV1", %{
        "tenant_id" => "t",
        "assignment_id" => id,
        "load_id" => "l1",
        "operator_id" => "o1"
      })
    end

    move = fn action, version ->
      append(dispatcher, "DispatchAssignmentTransitionV1", %{
        "tenant_id" => "t",
        "assignment_id" => "a1",
        "expected_version" => version,
        "action" => action
      })
    end

    off = {:error, {:reject, 0, {:extension_not_enabled, "dispatch"}}}
    {:ok, _} = append(gov, "RoleKeyDeclared", Map.put(key(gov), "role", "governance"))
    assert grant.("t") == off
    {:ok, _} = append(gov, Approvals.propose("t", spec))
    {:ok, _} = append(gov, Approvals.decide("t", release.specification, "approve", 0))
    {:ok, _} = append(gov, Activations.enable("t", release, 0))

    # On for this tenant alone.
    assert grant.("other") == off
    assert {:ok, _} = grant.("t")
    assert {:ok, _} = plan.("a1")
    assert {:ok, _} = move.("activate", 0)

    {:ok, _} = append(gov, Activations.disable("t", "dispatch", 1))
    assert plan.("a2") == off
    assert {:ok, _} = move.("complete", 1)
  end
end
