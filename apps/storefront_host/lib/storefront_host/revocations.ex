defmodule StorefrontHost.Revocations do
  @moduledoc """
  The vendor's revocation list (owner decision D3, gate N4): Biz-kit, as
  vendor, revokes a seller's membership from a day, before its paid-through
  day. Signed like a membership certificate (`LicenceCore.Canonical`, tag
  `biz-kit.revocations.v1`) by a vendor key, it is checked offline against
  the vendor keys a buyer home trusts, whoever handed it over.

      {"schema": "biz-kit.revocations.v1", "seq": 3, "issued_on": "2026-12-30",
       "entries": [{"actor": "https://...", "from": "2026-12-30"}],
       "key_id": "...", "signature": "..."}

  The list is cumulative: each one the vendor issues keeps every earlier
  entry, and its `seq` is higher. A buyer home holds the newest it has seen
  (`StorefrontHost.Peers.learn/2`, rule R1) and judges sales and installs by
  it (R2, R3): a revocation stops new sales from its day on, never a
  purchase made before it.
  """

  alias LicenceCore.Canonical

  @tag "biz-kit.revocations.v1"
  @fields ~w(schema seq issued_on entries key_id signature)

  @type entries :: %{String.t() => Date.t()}

  @doc "A list numbered `seq` revoking each `{actor, from}`, signed by `sign` under the vendor key `key_id`."
  def issue(seq, revoked, %Date{} = issued_on, key_id, sign) when is_integer(seq) and seq > 0 do
    doc = %{
      "schema" => @tag,
      "seq" => seq,
      "issued_on" => Date.to_iso8601(issued_on),
      "entries" =>
        revoked
        |> Enum.sort()
        |> Enum.map(fn {actor, %Date{} = from} ->
          %{"actor" => actor, "from" => Date.to_iso8601(from)}
        end),
      "key_id" => key_id
    }

    Map.put(doc, "signature", Base.encode64(sign.(payload(doc))))
  end

  @doc "The list's number and the day each actor is revoked from, when `doc` is signed by a key in `trust`."
  @spec verify(term(), %{String.t() => binary()}) ::
          {:ok, %{seq: pos_integer(), entries: entries()}}
          | {:error, :malformed | :forged | :tampered}
  def verify(doc, trust) when is_map(trust) do
    with {:ok, entries, signature} <- decode(doc),
         {:ok, key} <- found(Map.fetch(trust, doc["key_id"])),
         true <- Canonical.signed_by?(payload(doc), signature, key) || {:error, :tampered} do
      {:ok, %{seq: doc["seq"], entries: entries}}
    end
  end

  @doc "Whether `entries` revoke `actor` on `day`."
  @spec revoked?(entries(), String.t(), Date.t()) :: boolean()
  def revoked?(entries, actor, %Date{} = day) do
    case entries do
      %{^actor => from} -> not Date.before?(day, from)
      _ -> false
    end
  end

  defp found({:ok, key}), do: {:ok, key}
  defp found(:error), do: {:error, :forged}

  defp decode(%{"schema" => @tag} = doc) do
    with true <- Enum.sort(Map.keys(doc)) == Enum.sort(@fields),
         true <- is_integer(doc["seq"]) and doc["seq"] > 0,
         true <- Canonical.text?(doc["key_id"]),
         true <- Canonical.text?(doc["issued_on"]) and Canonical.text?(doc["signature"]),
         {:ok, _} <- Date.from_iso8601(doc["issued_on"]),
         {:ok, entries} <- entries(doc["entries"]),
         {:ok, signature} <- Base.decode64(doc["signature"]) do
      {:ok, entries, signature}
    else
      _ -> {:error, :malformed}
    end
  end

  defp decode(_), do: {:error, :malformed}

  defp entries(list) when is_list(list) do
    pairs =
      for %{"actor" => actor, "from" => from} = e <- list,
          map_size(e) == 2,
          Canonical.text?(actor) and Canonical.text?(from),
          {:ok, day} <- [Date.from_iso8601(from)],
          do: {actor, day}

    if length(pairs) == length(list) and
         length(Enum.uniq_by(pairs, &elem(&1, 0))) == length(pairs),
       do: {:ok, Map.new(pairs)},
       else: :error
  end

  defp entries(_), do: :error

  # Length-prefixed fields, two per entry after the header: injective.
  defp payload(doc) do
    Canonical.encode(
      @tag,
      [Integer.to_string(doc["seq"]), doc["issued_on"], doc["key_id"]] ++
        Enum.flat_map(doc["entries"], &[&1["actor"], &1["from"]])
    )
  end
end
