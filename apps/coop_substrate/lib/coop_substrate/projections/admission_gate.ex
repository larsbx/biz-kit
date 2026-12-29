defmodule CoopSubstrate.Projections.AdmissionGate do
  @moduledoc "Combined admission fold; existing ledgers retain their original Membership shape."
  @behaviour CoopSubstrate.Projection
  alias CoopSubstrate.{Procurement, Scf}
  alias CoopSubstrate.CommercialAdmission
  alias CoopSubstrate.Projections.Membership

  def init, do: Map.merge(Membership.init(), own_init())

  defp own_init do
    %{
      commercial_admission: CommercialAdmission.init(),
      member_key_epochs: %{},
      legacy_archived_writers: MapSet.new()
    }
  end

  @doc """
  The gate's keys that no configured domain may take, those `init/0` leaves
  unset included: two folds' own, and the Log's mark on a batch.
  """
  def core_slots,
    do: [
      :procurement,
      :scf,
      :defer_transition | Map.keys(Membership.core_init()) ++ Map.keys(own_init())
    ]

  def handle_event(env, gate) do
    next =
      cond do
        Procurement.event?(env.type) -> Map.put(gate, :procurement, Procurement.fold!(env, gate))
        Scf.event?(env.type) -> Map.put(gate, :scf, Scf.fold!(env, gate))
        true -> env |> Membership.handle_event(gate) |> then(&Scf.observe(env, &1))
      end

    next = track_member_key_epoch(env, next)
    next = track_history_archive(env, next)
    CommercialAdmission.fold(env, gate, next)
  end

  # Admission uses the ordered prefix, including earlier events in one batch.
  # This tracks an admitted assertion, not archive-file integrity or completeness.
  defp track_history_archive(
         %{type: "LegacyHistoryArchived", chapter_id: chapter, payload: payload},
         gate
       ) do
    update_in(gate, [:legacy_archived_writers], fn writers ->
      MapSet.put(writers, {chapter, payload["writer"]})
    end)
  end

  defp track_history_archive(_env, gate), do: gate

  # The Log assigns this position before validating and folding the batch.
  # Replay restores the same position even if a rotation restores old keys.
  defp track_member_key_epoch(%{type: type} = env, gate)
       when type in ~w(MemberRegistered KeyRotated KeyRecoveryRotated) do
    member = {env.chapter_id, env.payload["member_id"]}

    if Map.has_key?(gate.members, member) do
      put_in(gate, [:member_key_epochs, Access.key(member)], env.global_seq)
    else
      gate
    end
  end

  defp track_member_key_epoch(_env, gate), do: gate
end
