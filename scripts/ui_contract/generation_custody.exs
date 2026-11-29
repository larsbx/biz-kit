defmodule BizKit.UI.GenerationCustody do
  @moduledoc """
  Read-only generation package rebuilding over existing scoped custody.
  Principal and scope must come from authenticated host context. No upload,
  receipt issuance, publication or execution. Evidence receipt references
  are supplied by trusted verification infrastructure, not a client.
  """
  alias BizKit.UI.{Generation, GenerationCanonical}
  @limit 1_048_576
  @hex ~r/\A[0-9a-f]{64}\z/
  @id ~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/

  def build(request, source, catalog, scope, principal, artifact_receipt) do
    build_from(request, source, catalog, scope, principal, artifact_receipt,
      &CoopSubstrate.ArtifactCustody.read/3, &GenerationCanonical.hash!/1)
  end

  def build_from(request, source, catalog, scope, principal, artifact_receipt, reader, hash)
      when is_map(source) and is_function(reader, 3) and is_function(hash, 1) do
    with {:ok, bytes} <- read_verified(reader, principal, scope, artifact_receipt, source[:artifact_digest]),
         {:ok, candidate} <- Generation.build(request, bytes, source, catalog, scope, hash) do
      {:ok, %{package: candidate, artifact_receipt: artifact_receipt}}
    else
      _ -> {:error, :generation_custody_unavailable}
    end
  end
  def build_from(_, _, _, _, _, _, _, _), do: {:error, :generation_custody_unavailable}

  @doc """
  Rebuild a custody-bound review packet. Each independently supplied checking
  receipt must have exactly one custody locator for its evidence bytes.
  The evidence content is not interpreted or accepted as a proof here.
  """
  def review_from(bound, request, source, catalog, scope, principal, reader, hash,
                  receipts, policy, evidence_locators)
      when is_map(bound) and is_list(receipts) and is_map(evidence_locators) and
           is_map(source) and is_function(reader, 3) and is_function(hash, 1) do
    with %{package: package, artifact_receipt: artifact_receipt} <- bound,
         {:ok, bytes} <- read_verified(reader, principal, scope, artifact_receipt, source[:artifact_digest]),
         {:ok, packet} <- Generation.review_packet(package, request, bytes, source, catalog, scope, hash, receipts, policy),
         true <- MapSet.new(Map.keys(evidence_locators)) == MapSet.new(Enum.map(receipts, & &1.obligation_id)),
         true <- length(Enum.uniq(Map.values(evidence_locators))) == map_size(evidence_locators),
         true <- artifact_receipt not in Map.values(evidence_locators),
         true <- Enum.all?(receipts, fn receipt ->
           match?({:ok, _}, read_verified(reader, principal, scope,
             evidence_locators[receipt.obligation_id], receipt.evidence_digest))
         end) do
      {:ok, %{packet: packet, artifact_receipt: artifact_receipt, evidence_locators: evidence_locators}}
    else
      _ -> {:error, :generation_custody_unavailable}
    end
  end
  def review_from(_, _, _, _, _, _, _, _, _, _, _), do: {:error, :generation_custody_unavailable}

  def review(bound, request, source, catalog, scope, principal, receipts, policy, locators) do
    review_from(bound, request, source, catalog, scope, principal,
      &CoopSubstrate.ArtifactCustody.read/3, &GenerationCanonical.hash!/1, receipts, policy, locators)
  end

  # Recheck the exact receipt bytes at use time; a historical receipt or
  # missing object is not sufficient. No data returned on failure.
  def read_verified(reader, principal, scope, receipt, expected)
      when is_function(reader, 3) do
    with true <- id?(principal) and scope?(scope) and id?(receipt),
         true <- is_binary(expected) and Regex.match?(@hex, expected),
         {:ok, bytes} when is_binary(bytes) and byte_size(bytes) in 1..@limit <- reader.(principal, scope, receipt),
         true <- Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == expected do
      {:ok, bytes}
    else
      _ -> {:error, :generation_custody_unavailable}
    end
  rescue
    _ -> {:error, :generation_custody_unavailable}
  catch
    _, _ -> {:error, :generation_custody_unavailable}
  end
  def read_verified(_, _, _, _, _), do: {:error, :generation_custody_unavailable}

  defp scope?({c, t, p}), do: Enum.all?([c, t, p], &id?/1)
  defp scope?(_), do: false
  defp id?(v), do: is_binary(v) and Regex.match?(@id, v)
end
