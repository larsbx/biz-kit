defmodule CoopSubstrate.Derivations.Worker do
  @moduledoc """
  Decides pending `verify_artifact` permits (SpruceGoose handover M4), in
  place of SpruceGoose's Oban `derivations` queue.

  Durable intent is the ledger itself: a permit is pending until an outcome is
  admitted, and admission takes one outcome per permit. So the worker keeps no
  queue and no lease: a crashed, restarted or concurrent run re-derives the
  same outcome, and every append after the first is refused and skipped.

  `signer` is `%{role: "derivation_executor", key_id:, pubkey:, seed:}`, a key
  governance declared.
  """

  alias CoopSubstrate.{Derivations, Log}
  alias CoopSubstrate.Harness.Artifacts
  alias CoopSubstrate.Protocol.Envelope

  @unavailable "input artifact unavailable or altered"

  @doc "Decide every pending permit of `chapter`; returns the permit IDs this run recorded."
  def run_once(chapter, signer, server \\ Log.server()) do
    recorded =
      server
      |> Log.gate()
      |> Derivations.pending(chapter)
      |> Enum.filter(&(record(&1, chapter, signer, server) == :recorded))
      |> Enum.map(& &1.permit_id)

    %{recorded: recorded}
  end

  defp record(%{permit_id: id, payload: p}, chapter, signer, server) do
    with {:ok, decision} <- decide(p),
         {:ok, env} <- envelope(chapter, signer, Map.put(decision, "permit_id", id)),
         {:ok, _} <- Log.append(env, server),
         do: :recorded,
         else: (_ -> :skipped)
  end

  # Only the input itself decides `failed`: absent, altered or over the custody
  # bound. Any other error, storing the evidence included (a concurrent put of
  # the same bytes reads a partial file), is transient and leaves the permit
  # pending for the next run rather than deciding it wrongly forever.
  @final ~w(not_found artifact_tampered artifact_too_large)a

  defp decide(p) do
    {:ok, input} = Base.decode16(p["input_artifact_digest"], case: :lower)

    case Artifacts.verify(input) do
      {:ok, _} ->
        succeeded(Derivations.evidence(p))

      {:error, reason} when reason in @final ->
        {:ok, %{"outcome" => "failed", "failure_reason" => @unavailable}}

      error ->
        error
    end
  end

  defp succeeded(evidence) do
    with {:ok, digest} <- Artifacts.put(evidence),
         do:
           {:ok,
            %{"outcome" => "succeeded", "evidence_digest" => Base.encode16(digest, case: :lower)}}
  end

  defp envelope(chapter, signer, payload) do
    with {:ok, env} <-
           Envelope.new(%{
             event_id: CoopSubstrate.ULID.generate(),
             chapter_id: chapter,
             type: "DerivationOutcomeRecordedV1",
             payload: payload,
             signers: [Map.take(signer, [:role, :pubkey, :key_id])],
             timestamp_ms: System.system_time(:millisecond)
           }),
         do: Envelope.sign(env, signer.key_id, signer.seed)
  end
end
