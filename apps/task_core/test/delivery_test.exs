defmodule TaskCore.DeliveryTest do
  use ExUnit.Case, async: true
  alias TaskCore.Delivery

  defp spec do
    %{
      home: "school-home",
      tenant: "synthetic-school",
      grant_id: "student-checkin-grant-1",
      source_event: "wait-timeout-42",
      effect_slot: "reminder-1",
      provider: "synthetic-provider",
      provider_account: "school-fixture-account",
      operation: "create-reminder",
      recipient: "synthetic-student-42",
      payload: "Synthetic check-in reminder; no external address.",
      payload_schema: "school-checkin/v1",
      definition: "schoolops-checkin/v1",
      contract_version: "delivery/v1",
      admission_receipt: "committed-wait-receipt-42",
      deadline_at: 100,
      idempotency_valid_until: 200
    }
  end

  defp grant do
    Map.take(spec(), [:home, :tenant, :grant_id]) |> Map.put(:active, true)
  end

  defp pending do
    {:ok, row} = Delivery.new(spec())
    row
  end

  defp leased do
    {:ok, row, lease} = Delivery.claim(pending(), 0, "worker-a", 0, 10, grant())
    {row, lease}
  end

  defp unknown do
    {row, lease} = leased()
    {:ok, next, request} = Delivery.begin_attempt(row, lease, 0, grant())
    {next, request}
  end

  defp accepted(row) do
    %{
      effect_id: row.effect_id,
      provider_key: row.provider_key,
      binding: row.binding,
      attempt_epoch: hd(row.attempted_epochs),
      verified: true,
      final: true,
      state: :accepted,
      backend_ref: "synthetic-message-42",
      receipt: "synthetic-authenticated-provider-acceptance"
    }
  end

  defp absent(row) do
    accepted(row)
    |> Map.merge(%{
      state: :absent,
      backend_ref: nil,
      receipt: "synthetic-final-absence-with-old-requests-fenced",
      recovery_epoch: row.epoch,
      fenced_epochs: Enum.sort(row.attempted_epochs),
      prior_requests_fenced: true
    })
  end

  test "logical identity is stable, scoped and unambiguously encoded" do
    row = pending()
    assert row.effect_id == row.provider_key
    assert {:ok, ^row} = Delivery.register(row, spec())

    for key <- [:home, :tenant, :grant_id, :source_event, :effect_slot] do
      {:ok, other} = Delivery.new(Map.put(spec(), key, "different"))
      refute other.effect_id == row.effect_id
    end

    {:ok, left} = Delivery.new(%{spec() | home: "a:b", tenant: "c"})
    {:ok, right} = Delivery.new(%{spec() | home: "a", tenant: "b:c"})
    refute left.effect_id == right.effect_id
  end

  test "duplicate registration refuses payload, routing and deployment drift" do
    row = pending()

    for key <- [
          :provider,
          :provider_account,
          :operation,
          :recipient,
          :payload,
          :payload_schema,
          :definition,
          :contract_version,
          :admission_receipt
        ] do
      assert {:error, :effect_identity_conflict} =
               Delivery.register(row, Map.put(spec(), key, "changed"))
    end

    for key <- [:deadline_at, :idempotency_valid_until] do
      assert {:error, :effect_identity_conflict} =
               Delivery.register(row, Map.put(spec(), key, 999))
    end
  end

  test "malformed specifications cannot become delivery rows" do
    for value <- [nil, %{}, %{spec() | payload: :not_bytes}, %{spec() | deadline_at: -1}] do
      assert {:error, :invalid_delivery_specification} = Delivery.new(value)
    end

    assert {:error, :effect_identity_too_long} =
             Delivery.new(%{spec() | source_event: String.duplicate("x", 300)})
  end

  test "withdrawal after database admission prevents claim and begin" do
    row = pending()
    {:ok, withdrawn} = Delivery.withdraw(row, 0, "withdrawal-1")
    assert withdrawn.phase == :suppressed

    assert {:error, :consent_not_current} =
             Delivery.claim(withdrawn, withdrawn.version, "worker-a", 1, 10, grant())

    {leased, lease} = leased()
    {:ok, withdrawn} = Delivery.withdraw(leased, leased.version, "withdrawal-2")

    assert {:error, :consent_not_current} =
             Delivery.begin_attempt(withdrawn, lease, 1, grant())
  end

  test "fresh grant scope and state are checked even when row has no withdrawal yet" do
    {row, lease} = leased()

    for current <- [nil, %{grant() | active: false}, %{grant() | tenant: "other"}] do
      assert {:error, :consent_not_current} = Delivery.begin_attempt(row, lease, 1, current)
    end
  end

  test "CAS and expired lease generation fence delayed pre-begin workers" do
    {row, old} = leased()

    assert {:error, :stale_delivery_version} =
             Delivery.claim(row, 0, "worker-b", 1, 10, grant())

    assert {:error, :effect_not_claimable} =
             Delivery.claim(row, row.version, "worker-b", 9, 10, grant())

    assert {:error, :stale_or_expired_delivery_lease} =
             Delivery.begin_attempt(row, old, 10, grant())

    {:ok, reclaimed, fresh} = Delivery.claim(row, row.version, "worker-b", 10, 10, grant())
    assert reclaimed.epoch > row.epoch

    assert {:error, :stale_or_expired_delivery_lease} =
             Delivery.begin_attempt(reclaimed, old, 10, grant())

    assert {:ok, %{phase: :unknown}, _} = Delivery.begin_attempt(reclaimed, fresh, 10, grant())
  end

  test "begin is durable ambiguity, and neither restart nor expiry licenses relaunch" do
    {row, request} = unknown()
    restored = row |> :erlang.term_to_binary() |> :erlang.binary_to_term([:safe])
    assert restored == row
    assert request.expected_version == row.version
    assert request.attempt_epoch == row.epoch
    assert request.provider_key == row.provider_key

    assert {:error, :effect_not_claimable} =
             Delivery.claim(restored, restored.version, "worker-b", 20, 10, grant())
  end

  test "withdrawal after begin preserves ambiguity and fences old completion writes" do
    {row, _request} = unknown()
    observation = accepted(row)
    {:ok, withdrawn} = Delivery.withdraw(row, row.version, "withdrawal-after-begin")
    assert withdrawn.phase == :unknown
    assert withdrawn.epoch > row.epoch

    assert {:error, :stale_delivery_version} =
             Delivery.record_outcome(withdrawn, row.version, observation)

    {:ok, reconciled} = Delivery.record_outcome(withdrawn, withdrawn.version, observation)
    assert reconciled.phase == :provider_accepted
    assert reconciled.withdrawn
    assert reconciled.withdrawal_receipt == "withdrawal-after-begin"
    assert reconciled.accepted_ref == "synthetic-message-42"
    refute Map.has_key?(reconciled, :delivered_to_recipient)
  end

  test "duplicate receipts are idempotent and withdrawal preserves accepted evidence" do
    {row, _} = unknown()
    observation = accepted(row)
    {:ok, accepted_row} = Delivery.record_outcome(row, row.version, observation)

    assert {:ok, ^accepted_row} =
             Delivery.record_outcome(accepted_row, accepted_row.version, observation)

    {:ok, withdrawn} = Delivery.withdraw(accepted_row, accepted_row.version, "withdrawal-1")
    assert withdrawn.phase == :provider_accepted
    assert withdrawn.receipts == accepted_row.receipts
    assert {:ok, ^withdrawn} = Delivery.withdraw(withdrawn, withdrawn.version, "withdrawal-1")

    assert {:error, :withdrawal_receipt_conflict} =
             Delivery.withdraw(withdrawn, withdrawn.version, "different-receipt")
  end

  test "provider observations bind exact identity, bytes, provider account and attempt" do
    {row, _} = unknown()

    for changes <- [
          %{verified: false},
          %{effect_id: "other"},
          %{provider_key: "other"},
          %{attempt_epoch: 99},
          %{binding: %{row.binding | provider_account: "other"}},
          %{binding: %{row.binding | payload: "different bytes"}},
          %{receipt: nil}
        ] do
      assert {:error, :unverified_or_misbound_provider_observation} =
               Delivery.record_outcome(row, row.version, Map.merge(accepted(row), changes))
    end
  end

  test "timeouts, ordinary absence and incomplete fences cannot reset unknown" do
    {row, _} = unknown()

    for changes <- [
          %{state: :unknown},
          %{final: false},
          %{prior_requests_fenced: false},
          %{recovery_epoch: 999},
          %{fenced_epochs: []}
        ] do
      assert {:error, :outcome_requires_reconciliation} =
               Delivery.recover(row, row.version, Map.merge(absent(row), changes), grant(), 20)
    end

    assert {:error, :outcome_requires_reconciliation} =
             Delivery.recover(row, row.version, absent(row), grant(), 9)
  end

  test "authoritative final absence retries only the same immutable logical effect" do
    {row, _} = unknown()
    {:ok, retry} = Delivery.recover(row, row.version, absent(row), grant(), 20)
    assert retry.phase == :pending
    assert retry.effect_id == row.effect_id
    assert retry.binding == row.binding
    assert retry.provider_key == row.provider_key
    {:ok, lease_row, lease} = Delivery.claim(retry, retry.version, "worker-b", 21, 10, grant())
    {:ok, second, request} = Delivery.begin_attempt(lease_row, lease, 21, grant())
    assert request.attempt_epoch > row.epoch
    assert second.attempted_epochs == [lease_row.epoch, row.epoch]
    assert request.provider_key == row.provider_key
  end

  test "withdrawn and expired effects can record final absence without retrying" do
    {row, _} = unknown()
    {:ok, withdrawn} = Delivery.withdraw(row, row.version, "withdrawal-1")
    {:ok, terminal} = Delivery.recover(withdrawn, withdrawn.version, absent(withdrawn), nil, 1)
    assert terminal.phase == :confirmed_no_effect
    assert terminal.withdrawn

    {:ok, expired} = Delivery.recover(row, row.version, absent(row), nil, 100)
    assert expired.phase == :confirmed_no_effect

    {:ok, narrow} = Delivery.new(%{spec() | idempotency_valid_until: 15})
    {:ok, leased, token} = Delivery.claim(narrow, 0, "worker-a", 0, 10, grant())
    {:ok, ambiguous, _} = Delivery.begin_attempt(leased, token, 0, grant())
    {:ok, expired} = Delivery.recover(ambiguous, ambiguous.version, absent(ambiguous), nil, 15)
    assert expired.phase == :confirmed_no_effect
  end

  test "closed dedup or delivery window refuses new claims at the exact boundary" do
    for changes <- [%{deadline_at: 5}, %{idempotency_valid_until: 5}] do
      {:ok, row} = Delivery.new(Map.merge(spec(), changes))
      assert {:error, :effect_not_claimable} = Delivery.claim(row, 0, "worker-a", 5, 10, grant())
    end
  end

  test "contradictory authenticated acceptance remains visible and stops retry" do
    {row, _} = unknown()
    {:ok, retry} = Delivery.recover(row, row.version, absent(row), grant(), 20)
    {:ok, breach} = Delivery.record_outcome(retry, retry.version, accepted(row))
    assert breach.provider_contract_breach
    assert breach.phase == :provider_accepted
    assert length(breach.receipts) == 2

    assert {:error, :effect_not_claimable} =
             Delivery.claim(breach, breach.version, "worker-b", 21, 10, grant())

    {:ok, accepted_row} = Delivery.record_outcome(row, row.version, accepted(row))
    contradictory = %{accepted(row) | backend_ref: "different-message", receipt: "second-receipt"}
    {:ok, conflict} = Delivery.record_outcome(accepted_row, accepted_row.version, contradictory)
    assert conflict.provider_contract_breach
    assert conflict.accepted_ref == accepted_row.accepted_ref
    assert length(conflict.receipts) == 2
  end
end
