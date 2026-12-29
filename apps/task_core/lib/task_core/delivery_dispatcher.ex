defmodule TaskCore.DeliveryDispatcher do
  @moduledoc """
  Proposed trusted-port adapter for `TaskCore.Delivery`; contains no provider I/O.

  `prepare(key)` returns a specification from fresh authoritative replay.
  `register_bundle(plan)` reuses the host's complete effect-bundle transaction:
  all required effects, processed receipt and cursor commit together. It must
  return only after commit and reject an existing ID with a different binding.
  `snapshot(id)` reads the durable effect. `claim(id, version)` applies the
  policy under CAS and grant locking and returns the committed lease token.
  `begin_attempt(id, lease, plan)` rechecks consent and the immutable binding,
  commits the unknown outcome, and only then returns the provider request.
  No port may report a successful begin before its transaction commits.

  `invoke(request)` is the sole side-effect port; it must use the unchanged
  provider key and request binding. In the supplied tests it is synthetic.
  `record_outcome(id, version, observation)` authenticates provider evidence
  and applies the policy under current-version CAS. Stale callbacks are held
  for reconciliation. `observe(row)` is read-only; `recover(id, version, obs)`
  applies a final absence decision while holding the fresh grant lock.

  The ports are trusted server capabilities, never user- or model-supplied
  functions. The adapter cannot close the race between a committed begin and
  external provider acceptance. Withdrawal can win during that interval.
  """

  alias TaskCore.{Delivery, Dispatcher}

  @doc "Reuse the existing enqueue protocol with the complete-bundle store port."
  def enqueue(key, ports) do
    Dispatcher.enqueue(key, %{
      prepare: fn key -> prepare(key, ports) end,
      register: ports.register_bundle
    })
  end

  def deliver(key, ports) do
    with {:ok, plan} <- prepare(key, ports),
         {:ok, _disposition} <- ports.register_bundle.(plan),
         {:ok, row} <- ports.snapshot.(plan.effect_id),
         {:ok, ^row} <- Delivery.register(row, plan.spec) do
      if row.phase in [:pending, :leased] do
        claim_and_begin(key, plan, row, ports)
      else
        {:ok, %{effect_id: row.effect_id, phase: row.phase, disposition: :held_or_complete}}
      end
    end
  rescue
    _ -> {:error, :delivery_requires_reconciliation}
  catch
    _, _ -> {:error, :delivery_requires_reconciliation}
  end

  @doc "Read-only observation can reconcile accepted effects after withdrawal."
  def reconcile(effect_id, ports) do
    with {:ok, row} <- ports.snapshot.(effect_id),
         {:ok, observation} <- ports.observe.(row) do
      case observation[:state] do
        :accepted -> ports.record_outcome.(effect_id, row.version, observation)
        :absent -> ports.recover.(effect_id, row.version, observation)
        _ -> {:error, :delivery_requires_reconciliation}
      end
    end
  rescue
    _ -> {:error, :delivery_requires_reconciliation}
  catch
    _, _ -> {:error, :delivery_requires_reconciliation}
  end

  defp prepare(key, ports) do
    with {:ok, spec} <- ports.prepare.(key),
         {:ok, row} <- Delivery.new(spec) do
      {:ok, %{effect_id: row.effect_id, spec: spec, row: row}}
    end
  end

  defp claim_and_begin(key, plan, row, ports) do
    with {:ok, lease} <- ports.claim.(plan.effect_id, row.version),
         {:ok, fresh_plan} <- prepare(key, ports),
         true <- fresh_plan == plan,
         {:ok, request} <- ports.begin_attempt.(plan.effect_id, lease, plan),
         true <- request.effect_id == plan.effect_id,
         true <- request.provider_key == plan.row.provider_key,
         true <- request.binding == plan.row.binding do
      invoke_and_record(request, ports)
    else
      false -> {:error, :delivery_binding_changed}
      {:error, _} = error -> error
      _ -> {:error, :delivery_requires_reconciliation}
    end
  end

  defp invoke_and_record(request, ports) do
    with {:ok, observation} <- ports.invoke.(request),
         {:ok, %Delivery{phase: :provider_accepted} = row} <-
           ports.record_outcome.(request.effect_id, request.expected_version, observation) do
      {:ok,
       %{
         effect_id: row.effect_id,
         phase: row.phase,
         disposition: :provider_accepted,
         backend_ref: row.accepted_ref,
         provider_contract_breach: row.provider_contract_breach
       }}
    else
      _ -> {:error, :delivery_requires_reconciliation}
    end
  end
end
