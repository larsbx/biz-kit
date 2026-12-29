defmodule TaskCore.Delivery do
  @moduledoc """
  Pure proposed post-commit delivery policy for an already admitted effect.

  A host commits each returned row under the supplied version, while holding
  the same grant lock as withdrawal. In particular, `begin_attempt/4` MUST be
  committed before the provider port is invoked. This module has no database,
  clock, provider client, authentication or business-admission authority.

  Registration belongs in the existing complete effect bundle and processed
  receipt transaction. The stable identity is (home, tenant, grant, accepted
  source event, effect slot); worker, attempt and deployment are not identity.
  Exact request bytes and provider/account/recipient/definition/contract are
  immutable. Rebinding the same logical effect is an error.

  Unknown outcomes are held even after lease expiry. Final absence is stronger
  than a lookup miss: a trusted observation must fence every earlier request,
  including delayed requests and workers, under the provider contract. Recovery
  reuses `TaskCore.ExecutionRecovery` after adding delivery-specific bindings.

  Local fencing protects database writes. It does not revoke an already issued
  provider call. Provider acceptance is not recipient delivery. A finite dedup
  horizon is sufficient only if the provider rejects later arrivals or retains
  a tombstone through every possible arrival; a local time check cannot prove
  that external condition. The conservative policy never replays unknown calls.
  """

  alias TaskCore.ExecutionRecovery

  @identity [:home, :tenant, :grant_id, :source_event, :effect_slot]
  @text_binding [
    :provider,
    :provider_account,
    :operation,
    :recipient,
    :payload_schema,
    :definition,
    :contract_version,
    :admission_receipt
  ]
  @binding @text_binding ++ [:payload, :deadline_at, :idempotency_valid_until]

  defstruct [
    :identity,
    :effect_id,
    :provider_key,
    :binding,
    :holder,
    :lease_until,
    :withdrawal_receipt,
    :accepted_ref,
    phase: :pending,
    version: 0,
    epoch: 0,
    withdrawn: false,
    attempted_epochs: [],
    absent_epochs: [],
    receipts: [],
    provider_contract_breach: false
  ]

  @doc "Build an operational effect; the host supplies accepted source provenance."
  def new(spec) when is_map(spec) do
    with true <- Enum.all?(@identity ++ @text_binding, &text?(spec[&1])),
         true <- is_binary(spec[:payload]) and byte_size(spec.payload) <= 65_536,
         true <- positive?(spec[:deadline_at]),
         true <- positive?(spec[:idempotency_valid_until]) do
      identity = Map.take(spec, @identity)

      # Length prefixes make the encoding injective without a hash assumption.
      id = "delivery:" <> Enum.map_join(@identity, &encode(identity[&1]))

      if byte_size(id) <= 256 do
        {:ok,
         %__MODULE__{
           identity: identity,
           effect_id: id,
           provider_key: id,
           binding: Map.take(spec, @binding)
         }}
      else
        {:error, :effect_identity_too_long}
      end
    else
      _ -> {:error, :invalid_delivery_specification}
    end
  end

  def new(_), do: {:error, :invalid_delivery_specification}

  @doc "Duplicate bundle registration is idempotent only for the exact binding."
  def register(nil, spec), do: new(spec)

  def register(%__MODULE__{} = row, spec) do
    with {:ok, candidate} <- new(spec) do
      if candidate.identity == row.identity and candidate.binding == row.binding do
        {:ok, row}
      else
        {:error, :effect_identity_conflict}
      end
    end
  end

  @doc "Propose a CAS claim, or reclaim an expired lease that has not begun."
  def claim(%__MODULE__{} = row, expected_version, worker, now, duration, grant) do
    with :ok <- version(row, expected_version),
         :ok <- current_grant(row, grant),
         true <- text?(worker) and natural?(now) and positive?(duration),
         true <- within_window?(row, now),
         true <- claimable?(row, now) do
      next = %{
        row
        | phase: :leased,
          version: row.version + 1,
          epoch: row.epoch + 1,
          holder: worker,
          lease_until: min(now + duration, window_end(row))
      }

      {:ok, next, token(next)}
    else
      {:error, _} = error -> error
      _ -> {:error, :effect_not_claimable}
    end
  end

  @doc "Commit this unknown row before invoking the provider, even if it crashes."
  def begin_attempt(%__MODULE__{} = row, lease, now, grant) do
    with :ok <- current_grant(row, grant),
         true <- row.phase == :leased,
         true <- lease == token(row),
         true <- natural?(now) and now < row.lease_until,
         true <- within_window?(row, now) do
      next = %{
        row
        | phase: :unknown,
          version: row.version + 1,
          attempted_epochs: [row.epoch | row.attempted_epochs]
      }

      request = %{
        effect_id: next.effect_id,
        provider_key: next.provider_key,
        binding: next.binding,
        attempt_epoch: next.epoch,
        expected_version: next.version
      }

      {:ok, next, request}
    else
      {:error, _} = error -> error
      _ -> {:error, :stale_or_expired_delivery_lease}
    end
  end

  @doc "Withdraw monotonically; an attempted call remains unresolved until evidence."
  def withdraw(%__MODULE__{} = row, expected_version, receipt) do
    with :ok <- version(row, expected_version),
         true <- text?(receipt) do
      if row.withdrawn do
        if row.withdrawal_receipt == receipt,
          do: {:ok, row},
          else: {:error, :withdrawal_receipt_conflict}
      else
        phase = if row.phase in [:pending, :leased], do: :suppressed, else: row.phase

        {:ok,
         %{
           row
           | withdrawn: true,
             withdrawal_receipt: receipt,
             version: row.version + 1,
             epoch: row.epoch + 1,
             holder: nil,
             phase: phase
         }}
      end
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_withdrawal_receipt}
    end
  end

  @doc "Record authenticated acceptance using a fresh CAS, including after withdrawal."
  def record_outcome(%__MODULE__{} = row, expected_version, observation) do
    with :ok <- version(row, expected_version),
         :ok <- observation_binding(row, observation),
         true <- observation[:state] == :accepted,
         true <- observation[:final] == true,
         true <- reference?(observation[:backend_ref]) do
      receipt = Map.take(observation, [:state, :attempt_epoch, :backend_ref, :receipt])

      if receipt in row.receipts do
        {:ok, row}
      else
        breach =
          row.provider_contract_breach or
            observation.attempt_epoch in row.absent_epochs or
            (row.accepted_ref != nil and row.accepted_ref != observation.backend_ref)

        # Even contradictory authenticated acceptance must not disappear. It
        # stops sending and records a contract-breach flag for host escalation.
        {:ok,
         %{
           row
           | phase: :provider_accepted,
             version: row.version + 1,
             holder: nil,
             accepted_ref: row.accepted_ref || observation.backend_ref,
             receipts: [receipt | row.receipts],
             provider_contract_breach: breach
         }}
      end
    else
      {:error, _} = error -> error
      _ -> {:error, :unverified_provider_acceptance}
    end
  end

  @doc "Final, fully fenced absence may resolve ambiguity; a 404 or expiry may not."
  def recover(%__MODULE__{} = row, expected_version, observation, grant, now) do
    with :ok <- version(row, expected_version),
         :ok <- observation_binding(row, observation),
         true <- row.phase == :unknown,
         true <- natural?(now),
         true <- observation[:state] == :absent,
         true <- observation[:final] == true,
         true <- observation[:prior_requests_fenced] == true,
         true <- observation[:recovery_epoch] == row.epoch,
         true <- observation[:fenced_epochs] == Enum.sort(row.attempted_epochs),
         {:ok, disposition} <- recovery_disposition(row, grant, now) do
      recovery_row = %{
        effect_id: row.effect_id,
        epoch: row.epoch,
        version: row.version,
        # The shared recovery primitive's cancellation branch means terminal
        # no-retry here. It does not assert that a provider cancelled anything.
        # The final-absence evidence is what establishes no external effect.
        phase: if(disposition == :retry, do: "leased", else: "cancel_requested"),
        expired: now >= row.lease_until,
        deadline_expired: not within_window?(row, now),
        backend_ref: nil
      }

      recovery_observation = %{
        effect_id: row.effect_id,
        epoch: row.epoch,
        state: :absent,
        verified: true,
        final: true,
        receipt: observation.receipt,
        backend_ref: nil
      }

      case ExecutionRecovery.decide(recovery_row, recovery_observation) do
        {:ok, decision} when decision in [:retry_pending, :confirm_cancel] ->
          phase = if decision == :retry_pending, do: :pending, else: :confirmed_no_effect

          {:ok,
           %{
             row
             | phase: phase,
               version: row.version + 1,
               epoch: row.epoch + 1,
               holder: nil,
               absent_epochs: row.attempted_epochs,
               receipts: [
                 Map.take(observation, [:state, :attempt_epoch, :receipt]) | row.receipts
               ]
           }}

        _ ->
          {:error, :outcome_requires_reconciliation}
      end
    else
      {:error, _} = error -> error
      _ -> {:error, :outcome_requires_reconciliation}
    end
  end

  defp recovery_disposition(%{withdrawn: true}, _grant, _now), do: {:ok, :close}

  defp recovery_disposition(row, grant, now) do
    if within_window?(row, now) do
      with :ok <- current_grant(row, grant), do: {:ok, :retry}
    else
      # A closed sending window must not prevent recording reliable evidence.
      {:ok, :close}
    end
  end

  defp observation_binding(row, observation) when is_map(observation) do
    if observation[:verified] == true and
         observation[:effect_id] == row.effect_id and
         observation[:provider_key] == row.provider_key and
         observation[:binding] == row.binding and
         observation[:attempt_epoch] in row.attempted_epochs and
         is_binary(observation[:receipt]) and byte_size(observation.receipt) in 1..65_536 do
      :ok
    else
      {:error, :unverified_or_misbound_provider_observation}
    end
  end

  defp observation_binding(_row, _observation),
    do: {:error, :unverified_or_misbound_provider_observation}

  defp current_grant(row, grant) when is_map(grant) do
    if not row.withdrawn and grant[:active] == true and
         Enum.all?([:home, :tenant, :grant_id], &(grant[&1] == row.identity[&1])) do
      :ok
    else
      {:error, :consent_not_current}
    end
  end

  defp current_grant(_row, _grant), do: {:error, :consent_not_current}

  defp token(row),
    do: %{effect_id: row.effect_id, version: row.version, epoch: row.epoch, holder: row.holder}

  defp version(%{version: actual}, actual), do: :ok
  defp version(_row, _expected), do: {:error, :stale_delivery_version}

  defp claimable?(%{phase: :pending}, _now), do: true
  defp claimable?(%{phase: :leased, lease_until: until}, now), do: now >= until
  defp claimable?(_row, _now), do: false

  defp window_end(row), do: min(row.binding.deadline_at, row.binding.idempotency_valid_until)
  defp within_window?(row, now), do: now < window_end(row)
  defp natural?(n), do: is_integer(n) and n >= 0
  defp positive?(n), do: is_integer(n) and n > 0
  defp text?(value), do: is_binary(value) and byte_size(value) in 1..512
  defp encode(value), do: Integer.to_string(byte_size(value)) <> ":" <> value

  defp reference?(value),
    do: is_binary(value) and Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/, value)
end
