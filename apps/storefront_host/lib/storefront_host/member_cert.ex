defmodule StorefrontHost.MemberCert do
  @moduledoc """
  A membership certificate: the cooperative vouches that business `entity`
  of `chapter`, whose home signs its feed as `actor` under the key with
  `fingerprint`, is a member paid through a day, with a number of grace days
  (docs/architecture/2026-12-22-membership-through-the-cooperative.md).

  It is issued only from the entity's membership records on the
  cooperative's signed Log, through `MembershipCore.Cooperative` (C1-C3):
  nothing else can set the paid-through day, and an entity with no confirmed,
  paid-up member gets no certificate. It is signed like a licence
  (`LicenceCore.Canonical`, tag `biz-kit.member.v2`) by a cooperative key and
  checked offline against the cooperative keys a home trusts, which are not
  the vendor keys that check its licence. Vendor-signed `v1` certificates no
  longer count. No cooperative service is consulted.

  A buyer home uses it to follow a seller without being handed a fingerprint
  (V1) and to show and buy that seller's listings only while it is a member
  (V2-V5, `StorefrontHost.Peers`).
  """

  alias LicenceCore.Canonical
  alias MembershipCore.{Cooperative, Membership}

  @tag "biz-kit.member.v2"
  @texts ~w(chapter entity actor fingerprint paid_through issued_on key_id signature)
  @fields ["grace_days" | @texts]

  @type subject :: %{
          chapter: String.t(),
          entity: String.t(),
          actor: String.t(),
          fingerprint: String.t()
        }
  @type vouched :: %{
          chapter: String.t(),
          entity: String.t(),
          actor: String.t(),
          fingerprint: String.t(),
          membership: Membership.t()
        }

  @doc """
  The certificate the cooperative's `records` for `subject.entity` grant,
  signed by `sign` under the cooperative key `key_id`; `{:error,
  :not_member}` if they grant no membership on any day (C1, C2).
  """
  @spec issue(subject(), [Cooperative.record()], Date.t(), String.t(), (binary() -> binary())) ::
          {:ok, map()} | {:error, :not_member}
  def issue(subject, records, %Date{} = issued_on, key_id, sign) do
    m = Cooperative.membership(subject.entity, records)

    if m == Cooperative.none(subject.entity) do
      {:error, :not_member}
    else
      doc = %{
        "schema" => @tag,
        "chapter" => subject.chapter,
        "entity" => subject.entity,
        "actor" => subject.actor,
        "fingerprint" => subject.fingerprint,
        "paid_through" => Date.to_iso8601(m.paid_through),
        "grace_days" => m.grace_days,
        "issued_on" => Date.to_iso8601(issued_on),
        "key_id" => key_id
      }

      {:ok, Map.put(doc, "signature", Base.encode64(sign.(payload(doc))))}
    end
  end

  @doc "What `doc` vouches for, when it is signed by one of the cooperative keys `keys`."
  @spec verify(term(), %{String.t() => binary()}) ::
          {:ok, vouched()} | {:error, :malformed | :forged | :tampered}
  def verify(doc, keys) when is_map(keys) do
    with {:ok, paid, signature} <- decode(doc),
         {:ok, key} <- Map.fetch(keys, doc["key_id"]) |> found(),
         true <- Canonical.signed_by?(payload(doc), signature, key) || {:error, :tampered} do
      {:ok,
       %{
         chapter: doc["chapter"],
         entity: doc["entity"],
         actor: doc["actor"],
         fingerprint: doc["fingerprint"],
         membership: Membership.new(doc["entity"], paid, doc["grace_days"])
       }}
    end
  end

  defp found({:ok, key}), do: {:ok, key}
  defp found(:error), do: {:error, :forged}

  defp decode(%{"schema" => @tag} = doc) do
    with true <- map_size(doc) == length(@fields) + 1,
         true <- Enum.all?(@texts, &Canonical.text?(doc[&1])),
         true <- is_integer(doc["grace_days"]) and doc["grace_days"] >= 0,
         {:ok, paid} <- Date.from_iso8601(doc["paid_through"]),
         true <- Membership.fits?(paid, doc["grace_days"]),
         {:ok, _} <- Date.from_iso8601(doc["issued_on"]),
         {:ok, signature} <- Base.decode64(doc["signature"]) do
      {:ok, paid, signature}
    else
      _ -> {:error, :malformed}
    end
  end

  defp decode(_), do: {:error, :malformed}

  defp payload(doc) do
    Canonical.encode(@tag, [
      doc["chapter"],
      doc["entity"],
      doc["actor"],
      doc["fingerprint"],
      doc["paid_through"],
      Integer.to_string(doc["grace_days"]),
      doc["issued_on"],
      doc["key_id"]
    ])
  end
end
