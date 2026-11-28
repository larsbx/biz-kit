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
