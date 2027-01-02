defmodule TaskCore.DeliveryDispatcherTest do
  use ExUnit.Case, async: true
  alias TaskCore.{Delivery, DeliveryDispatcher}

  # This serialized, file-backed fixture models committed rows and a separate
  # synthetic provider table. It is not a PostgreSQL or crash-consistency proof.
  # No address is real, and the only "provider" is this in-process function.
  defmodule Fixture do
    alias TaskCore.Delivery

    def spec do
      %{
        home: "school-home",
        tenant: "synthetic-school",
        grant_id: "checkin-consent-42",
        source_event: "timeout-event-42",
        effect_slot: "reminder-1",
        provider: "synthetic",
        provider_account: "school-fixture",
        operation: "create-reminder",
        recipient: "synthetic-student-42",
        payload: "Please complete your synthetic check-in.",
        payload_schema: "reminder/v1",
        definition: "checkin/v1",
        contract_version: "delivery/v1",
        admission_receipt: "committed-timeout-42",
        deadline_at: 100,
        idempotency_valid_until: 200
      }
    end

    def start(path) do
      initial = %{
        path: path,
        spec: spec(),
        grant: Map.take(spec(), [:home, :tenant, :grant_id]) |> Map.put(:active, true),
        row: nil,
        processed: false,
        cursor: 0,
        now: 0,
        worker: "worker-a",
        provider: %{},
        wire_calls: 0,
        saw_committed_unknown: [],
        fail: nil,
        last_request: nil
      }

      state =
        if File.exists?(path),
          do: :erlang.binary_to_term(File.read!(path), [:safe]),
          else: initial

      Agent.start_link(fn -> state end)
    end

    def state(pid), do: Agent.get(pid, & &1)
    def set(pid, changes), do: change(pid, fn s -> {:ok, Map.merge(s, changes)} end)

    defp change(pid, fun) do
      Agent.get_and_update(pid, fn state ->
        {reply, next} = fun.(state)
        File.write!(next.path <> ".next", :erlang.term_to_binary(next))
        File.rename!(next.path <> ".next", next.path)
        {reply, next}
      end)
    end

    def ports(pid) do
      %{
        prepare: fn :school_checkin ->
          s = state(pid)
          if s.grant.active, do: {:ok, s.spec}, else: {:error, :consent_not_current}
        end,
        register_bundle: fn plan ->
          change(pid, fn s ->
            case Delivery.register(s.row, plan.spec) do
              {:ok, row} ->
                # One effect, its processed receipt and cursor are committed
                # together, as required by the existing bundle primitive.
                disposition = if s.processed, do: :duplicate, else: :registered
                {{:ok, disposition}, %{s | row: row, processed: true, cursor: 1}}

              error ->
                {error, s}
            end
          end)
        end,
        snapshot: fn id ->
          case state(pid).row do
            %Delivery{effect_id: ^id} = row -> {:ok, row}
            _ -> {:error, :missing_effect}
          end
        end,
        claim: fn _id, version ->
          change(pid, fn s ->
            case Delivery.claim(s.row, version, s.worker, s.now, 10, s.grant) do
              {:ok, row, lease} ->
                next = %{s | row: row}

                next =
                  case s.fail do
                    :withdraw_after_claim -> withdraw(next)
                    :deploy_after_claim -> %{next | spec: %{s.spec | definition: "checkin/v2"}}
                    _ -> next
                  end

                {{:ok, lease}, next}

              error ->
                {error, s}
            end
          end)
        end,
        begin_attempt: fn _id, lease, plan ->
          change(pid, fn s ->
            with {:ok, _} <- Delivery.register(s.row, plan.spec),
                 {:ok, row, request} <- Delivery.begin_attempt(s.row, lease, s.now, s.grant) do
              case s.fail do
                :rollback_begin ->
                  {{:error, :rolled_back}, s}

                :lost_begin_ack ->
                  {{:error, :unknown_commit_result}, %{s | row: row, last_request: request}}

                _ ->
                  {{:ok, request}, %{s | row: row, last_request: request}}
              end
            else
              error -> {error, s}
            end
          end)
        end,
        invoke: fn request -> invoke(pid, request) end,
        record_outcome: fn _id, version, observation ->
          change(pid, fn s ->
            case Delivery.record_outcome(s.row, version, observation) do
              {:ok, row} -> {{:ok, row}, %{s | row: row}}
              error -> {error, s}
            end
          end)
        end,
        observe: fn row ->
          case Map.get(state(pid).provider, row.provider_key) do
            nil -> {:ok, %{state: :unknown}}
            receipt -> {:ok, receipt}
          end
        end,
        recover: fn _id, version, observation ->
          change(pid, fn s ->
            case Delivery.recover(s.row, version, observation, s.grant, s.now) do
              {:ok, row} -> {{:ok, row}, %{s | row: row}}
              error -> {error, s}
            end
          end)
        end
      }
    end

    defp withdraw(s) do
      {:ok, row} = Delivery.withdraw(s.row, s.row.version, "synthetic-withdrawal-42")
      %{s | row: row, grant: %{s.grant | active: false}}
    end

    defp invoke(pid, request) do
      result =
        change(pid, fn s ->
          if s.row.phase != :unknown do
            {{:error, :provider_called_without_committed_unknown}, s}
          else
            s = %{
              s
              | saw_committed_unknown: [true | s.saw_committed_unknown]
            }

            if s.fail == :crash_before_call do
              {:crash, %{s | fail: nil}}
            else
              s = if s.fail == :withdraw_after_begin, do: withdraw(s), else: s

              receipt =
                Map.get(s.provider, request.provider_key) ||
                  %{
                    state: :accepted,
                    verified: true,
                    final: true,
                    effect_id: request.effect_id,
                    provider_key: request.provider_key,
                    binding: request.binding,
                    attempt_epoch: request.attempt_epoch,
                    backend_ref: "synthetic-message-42",
                    receipt: "synthetic-provider-receipt-42"
                  }

              if receipt.binding != request.binding do
                {{:error, :provider_key_conflict}, s}
              else
                next = %{
                  s
                  | provider: Map.put(s.provider, request.provider_key, receipt),
                    wire_calls: s.wire_calls + 1
                }

                response =
                  if s.fail == :lose_reply,
                    do: {:error, :network_timeout},
                    else: {:ok, receipt}

                {response, next}
              end
            end
          end
        end)

      if result == :crash, do: raise("synthetic worker crash before transport"), else: result
    end
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "taskcore-delivery-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    path = Path.join(dir, "synthetic-snapshot.bin")
    {:ok, pid} = Fixture.start(path)

    on_exit(fn ->
      if Process.alive?(pid), do: Agent.stop(pid)
      File.rm_rf!(dir)
    end)

    %{pid: pid, path: path, ports: Fixture.ports(pid)}
  end

  test "School Ops duplicate feedback registers the same complete bundle once", ctx do
    assert {:ok, %{disposition: :registered}} =
             DeliveryDispatcher.enqueue(:school_checkin, ctx.ports)

    first = Fixture.state(ctx.pid).row

    assert {:ok, %{disposition: :duplicate}} =
             DeliveryDispatcher.enqueue(:school_checkin, ctx.ports)

    assert Fixture.state(ctx.pid).row == first
    assert Fixture.state(ctx.pid).processed
    assert Fixture.state(ctx.pid).cursor == 1
    assert Fixture.state(ctx.pid).wire_calls == 0
  end

  test "provider port observes committed unknown and acceptance is distinct from delivery", ctx do
    assert {:ok,
            %{
              phase: :provider_accepted,
              disposition: :provider_accepted,
              provider_contract_breach: false
            }} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    state = Fixture.state(ctx.pid)
    assert state.saw_committed_unknown == [true]
    assert state.wire_calls == 1
    assert map_size(state.provider) == 1

    assert {:ok, %{disposition: :held_or_complete}} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    assert Fixture.state(ctx.pid).wire_calls == 1
  end

  test "withdrawal between claim and begin prevents all provider calls", ctx do
    Fixture.set(ctx.pid, %{fail: :withdraw_after_claim})

    assert {:error, :consent_not_current} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    state = Fixture.state(ctx.pid)
    assert state.wire_calls == 0
    assert state.row.phase == :suppressed
    assert state.row.attempted_epochs == []
  end

  test "withdrawal after begin cannot prevent plain-provider acceptance, but preserves evidence",
       ctx do
    Fixture.set(ctx.pid, %{fail: :withdraw_after_begin})

    assert {:error, :delivery_requires_reconciliation} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    state = Fixture.state(ctx.pid)
    assert state.row.phase == :unknown
    assert state.row.withdrawn
    assert [_epoch] = state.row.attempted_epochs
    assert state.wire_calls == 1
    assert map_size(state.provider) == 1

    assert {:ok, %{phase: :provider_accepted, withdrawn: true, attempted_epochs: epochs}} =
             DeliveryDispatcher.reconcile(state.row.effect_id, ctx.ports)

    assert epochs == state.row.attempted_epochs
  end

  test "lost provider reply survives a host snapshot reload without a second send", ctx do
    Fixture.set(ctx.pid, %{fail: :lose_reply})

    assert {:error, :delivery_requires_reconciliation} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    before = Fixture.state(ctx.pid)
    assert before.row.phase == :unknown
    Agent.stop(ctx.pid)
    {:ok, restarted} = Fixture.start(ctx.path)
    on_exit(fn -> if Process.alive?(restarted), do: Agent.stop(restarted) end)
    ports = Fixture.ports(restarted)
    Fixture.set(restarted, %{worker: "worker-after-deploy", now: 20, fail: nil})

    assert {:ok, %{phase: :unknown, disposition: :held_or_complete}} =
             DeliveryDispatcher.deliver(:school_checkin, ports)

    assert Fixture.state(restarted).wire_calls == 1
    assert Fixture.state(restarted).row.effect_id == before.row.effect_id

    assert {:ok, %{phase: :provider_accepted}} =
             DeliveryDispatcher.reconcile(before.row.effect_id, ports)
  end

  test "worker exception after begin does not reset unknown or assume absence", ctx do
    Fixture.set(ctx.pid, %{fail: :crash_before_call})

    assert {:error, :delivery_requires_reconciliation} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    state = Fixture.state(ctx.pid)
    assert state.row.phase == :unknown
    assert state.wire_calls == 0
    Fixture.set(ctx.pid, %{now: 20})
    assert {:ok, %{phase: :unknown}} = DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    assert {:error, :delivery_requires_reconciliation} =
             DeliveryDispatcher.reconcile(state.row.effect_id, ctx.ports)

    assert Fixture.state(ctx.pid).wire_calls == 0
  end

  test "rollback or uncertain acknowledgment at begin never invokes the provider", ctx do
    Fixture.set(ctx.pid, %{fail: :rollback_begin})
    assert {:error, :rolled_back} = DeliveryDispatcher.deliver(:school_checkin, ctx.ports)
    assert Fixture.state(ctx.pid).row.phase == :leased
    assert Fixture.state(ctx.pid).wire_calls == 0

    Fixture.set(ctx.pid, %{now: 10, worker: "worker-b", fail: :lost_begin_ack})

    assert {:error, :unknown_commit_result} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    assert Fixture.state(ctx.pid).row.phase == :unknown
    assert Fixture.state(ctx.pid).wire_calls == 0
  end

  test "deployment while waiting cannot alter the payload or definition of an admitted effect",
       ctx do
    {:ok, _} = DeliveryDispatcher.enqueue(:school_checkin, ctx.ports)
    original = Fixture.state(ctx.pid).row
    Fixture.set(ctx.pid, %{spec: %{Fixture.spec() | definition: "checkin/v2"}})

    assert {:error, :effect_identity_conflict} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    assert Fixture.state(ctx.pid).row == original
    assert Fixture.state(ctx.pid).wire_calls == 0
  end

  test "a deployment between claim and begin is also refused", ctx do
    Fixture.set(ctx.pid, %{fail: :deploy_after_claim})

    assert {:error, :delivery_binding_changed} =
             DeliveryDispatcher.deliver(:school_checkin, ctx.ports)

    assert Fixture.state(ctx.pid).row.phase == :leased
    assert Fixture.state(ctx.pid).wire_calls == 0
  end

  test "synthetic provider deduplicates duplicate wire requests by the stable key", ctx do
    Fixture.set(ctx.pid, %{fail: :lose_reply})
    {:error, _} = DeliveryDispatcher.deliver(:school_checkin, ctx.ports)
    request = Fixture.state(ctx.pid).last_request
    Fixture.set(ctx.pid, %{fail: nil})
    assert {:ok, _} = ctx.ports.invoke.(request)
    state = Fixture.state(ctx.pid)
    assert state.wire_calls == 2
    assert map_size(state.provider) == 1

    assert {:ok, %{phase: :provider_accepted}} =
             DeliveryDispatcher.reconcile(state.row.effect_id, ctx.ports)
  end
end
