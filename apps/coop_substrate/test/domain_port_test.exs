defmodule CoopSubstrate.DomainPortTest do
  @moduledoc """
  The contract of the domain port (docs/architecture/2026-12-22-domain-port.md):
  a domain joins the ledger by configuration, and the core names none.

  Stage I1: P1-P10 were written before the code and go through the public write
  path and boot, so none names the module that implements the port.
  """
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{KeyFence, Log, RestaurantKeyAudit}
  alias CoopSubstrate.Protocol.Envelope

  @ch "chapter-genesis"

  setup do
    configured = Application.fetch_env(:coop_substrate, :domains)

    on_exit(fn ->
      case configured do
        {:ok, domains} -> Application.put_env(:coop_substrate, :domains, domains)
        :error -> Application.delete_env(:coop_substrate, :domains)
      end

      truncate_store!()
      restart_log()
    end)

    %{gov: new_member("governance"), baker: new_member("oven_operator")}
  end

  # -- fixtures -----------------------------------------------------------------

  defp boot(domains) do
    Application.put_env(:coop_substrate, :domains, domains)
    :ok = Supervisor.terminate_child(CoopSubstrate.Supervisor, Log)
    Supervisor.restart_child(CoopSubstrate.Supervisor, Log)
  end

  defp boot!(domains), do: {:ok, _} = boot(domains)

  # Unlike `signed_event/4`, returns the refusal of a type nobody registered.
  defp event(actor, type, payload) do
    with {:ok, env} <-
           Envelope.new(%{
             chapter_id: @ch,
             type: type,
             payload: payload,
             signers: [actor.signer],
             timestamp_ms: System.system_time(:millisecond)
           }),
         do: Envelope.sign(env, actor.signer.key_id, actor.seed)
  end

  defp append(actor, type, payload),
    do: with({:ok, env} <- event(actor, type, payload), do: Log.append(env))

  defp key(actor),
    do: %{"key_id" => actor.signer.key_id, "pubkey" => {:bytes, actor.signer.pubkey}}

  defp declare(gov, role, actor),
    do: append(gov, "RoleKeyDeclared", Map.put(key(actor), "role", role))

  defp grant(gov, actor, oven \\ "o1"),
    do: append(gov, "OvenKeyGrantedV1", Map.put(key(actor), "oven_id", oven))

  defp reservation(slot, order), do: %{"oven_id" => "o1", "slot" => slot, "order_id" => order}

  defp reserve(actor, slot, order),
    do: append(actor, "OvenSlotReservedV1", reservation(slot, order))

  defp bakery!(%{gov: gov, baker: baker}) do
    boot!(ovens: OvenDomain)
    assert {:ok, _} = declare(gov, "governance", gov)
    assert {:ok, _} = grant(gov, baker)
  end

  defp slots, do: Log.gate().ovens.slots

  # -- the contract -------------------------------------------------------------

  describe "P1 registration" do
    test "a configured domain's events are admitted", %{baker: baker} = ctx do
      bakery!(ctx)
      assert {:ok, [%{global_seq: 3}]} = reserve(baker, "09:00", "bread")
      assert slots() == %{{@ch, "o1", "09:00"} => "bread"}
    end

    # The control: it holds before the port exists, and must keep holding.
    test "a domain that is not configured has no events", %{baker: baker} do
      boot!([])
      assert {:error, :unknown_type} = reserve(baker, "09:00", "bread")
    end
  end

  describe "P2 the domain's rule decides" do
    test "its refusal is the append's refusal, and nothing is written", %{baker: baker} = ctx do
      bakery!(ctx)
      assert {:ok, _} = reserve(baker, "09:00", "bread")
      head = Log.head()

      assert {:error, {:reject, 0, :oven_slot_taken}} = reserve(baker, "09:00", "cake")

      assert {:error, {:reject, 0, :oven_forbidden}} =
               reserve(new_member("oven_operator"), "10:00", "cake")

      assert Log.head() == head
      assert slots() == %{{@ch, "o1", "09:00"} => "bread"}
    end
  end

  describe "P3 one appender, one order" do
    test "an event in a batch sees the ones before it", %{baker: baker} = ctx do
      bakery!(ctx)
      head = Log.head()

      batch =
        for order <- ~w(bread cake) do
          {:ok, env} = event(baker, "OvenSlotReservedV1", reservation("09:00", order))
          env
        end

      assert {:error, {:reject, 1, :oven_slot_taken}} = Log.append(batch)
      assert Log.head() == head
    end

    test "of concurrent claims on a slot exactly one is admitted", %{baker: baker} = ctx do
      bakery!(ctx)

      results =
        1..8
        |> Enum.map(&Task.async(fn -> reserve(baker, "09:00", "order-#{&1}") end))
        |> Task.await_many()

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, {:reject, 0, :oven_slot_taken}})) == 7
    end
  end

  describe "P4 replay" do
    test "a restart rebuilds the domain's state from the ledger alone", %{baker: baker} = ctx do
      bakery!(ctx)
      assert {:ok, _} = reserve(baker, "09:00", "bread")
      before = Log.gate().ovens

      restart_log()

      assert Log.gate().ovens == before
      assert {:error, {:reject, 0, :oven_slot_taken}} = reserve(baker, "09:00", "cake")
    end
  end

  describe "P5 a domain sees its own state and its chapter's role keys" do
    test "and nothing else of the gate", %{baker: baker} = ctx do
      bakery!(ctx)
      elsewhere = new_member("governance")

      {:ok, _} =
        Log.append(
          signed_event(
            elsewhere,
            "RoleKeyDeclared",
            Map.put(key(elsewhere), "role", "governance"),
            chapter_id: "chapter-other"
          )
        )

      assert {:ok, _} = reserve(baker, "09:00", "bread")
      assert Log.gate().ovens.seen == {[:ovens, :role_keys], [@ch]}
    end
  end

  describe "P6 a failing domain refuses its event and nothing more" do
    for fault <- ~w(raise-in-check return-nonsense raise-in-fold) do
      test "#{fault}: refused, and the appender goes on", %{baker: baker} = ctx do
        bakery!(ctx)
        {head, appender} = {Log.head(), GenServer.whereis(Log.server())}

        assert {:error, {:reject, 0, {:domain_failed, :ovens}}} =
                 reserve(baker, "09:00", unquote(fault))

        assert {Log.head(), GenServer.whereis(Log.server())} == {head, appender}
        assert {:ok, _} = reserve(baker, "09:00", "bread")
      end
    end
  end

  describe "P7 the chapter key fence covers a domain's keys" do
    test "a domain cannot claim a key another holder has", %{gov: gov} = ctx do
      bakery!(ctx)
      assert {:error, {:reject, 0, :key_not_separate}} = grant(gov, gov)
    end

    test "nor can another holder claim a domain's key", %{gov: gov, baker: baker} = ctx do
      bakery!(ctx)
      assert {:error, {:reject, 0, :key_not_separate}} = declare(gov, "steward", baker)
      assert {:error, {:reject, 0, :key_not_separate}} = grant(gov, baker, "o2")
    end

    test "a holder may claim its own key again", %{gov: gov, baker: baker} = ctx do
      bakery!(ctx)
      assert {:ok, _} = grant(gov, baker)
    end
  end

  describe "the key audit" do
    test "covers a domain's keys, classed and judged live by the domain", ctx do
      %{gov: gov, baker: baker} = ctx
      bakery!(ctx)

      # A steward key on the baker's seed, as an appender without the fence took it.
      claim = signed_event(gov, "RoleKeyDeclared", Map.put(key(baker), "role", "steward"))
      gate = Log.gate()

      assert [{:holder_key_reuse, {:domain, :ovens, key_id}}] = KeyFence.conflicts(claim, gate)
      assert key_id == baker.signer.key_id
      assert KeyFence.live?(gate, @ch, baker.signer.pubkey, {:domain, :ovens, key_id})
      refute KeyFence.live?(gate, @ch, gov.signer.pubkey, {:domain, :ovens, key_id})
      refute KeyFence.live?(gate, @ch, baker.signer.pubkey, {:domain, :ovens, "other"})

      {:ok, history} = Log.read_all()

      audit =
        Enum.reduce(
          history ++ [assigned(claim)],
          RestaurantKeyAudit.init(),
          &RestaurantKeyAudit.handle_event/2
        )

      report = RestaurantKeyAudit.report(audit, %{global_seq: 3, global_hash: nil})

      assert [%{open: true, id: id, remediation: remediation, earlier_events: [earlier]}] =
               report.historical_violations

      assert earlier.class == :ovens
      assert remediation.ovens =~ "its own domain's event"
      # Its owner can revoke it, so it cannot be waved through.
      assert {:error, {:not_acceptable, ^id}} = RestaurantKeyAudit.accept(report, [id])
    end
  end

  defp assigned(env) do
    {:ok, stream} = Envelope.stream_id(env)

    Envelope.with_log_assignment(env, %{
      stream_id: stream,
      stream_seq: 1,
      global_seq: 3,
      prev_stream_hash: nil,
      prev_global_hash: nil
    })
  end

  # Domains that must not boot, each differing from OvenDomain in one way.
  defmodule Overrides do
    def event_types, do: %{"RoleKeyDeclared" => OvenDomain.event_types()["OvenSlotReservedV1"]}
    defdelegate init, to: OvenDomain
    defdelegate check(env, view), to: OvenDomain
    defdelegate fold(env, view), to: OvenDomain
  end

  defmodule NoRule do
    def event_types, do: Map.take(OvenDomain.event_types(), ["OvenSlotReservedV1"])
    defdelegate init, to: OvenDomain
    defdelegate fold(env, view), to: OvenDomain
  end

  defmodule UnfencedKey do
    defdelegate event_types, to: OvenDomain
    defdelegate init, to: OvenDomain
    defdelegate check(env, view), to: OvenDomain
    defdelegate fold(env, view), to: OvenDomain
  end

  describe "P8 a bad registration stops boot, naming the offender" do
    for {why, domains, offender} <- [
          {"a type the core declares", [bad: Overrides], "RoleKeyDeclared"},
          {"a type another domain declares", [ovens: OvenDomain, bad: OvenDomain],
           "OvenKeyGrantedV1"},
          {"a slot the gate already uses", [members: OvenDomain], "slot :members"},
          {"a slot registered twice", [ovens: OvenDomain, ovens: OvenDomain], "slot :ovens"},
          {"a module that is not there", [bad: NoSuchDomain], "NoSuchDomain is not in"},
          {"a domain with no check/2", [bad: NoRule], "check/2"},
          {"a key-binding type outside the key fence", [bad: UnfencedKey], "key_claim/1"}
        ] do
      test why do
        assert {:error, {%ArgumentError{message: message}, _stack}} = boot(unquote(domains))
        assert message =~ unquote(offender)
      end
    end
  end

  describe "P9 a ledger is never read without its domains" do
    test "boot names the missing type; it does not report tampering", %{baker: baker} = ctx do
      bakery!(ctx)
      assert {:ok, _} = reserve(baker, "09:00", "bread")

      assert {:error, {%ArgumentError{message: message}, _stack}} = boot([])
      assert message =~ "OvenKeyGrantedV1"

      # Nothing was lost: with its domain back, the same ledger boots.
      boot!(ovens: OvenDomain)
      assert slots() == %{{@ch, "o1", "09:00"} => "bread"}
    end

    @tag :tampers_ledger
    test "a broken chain is still reported as one", %{baker: baker} = ctx do
      bakery!(ctx)

      for {slot, order} <- [{"09:00", "bread"}, {"10:00", "cake"}],
          do: assert({:ok, _} = reserve(baker, slot, order))

      # The grant before the gap is only undeclared; the event after it is out of chain.
      with_delete_bypass(fn conn ->
        Postgrex.query!(conn, "DELETE FROM stream_events WHERE stream_version = 3", [])
      end)

      assert {:error, {{:badmatch, {:error, breaks}}, _stack}} = boot([])
      assert inspect(breaks) =~ "global_chain_break"
    end
  end

  describe "P10 the core names no domain" do
    # The platform's own kernels; every other `*_core` app is a domain's. (Hosts
    # depend on the core, so Mix already refuses the core naming one.)
    @platform ~w(agent_core task_core)

    # Domains still wired in. A migration removes its entry; nothing adds one.
    @wired ~w(commerce_core group_buy_core inventory_core restaurant_core scf_core)

    test "beyond those still waiting to migrate" do
      kernels = "../*_core" |> Path.wildcard() |> Enum.map(&Path.basename/1)
      domains = Map.new(kernels -- @platform, &{Macro.camelize(&1), &1})

      named =
        for file <- Path.wildcard("lib/**/*.ex"),
            {:ok, ast} = Code.string_to_quoted(File.read!(file)),
            {:__aliases__, _, [root | _]} when is_atom(root) <- Macro.prewalker(ast),
            app = domains[Atom.to_string(root)],
            uniq: true,
            do: app

      assert Enum.sort(named) == @wired
    end
  end
end
