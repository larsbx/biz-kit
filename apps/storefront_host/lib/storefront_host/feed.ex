defmodule StorefrontHost.Feed do
  @moduledoc """
  A seller home's signed feed of its shown listings (phase C4). Another
  home reads it at `/feed.json` and accepts it only under the key it pinned
  when it followed the seller (`StorefrontHost.Peers`).

  The signature covers the actor, the sequence, the key id and every
  listing field, length-prefixed under the tag `biz-kit.feed.v1`, so no
  two feeds sign alike and a feed payload is never a licence's or an
  entitlement's.
  """

  @tag "biz-kit.feed.v1"
  @fields ~w(release name summary stage unreviewed lock total currency)

  @doc """
  The feed of `store`'s shown pages as `actor`, numbered `seq`, signed by
  `sign`. `member`, when given, is the seller's membership certificate
  (`StorefrontHost.MemberCert`), carried beside the feed: the vendor's
  signature covers it, so the feed's own signature does not.
  """
  @spec document(
          StorefrontCore.t(),
          String.t(),
          pos_integer(),
          (binary() -> binary()),
          map() | nil
        ) ::
          map()
  def document(store, actor, seq, sign, member \\ nil) when is_integer(seq) and seq > 0 do
    [key_id] = store |> StorefrontCore.keys() |> Map.keys()

    listings =
      for p <- StorefrontCore.catalogue(store) do
        %{
          "release" => p.release,
          "name" => p.name,
          "summary" => p.summary,
          "stage" => p.stage,
          "unreviewed" => p.unreviewed,
          "lock" => p.lock,
          "total" => p.quote.total,
          "currency" => p.quote.currency
        }
      end

    doc = %{
      "schema" => @tag,
      "actor" => actor,
      "seq" => seq,
      "key_id" => key_id,
      "listings" => listings
    }

    doc = Map.put(doc, "signature", Base.encode64(sign.(payload(doc))))
    if member, do: Map.put(doc, "member", member), else: doc
  end

  @doc "`:ok` when `doc` is a well-formed feed signed under its key id in `keys`."
  @spec verify(term(), %{String.t() => binary()}) :: :ok | {:error, :malformed | :tampered}
  def verify(doc, keys) do
    with true <- well_formed?(doc),
         {:ok, signature} <- Base.decode64(doc["signature"]),
         {:ok, key} <- Map.fetch(keys, doc["key_id"]),
         true <- LicenceCore.Canonical.signed_by?(payload(doc), signature, key) do
      :ok
    else
      false -> if well_formed?(doc), do: {:error, :tampered}, else: {:error, :malformed}
      _ -> {:error, :tampered}
    end
  end

  @doc "The fingerprint a seller gives out of band: the SHA-256 of its public key, lower-case hex."
  @spec fingerprint(binary()) :: String.t()
  def fingerprint(public_key),
    do: :sha256 |> :crypto.hash(public_key) |> Base.encode16(case: :lower)

  defp payload(doc) do
    listing = fn l -> Enum.map(@fields, &to_text(l[&1])) end

    LicenceCore.Canonical.encode(
      @tag,
      [doc["actor"], to_text(doc["seq"]), doc["key_id"], to_text(length(doc["listings"]))] ++
        Enum.flat_map(doc["listings"], listing)
    )
  end

  defp to_text(v) when is_binary(v), do: v
  defp to_text(v) when is_integer(v), do: Integer.to_string(v)
  defp to_text(v) when is_boolean(v), do: Atom.to_string(v)

  defp well_formed?(%{
         "schema" => @tag,
         "actor" => a,
         "seq" => s,
         "key_id" => k,
         "listings" => ls,
         "signature" => sig
       })
       when is_binary(a) and is_integer(s) and s > 0 and is_binary(k) and is_list(ls) and
              is_binary(sig),
       do: Enum.all?(ls, &listing?/1)

  defp well_formed?(_), do: false

  defp listing?(%{} = l),
    do:
      map_size(l) == length(@fields) and
        Enum.all?(@fields, fn
          f when f in ~w(stage total) -> is_integer(l[f])
          "unreviewed" -> is_boolean(l["unreviewed"])
          f -> is_binary(l[f])
        end)

  defp listing?(_), do: false
end
