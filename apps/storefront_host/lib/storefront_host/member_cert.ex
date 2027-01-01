defmodule StorefrontHost.MemberCert do
  @moduledoc """
  A membership certificate: Biz-kit, as vendor, vouches that `actor` is a
  member whose signing key has `fingerprint`, paid through a day, with a
  number of grace days (`MembershipCore.Membership`). Signed like a licence
  (`LicenceCore.Canonical`, tag `biz-kit.member.v1`) by a vendor key, it is
  checked offline against the vendor keys a home trusts, the same
  `trust.json` that checks its licence; no Biz-kit service is consulted.

  A buyer home uses it to follow a seller without being handed a fingerprint
  (V1) and to show and buy that seller's listings only while it is a member
  (V2-V5, `StorefrontHost.Peers`).
  """

  alias LicenceCore.Canonical
  alias MembershipCore.Membership

  @rotation "biz-kit.rotation.v1"
  @tag "biz-kit.member.v1"
  @fields ~w(actor fingerprint paid_through grace_days issued_on key_id signature)

  @doc "A certificate for `actor`'s key `fingerprint`, signed by `sign` under the vendor key `key_id`."
  def issue(
        actor,
        fingerprint,
        %Date{} = paid_through,
        grace_days,
        %Date{} = issued_on,
        key_id,
        sign
      )
      when is_integer(grace_days) and grace_days >= 0 do
    doc = %{
      "schema" => @tag,
      "actor" => actor,
      "fingerprint" => fingerprint,
      "paid_through" => Date.to_iso8601(paid_through),
      "grace_days" => grace_days,
      "issued_on" => Date.to_iso8601(issued_on),
      "key_id" => key_id
    }

    Map.put(doc, "signature", Base.encode64(sign.(payload(doc))))
  end

  @doc """
  Bind a complete, ordered public history to a signed membership. Each row
  is [epoch, seller key id, fingerprint]. The vendor signs the entire prefix
  again, so a buyer need not retain trust in an earlier vendor signing key.
  """
  def checkpoint(member, history, sign) do
    doc = %{
      "schema" => @rotation,
      "member" => member,
      "epoch" => length(history),
      "history" => history
    }

    if valid_history?(doc, member["fingerprint"]) do
      {:ok, Map.put(doc, "signature", Base.encode64(sign.(rotation_payload(doc))))}
    else
      {:error, :history}
    end
  end

  @doc "The vouched actor, key fingerprint and membership, when `doc` is signed by a key in `trust`."
  @spec verify(term(), %{String.t() => binary()}) ::
          {:ok,
           %{
             actor: String.t(),
             fingerprint: String.t(),
             issued_on: Date.t(),
             history: list(),
             membership: Membership.t()
           }}
          | {:error, :malformed | :forged | :tampered | :history}
  def verify(%{"schema" => @rotation} = doc, trust) when is_map(trust) do
    with %{"member" => %{"schema" => @tag} = member, "signature" => sig}
         when map_size(doc) == 5 and is_binary(sig) <- doc,
         {:ok, vouched} <- verify(member, trust),
         true <- valid_history?(doc, vouched.fingerprint) || {:error, :history},
         {:ok, signature} <- Base.decode64(sig),
         key = Map.fetch!(trust, member["key_id"]),
         true <- Canonical.signed_by?(rotation_payload(doc), signature, key) do
      {:ok, %{vouched | history: doc["history"]}}
    else
      {:error, _} = error -> error
      false -> {:error, :tampered}
      _ -> {:error, :malformed}
    end
  end

  def verify(doc, trust) when is_map(trust) do
    with {:ok, paid, issued_on, signature} <- decode(doc),
         {:ok, key} <- Map.fetch(trust, doc["key_id"]) |> found(),
         true <- Canonical.signed_by?(payload(doc), signature, key) || {:error, :tampered} do
      {:ok,
       %{
         actor: doc["actor"],
         history: [],
         fingerprint: doc["fingerprint"],
         issued_on: issued_on,
         membership: Membership.new(doc["actor"], paid, doc["grace_days"])
       }}
    end
  end

  defp valid_history?(%{"epoch" => n, "history" => rows}, fp)
       when is_integer(n) and n > 0 and is_list(rows) and length(rows) == n do
    indexed = Enum.with_index(rows, 1)

    Enum.all?(indexed, fn
      {[epoch, id, digest], index} ->
        epoch === index and Canonical.text?(id) and is_binary(digest) and
          Regex.match?(~r/\A[0-9a-f]{64}\z/, digest)

      _ ->
        false
    end) and
      length(Enum.uniq_by(rows, &Enum.at(&1, 1))) == n and
      length(Enum.uniq_by(rows, &List.last/1)) == n and
      List.last(List.last(rows)) == fp
  end

  defp valid_history?(_, _), do: false

  defp rotation_payload(doc) do
    member = doc["member"]

    rows =
      Enum.flat_map(doc["history"], fn [epoch, id, fp] ->
        [Integer.to_string(epoch), id, fp]
      end)

    fields = [payload(member), member["signature"], Integer.to_string(doc["epoch"])]
    Canonical.encode(@rotation, fields ++ rows)
  end

  defp found({:ok, key}), do: {:ok, key}
  defp found(:error), do: {:error, :forged}

  defp decode(%{"schema" => @tag} = doc) do
    with true <- map_size(doc) == length(@fields) + 1,
         true <- Enum.all?(@fields -- ["grace_days"], &Canonical.text?(doc[&1])),
         true <- is_integer(doc["grace_days"]) and doc["grace_days"] >= 0,
         {:ok, paid} <- Date.from_iso8601(doc["paid_through"]),
         {:ok, issued_on} <- Date.from_iso8601(doc["issued_on"]),
         {:ok, signature} <- Base.decode64(doc["signature"]) do
      {:ok, paid, issued_on, signature}
    else
      _ -> {:error, :malformed}
    end
  end

  defp decode(_), do: {:error, :malformed}

  defp payload(doc) do
    Canonical.encode(@tag, [
      doc["actor"],
      doc["fingerprint"],
      doc["paid_through"],
      Integer.to_string(doc["grace_days"]),
      doc["issued_on"],
      doc["key_id"]
    ])
  end
end
