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

  @doc "The vouched actor, key fingerprint and membership, when `doc` is signed by a key in `trust`."
  @spec verify(term(), %{String.t() => binary()}) ::
          {:ok,
           %{
             actor: String.t(),
             fingerprint: String.t(),
             issued_on: Date.t(),
             membership: Membership.t()
           }}
          | {:error, :malformed | :forged | :tampered}
  def verify(doc, trust) when is_map(trust) do
    with {:ok, paid, issued_on, signature} <- decode(doc),
         {:ok, key} <- Map.fetch(trust, doc["key_id"]) |> found(),
         true <- Canonical.signed_by?(payload(doc), signature, key) || {:error, :tampered} do
      {:ok,
       %{
         actor: doc["actor"],
         fingerprint: doc["fingerprint"],
         issued_on: issued_on,
         membership: Membership.new(doc["actor"], paid, doc["grace_days"])
       }}
    end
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
