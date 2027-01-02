defmodule StorefrontHost.Peers do
  @moduledoc """
  A buyer home's view of the seller homes it follows (phase C4, rules F1-F5;
  formal/quint/obligations/storefront_host_federation.qnt). There is no
  central directory: a home learns of a peer only by following it.

    F1 `follow/5` pins the peer's key whose fingerprint was given out of
       band; only a followed peer's feed is ingested.
    F2 a feed is accepted only if signed under the pinned key and naming
       the followed actor.
    F3 a feed is accepted only if its sequence is above the last accepted.
    F4 `accept/4` installs a release only from an entitlement made out to
       this home, signed under the pinned key, whose lock is the lock the
       accepted feed listed.
    F5 unfollowing drops listings and keeps the continuity anchor and
       purchases. Nothing removes an install.

  Membership across homes (formal/quint/obligations/storefront_host_membership.qnt):
  a seller is a member while the home holds a membership certificate for it
  (`StorefrontHost.MemberCert`) signed by a vendor key the home trusts.

    V1 `follow_member/6` pins the key a certificate names: no fingerprint
       is handed over, the vendor vouches for it.
    V2 a feed is accepted, and its listings shown, only while the held
       certificate is active or in grace.
    V3 in grace a feed may not add a release the home has not seen.
    V4 a purchase installs only if its entitlement was issued on a day the
       seller was a member, and not after today; it then installs whatever
       the seller's status now (S4: what was bought is owned for good).
    V5 a certificate in a feed must name the pinned key; the held one is
       replaced only by one paid further.

  Early revocation (owner decision D3,
  formal/quint/obligations/storefront_host_revocation.qnt): the vendor's
  signed revocation list (`StorefrontHost.Revocations`), from any source.

    R1 `learn/2` holds a list only if signed by a vendor key the home trusts
       and numbered above the held one.
    R2 from the day a held list revokes a seller, it is not a member: none
       of its listings are shown, and its feeds and new follows are refused.
    R3 an entitlement the seller dated on or after that day does not
       install; one dated before it does (V4, S4).

  Replacing a seller's signing key (gate N4,
  formal/quint/obligations/storefront_host_rotation.qnt):

    K1 a new pin needs a trusted vendor's signed history extending the
       local prefix, including every skipped epoch. A legacy certificate
       alone cannot move the pin. A renewal keeps the entire prefix.
    K2 only the active pin admits new purchases. An exact purchase verified
       and recorded before retirement remains installable (S4), regardless
       of changes to the catalogue. Dates never prove prior observation.

  Every refusal leaves the state unchanged.
  """

  alias MembershipCore.Membership
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Feed, MemberCert, Revocations}

  defstruct holder: nil,
            trust: %{},
            peers: %{},
            installed: [],
            anchors: %{},
            purchases: %{},
            revocations: %{seq: 0, entries: %{}}

  @type t :: %__MODULE__{}

  @doc "An empty home that buys as `holder` and trusts the vendor keys `trust` (`trust.json`)."
  def new(holder, trust \\ %{}) when is_binary(holder) and is_map(trust),
    do: %__MODULE__{holder: holder, trust: trust}

  @doc "F1: follows `actor` at `url`, pinning the key in `keys` (`/keys.json`) with `fingerprint`."
  def follow(%__MODULE__{} = home, actor, url, keys, fingerprint) do
    with {:ok, key} <- find_key(keys, fingerprint, nil),
         do: attach(home, actor, url, key, nil)
  end

  defp find_key(keys, fingerprint, expected) when is_map(keys) do
    Enum.find_value(keys, {:error, :fingerprint}, fn {id, encoded} ->
      with true <- is_binary(id) and (is_nil(expected) or expected == id),
           true <- is_binary(encoded),
           {:ok, <<_::256>> = key} <- Base.decode64(encoded),
           true <- Feed.fingerprint(key) == fingerprint,
           do: {:ok, {id, key}},
           else: (_ -> nil)
    end)
  end

  defp find_key(_, _, _), do: {:error, :fingerprint}

  @doc "V1: follow by certificate without resetting a previous pin or sequence."
  def follow_member(%__MODULE__{} = home, actor, url, keys, cert, today) do
    with {:ok, v} <- vouched(home, actor, cert),
         :ok <- unrevoked(home, actor, today),
         :ok <- current_date(v, today),
         true <- member?(v.membership, today) || {:error, :lapsed},
         id = if(v.history != [], do: Enum.at(List.last(v.history), 1)),
         {:ok, key} <- find_key(keys, v.fingerprint, id) do
      attach(home, actor, url, key, v)
    end
  end

  defp attach(home, actor, url, key, v) do
    previous = home.peers[actor] || home.anchors[actor]

    initial = %{key: key, seq: 0, retired: %{}, history: [], pinned_on: nil}
    peer = previous || initial

    with {:ok, peer} <- reattach(peer, key, v, home.peers[actor]) do
      peer = Map.merge(peer, %{url: url, listings: [], member: v && v.membership})
      peers = Map.put(home.peers, actor, peer)
      {:ok, %{home | peers: peers, anchors: Map.delete(home.anchors, actor)}}
    end
  end

  defp reattach(%{key: key} = peer, key, v, _subscription), do: renew(peer, v)

  # On re-subscription V1 can advance an inactive anchor. No listing is
  # restored until a fresh F2/F3 feed, just as on initial subscription.
  defp reattach(peer, {id, key}, %{} = v, nil) do
    with :ok <- never_pinned(peer, id, key),
         :ok <- not_older(peer.pinned_on, v.issued_on),
         :ok <- matches_key(v, {id, key}),
         :ok <- continuity(peer, v.history, :move) do
      {:ok, move(peer, {id, key}, v)}
    end
  end

  defp reattach(_, _, _, _), do: {:error, :rotation_required}

  @doc """
  Replaces the vendor keys the home trusts (`trust.json`, gate N4): a
  rotated vendor key is added, a withdrawn one dropped. Every held
  membership is dropped with it, so nothing a withdrawn key vouched for
  still counts; a seller's next feed restores its membership under the new
  trust (V5). Pins, revocations and installs are kept.
  """
  @spec trust(t(), %{String.t() => binary()}) :: t()
  def trust(%__MODULE__{} = home, trust) when is_map(trust),
    do: %{
      home
      | trust: trust,
        peers: Map.new(home.peers, fn {a, p} -> {a, %{p | member: nil}} end)
    }

  @doc "R1: holds the vendor's revocation list `doc` if it is trusted and newer than the held one."
  @spec learn(t(), term()) :: {:ok, t()} | {:error, :malformed | :forged | :tampered | :stale}
  def learn(%__MODULE__{} = home, doc) do
    with {:ok, list} <- Revocations.verify(doc, home.trust) do
      if list.seq > home.revocations.seq,
        do: {:ok, %{home | revocations: list}},
        else: {:error, :stale}
    end
  end

  @doc "The revocation list held: its number (0 for none) and the day each actor is revoked from."
  def revocations(%__MODULE__{revocations: r}), do: r

  @doc "The key pinned for `actor`, or nil."
  def pinned(%__MODULE__{peers: peers}, actor), do: get_in(peers, [actor, :key])

  @doc "The URL `actor` was followed at, or nil."
  def url(%__MODULE__{peers: peers}, actor), do: get_in(peers, [actor, :url])

  @doc "F2, F3, V2, V3, V5: accepts `actor`'s feed `doc` on `today`."
  @spec ingest(t(), String.t(), term(), Date.t()) ::
          {:ok, t()}
          | {:error,
             :not_followed
             | :malformed
             | :tampered
             | :forged
             | :wrong_actor
             | :stale
             | :fingerprint
             | :not_member
             | :revoked
             | :grace
             | :history
             | :history_required
             | :key_id
             | :future_cert
             | :rotated
             | :retired}
  def ingest(%__MODULE__{} = home, actor, doc, today) do
    with {:ok, peer} <- peer(home, actor),
         {id, key} = peer.key,
         :ok <- pinned_id(peer, doc),
         :ok <- Feed.verify(doc, %{id => key}),
         :ok <- if(doc["actor"] == actor, do: :ok, else: {:error, :wrong_actor}),
         :ok <- if(doc["seq"] > peer.seq, do: :ok, else: {:error, :stale}),
         {:ok, peer} <- carried(home, actor, peer, doc["member"], today),
         :ok <- unrevoked(home, actor, today),
         :ok <- may_list(peer.member, peer.listings, doc["listings"], today) do
      {:ok,
       put_in(home.peers[actor], %{
         peer
         | seq: doc["seq"],
           listings: doc["listings"]
       })}
    end
  end

  @doc """
  K1: moves `actor`'s pin to the key its feed `doc` is signed under, found
  in the seller's `keys` (`/keys.json`), on the vendor certificate the feed
  carries, then ingests the feed (F2-F3, V2-V5, R2).
  """
  @spec rotate(t(), String.t(), map(), term(), Date.t()) ::
          {:ok, t()}
          | {:error,
             :not_followed
             | :retired
             | :uncertified
             | :fingerprint
             | :stale_cert
             | :not_member
             | :revoked
             | atom()}
  def rotate(%__MODULE__{} = home, actor, keys, doc, today) do
    # The feed is then ingested under the new pin, which checks the rest of
    # K1 with F2-F3, V2 and V5: its signature under the new key, that the
    # certificate vouches for that key, the membership and no revocation.
    with {:ok, peer} <- peer(home, actor),
         {:ok, id, key} <- served(keys, doc),
         :ok <- never_pinned(peer, id, key),
         {:ok, cert} <- if(doc["member"], do: {:ok, doc["member"]}, else: {:error, :uncertified}),
         {:ok, vouched} <- vouched(home, actor, cert),
         :ok <- not_older(peer.pinned_on, vouched.issued_on),
         :ok <- current_date(vouched, today),
         :ok <- matches_key(vouched, {id, key}),
         :ok <- continuity(peer, vouched.history, :move) do
      moved = move(peer, {id, key}, vouched)
      ingest(put_in(home.peers[actor], moved), actor, doc, today)
    end
  end

  defp move(peer, key, v) do
    {old_id, old_key} = peer.key

    Map.merge(peer, %{
      key: key,
      history: v.history,
      pinned_on: v.issued_on,
      member: v.membership,
      retired: Map.put(peer.retired, old_id, {old_key, v.issued_on})
    })
  end

  @doc "V2: every listing of every peer that is a member on `today`, from its last accepted feed."
  def listings(%__MODULE__{peers: peers} = home, today) do
    for {actor, p} <- Enum.sort(peers),
        member?(p.member, today),
        unrevoked(home, actor, today) == :ok,
        l <- p.listings do
      %{
        actor: actor,
        url: p.url,
        release: l["release"],
        name: l["name"],
        stage: l["stage"],
        unreviewed: l["unreviewed"],
        lock: l["lock"],
        total: l["total"],
        currency: l["currency"]
      }
    end
  end

  @doc "F4, V4: installs `release` bought from `actor` with the entitlement `doc` on `today`."
  @spec accept(t(), String.t(), String.t(), term(), Date.t()) ::
          {:ok, t()}
          | {:error,
             :not_followed | :not_member | :revoked | :not_listed | :lock_mismatch | atom()}
  def accept(%__MODULE__{} = home, actor, release, doc, today) do
    with {:ok, home} <- remember(home, actor, release, doc, today) do
      entry = %{actor: actor, release: release, lock: doc["lock"]}
      {:ok, %{home | installed: Enum.uniq(home.installed ++ [entry])}}
    end
  end

  @doc """
  Record an exact verified purchase, possibly before installing it. This
  buyer-owned evidence survives a rotation. An order id, a seller-supplied
  date or an existing install of the same release is insufficient.
  """
  def remember(%__MODULE__{} = home, actor, release, doc, today) do
    with {:ok, peer} <- peer(home, actor),
         {:ok, e} <- Receipt.decode(doc) do
      ref = {actor, release, Receipt.encode(e)}

      case home.purchases do
        %{^ref => {id, key}} ->
          with :ok <- verify(doc, home.holder, e.lock, %{id => key}),
               :ok <- unrevoked(home, actor, e.issued_on),
               false <- Date.after?(e.issued_on, today) && {:error, :not_member},
               do: {:ok, home}

        _ ->
          with {:ok, lock} <- listed_lock(peer, release),
               :ok <- pinned_id(peer, doc),
               {id, key} = peer.key,
               :ok <- verify(doc, home.holder, lock, %{id => key}),
               true <- e.seller == actor || {:error, :wrong_actor},
               true <- e.release == release || {:error, :wrong_release},
               :ok <- sold_while_member(home, actor, peer.member, doc, today) do
            {:ok, %{home | purchases: Map.put(home.purchases, ref, peer.key)}}
          end
      end
    end
  end

  @doc "The original signing key of a locally verified purchase."
  def purchase_key(home, actor, release, doc) do
    {:ok, e} = Receipt.decode(doc)
    Map.fetch!(home.purchases, {actor, release, Receipt.encode(e)})
  end

  @doc "Everything installed, oldest first."
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "F5: drop the subscription, retaining the local floor and purchases."
  def unfollow(%__MODULE__{} = home, actor) do
    case Map.pop(home.peers, actor) do
      {nil, _} ->
        home

      {peer, peers} ->
        anchor = Map.take(peer, [:key, :seq, :pinned_on, :history, :retired])
        %{home | peers: peers, anchors: Map.put(home.anchors, actor, anchor)}
    end
  end

  @doc "Writes the home to `path`."
  def save!(%__MODULE__{} = home, path),
    do: StorefrontHost.Durable.write!(path, :erlang.term_to_binary(home))

  @doc "Reads a home saved by `save!/2`."
  @spec restore(Path.t()) :: {:ok, t()} | {:error, :none | :malformed}
  def restore(path) do
    # Safe decoding refuses atoms the VM does not know yet; a fresh process
    # learns a held membership's field names only once its module is loaded.
    Code.ensure_loaded!(Membership)

    with {:ok, bytes} <- File.read(path),
         %__MODULE__{} = home <- :erlang.binary_to_term(bytes, [:safe]) do
      # A home or peer saved before a field existed gets its default.
      home = struct(__MODULE__, Map.from_struct(home))

      peers =
        Map.new(home.peers, fn {a, p} ->
          {a, Map.merge(%{pinned_on: nil, retired: %{}, history: []}, p)}
        end)

      {:ok, %{home | peers: peers}}
    else
      {:error, :enoent} -> {:error, :none}
      _ -> {:error, :malformed}
    end
  rescue
    ArgumentError -> {:error, :malformed}
  end

  defp peer(home, actor) do
    case home.peers do
      %{^actor => peer} -> {:ok, peer}
      _ -> {:error, :not_followed}
    end
  end

  # K1: a feed is ingested only under the pinned key id.
  defp pinned_id(%{key: {id, _}, retired: retired, history: history}, doc) do
    cond do
      not is_map(doc) or doc["key_id"] == id -> :ok
      Map.has_key?(retired, doc["key_id"]) -> {:error, :retired}
      retired?(history, doc["key_id"], nil) -> {:error, :retired}
      true -> {:error, :rotated}
    end
  end

  defp served(keys, doc) when is_map(keys) do
    with %{"key_id" => id} when is_binary(id) <- doc,
         encoded when is_binary(encoded) <- keys[id],
         {:ok, <<_::256>> = key} <- Base.decode64(encoded) do
      {:ok, id, key}
    else
      _ -> {:error, :malformed}
    end
  end

  defp served(_, _), do: {:error, :malformed}

  defp retired?(history, id, fp) do
    Enum.any?(Enum.drop(history, -1), fn [_, past, digest] -> past == id or digest == fp end)
  end

  # K1: the pin never returns to a key it left, under any id.
  defp never_pinned(%{key: {pinned_id, pinned}, retired: retired} = peer, id, key) do
    left = Enum.map(retired, fn {_id, {k, _on}} -> k end)

    cond do
      key == pinned or id == pinned_id -> {:error, :rotated}
      key in left or Map.has_key?(retired, id) -> {:error, :retired}
      retired?(peer.history, id, Feed.fingerprint(key)) -> {:error, :retired}
      true -> :ok
    end
  end

  defp not_older(nil, _on), do: :ok

  defp not_older(pinned_on, on),
    do: if(Date.before?(on, pinned_on), do: {:error, :stale_cert}, else: :ok)

  defp vouched(home, actor, cert) do
    with {:ok, vouched} <- MemberCert.verify(cert, home.trust) do
      if vouched.actor == actor, do: {:ok, vouched}, else: {:error, :wrong_actor}
    end
  end

  defp current_date(v, today),
    do: if(Date.after?(v.issued_on, today), do: {:error, :future_cert}, else: :ok)

  defp matches_key(v, {id, key}) do
    cond do
      v.fingerprint != Feed.fingerprint(key) -> {:error, :fingerprint}
      v.history == [] -> :ok
      Enum.at(List.last(v.history), 1) == id -> :ok
      true -> {:error, :key_id}
    end
  end

  # A v1 pin anchors the first authenticated history at its exact id and
  # fingerprint. Pre-upgrade retired pins must occur before this anchor.
  defp continuity(%{history: []}, [], :renew), do: :ok
  defp continuity(_, [], _), do: {:error, :history_required}

  defp continuity(%{history: []} = peer, rows, mode) do
    {id, key} = peer.key
    fp = Feed.fingerprint(key)
    {past, rest} = Enum.split_while(rows, fn [_, k, f] -> k != id or f != fp end)
    known = Map.new(past, fn [_, k, f] -> {k, f} end)

    retained =
      Enum.all?(peer.retired, fn {k, {pub, _}} -> known[k] == Feed.fingerprint(pub) end)

    anchored = if mode == :renew, do: length(rest) == 1, else: length(rest) > 1
    if retained and anchored, do: :ok, else: {:error, :history}
  end

  defp continuity(peer, rows, :renew),
    do: if(peer.history == rows, do: :ok, else: {:error, :history})

  defp continuity(peer, rows, :move) do
    if length(rows) > length(peer.history) and List.starts_with?(rows, peer.history),
      do: :ok,
      else: {:error, :history}
  end

  defp carried(_home, _actor, peer, nil, _today), do: {:ok, peer}

  defp carried(home, actor, peer, cert, today) do
    with {:ok, v} <- vouched(home, actor, cert),
         :ok <- current_date(v, today),
         {:ok, renewed} <- renew(peer, v) do
      {:ok, %{renewed | member: later(peer.member, v.membership)}}
    end
  end

  defp renew(peer, nil), do: {:ok, peer}

  defp renew(peer, v) do
    with :ok <- matches_key(v, peer.key),
         :ok <- continuity(peer, v.history, :renew) do
      fresh = not_older(peer.pinned_on, v.issued_on) == :ok
      on = if fresh, do: v.issued_on, else: peer.pinned_on
      {:ok, %{peer | history: v.history, pinned_on: on}}
    end
  end

  defp later(nil, m), do: m
  defp later(held, m), do: if(Date.after?(m.paid_through, held.paid_through), do: m, else: held)

  defp member?(nil, _today), do: false
  defp member?(m, today), do: Membership.status(m, today) != :lapsed

  # V2, V3: listing at all needs membership; adding a release needs it active.
  defp may_list(member, shown, listings, today) do
    seen = MapSet.new(shown, & &1["release"])

    cond do
      not member?(member, today) -> {:error, :not_member}
      Membership.status(member, today) == :active -> :ok
      Enum.all?(listings, &(&1["release"] in seen)) -> :ok
      true -> {:error, :grace}
    end
  end

  # V4, R3: the sale's signed date, not today, must fall while the seller was
  # a member and before any revocation.
  defp sold_while_member(home, actor, member, doc, today) do
    {:ok, %{issued_on: on}} = Receipt.decode(doc)

    cond do
      not member?(member, on) or Date.after?(on, today) -> {:error, :not_member}
      unrevoked(home, actor, on) != :ok -> {:error, :revoked}
      true -> :ok
    end
  end

  # R2: whether a held revocation list revokes `actor` on `day`.
  defp unrevoked(home, actor, day) do
    if Revocations.revoked?(home.revocations.entries, actor, day),
      do: {:error, :revoked},
      else: :ok
  end

  defp listed_lock(peer, release) do
    case Enum.find(peer.listings, &(&1["release"] == release)) do
      nil -> {:error, :not_listed}
      l -> {:ok, l["lock"]}
    end
  end

  # A wrong lock is reported as such; the rest is the entitlement check's own verdict.
  defp verify(doc, holder, lock, keys) do
    case Receipt.verify(doc, holder, lock, keys) do
      :ok ->
        :ok

      {:error, _} = error ->
        if lock_of(doc) not in [nil, lock], do: {:error, :lock_mismatch}, else: error
    end
  end

  defp lock_of(doc) do
    case Receipt.decode(doc) do
      {:ok, e} -> e.lock
      _ -> nil
    end
  end
end
