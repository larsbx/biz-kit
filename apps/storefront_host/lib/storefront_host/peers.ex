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
    F4 `accept/5` installs a release only from an entitlement made out to
       this home, signed under the pinned key, whose lock is the lock the
       accepted feed listed.
    F5 nothing removes an install: unfollowing drops the peer's listings
       and key, never what was bought.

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

  Every refusal leaves the state unchanged.
  """

  alias MembershipCore.Membership
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Feed, MemberCert}

  defstruct holder: nil, trust: %{}, peers: %{}, installed: [], purchases: %{}

  @type t :: %__MODULE__{}

  @doc "An empty home that buys as `holder` and trusts the vendor keys `trust` (`trust.json`)."
  def new(holder, trust \\ %{}) when is_binary(holder) and is_map(trust),
    do: %__MODULE__{holder: holder, trust: trust}

  @doc "F1: follows `actor` at `url`, pinning the key in `keys` (`/keys.json`) with `fingerprint`."
  @spec follow(t(), String.t(), String.t(), map(), String.t()) ::
          {:ok, t()} | {:error, :fingerprint}
  def follow(%__MODULE__{} = home, actor, url, keys, fingerprint) do
    pinned =
      Enum.find_value(keys, fn {id, encoded} ->
        with true <- is_binary(encoded),
             {:ok, key} <- Base.decode64(encoded),
             true <- Feed.fingerprint(key) == fingerprint,
             do: {id, key},
             else: (_ -> nil)
      end)

    case pinned do
      nil ->
        {:error, :fingerprint}

      key ->
        {:ok, put_in(home.peers[actor], %{url: url, key: key, seq: 0, listings: [], member: nil})}
    end
  end

  @doc "V1: follows `actor` at `url`, pinning the key the certificate `cert` vouches for."
  @spec follow_member(t(), String.t(), String.t(), map(), term(), Date.t()) ::
          {:ok, t()}
          | {:error, :malformed | :forged | :tampered | :wrong_actor | :lapsed | :fingerprint}
  def follow_member(%__MODULE__{} = home, actor, url, keys, cert, today) do
    with {:ok, vouched} <- vouched(home, actor, cert),
         :ok <- if(member?(vouched.membership, today), do: :ok, else: {:error, :lapsed}),
         {:ok, home} <- follow(home, actor, url, keys, vouched.fingerprint) do
      {:ok, put_in(home.peers[actor].member, vouched.membership)}
    end
  end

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
             | :grace}
  def ingest(%__MODULE__{} = home, actor, doc, today) do
    with {:ok, peer} <- peer(home, actor),
         {id, key} = peer.key,
         :ok <- Feed.verify(doc, %{id => key}),
         :ok <- if(doc["actor"] == actor, do: :ok, else: {:error, :wrong_actor}),
         :ok <- if(doc["seq"] > peer.seq, do: :ok, else: {:error, :stale}),
         {:ok, member} <- carried(home, actor, peer, doc["member"]),
         :ok <- may_list(member, peer.listings, doc["listings"], today) do
      {:ok,
       put_in(home.peers[actor], %{
         peer
         | seq: doc["seq"],
           listings: doc["listings"],
           member: member
       })}
    end
  end

  @doc "V2: every listing of every peer that is a member on `today`, from its last accepted feed."
  def listings(%__MODULE__{peers: peers}, today) do
    for {actor, p} <- Enum.sort(peers), member?(p.member, today), l <- p.listings do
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

  @doc """
  Record an entitlement on the buyer's trusted observation day, before
  installation. A seller's date alone cannot authorize a new observation
  after lapse. The buyer retains the exact signed receipt and original key.
  """
  def observe(home, actor, release, doc, today) do
    with {:ok, peer} <- peer(home, actor),
         true <- member?(peer.member, today) || {:error, :not_member},
         {:ok, entry} <- checked(home, actor, release, doc, today) do
      ref = {actor, doc["id"]}
      purchase = %{entry: entry, doc: doc, key: peer.key, observed_on: today}

      case Map.fetch(home.purchases, ref) do
        :error -> {:ok, put_in(home.purchases[ref], purchase)}
        {:ok, %{doc: ^doc, entry: ^entry}} -> {:ok, home}
        _ -> {:error, :conflicting_purchase}
      end
    end
  end

  @doc "Reinstall an observed purchase offline, including after unfollow or lapse."
  def install_recorded(home, {actor, order} = ref) do
    with {:ok,
          %{
            entry: %{actor: ^actor, release: release, lock: lock} = entry,
            doc: doc,
            key: {id, key},
            observed_on: on
          }} <- Map.fetch(home.purchases, ref),
         :ok <- verify(doc, home.holder, lock, %{id => key}),
         {:ok, %{seller: ^actor, release: ^release, id: ^order, issued_on: issued}} <-
           Receipt.decode(doc),
         false <- Date.after?(issued, on) do
      install(home, entry)
    else
      _ -> {:error, :invalid_purchase}
    end
  end

  @doc """
  V4 compatibility for previously bought, unobserved entitlements. This
  cannot distinguish a backdate from delayed delivery. Live purchases use
  observe/5 and install_recorded/2 instead.
  """
  def accept(home, actor, release, doc, today) do
    with {:ok, entry} <- checked(home, actor, release, doc, today), do: install(home, entry)
  end

  defp install(home, entry), do: {:ok, %{home | installed: Enum.uniq(home.installed ++ [entry])}}

  defp checked(home, actor, release, doc, today) do
    with {:ok, peer} <- peer(home, actor),
         {:ok, lock} <- listed_lock(peer, release),
         {id, key} = peer.key,
         :ok <- verify(doc, home.holder, lock, %{id => key}),
         true <-
           (doc["seller"] == actor and doc["release"] == release) || {:error, :wrong_subject},
         :ok <- sold_while_member(peer.member, doc, today) do
      {:ok, %{actor: actor, release: release, lock: lock}}
    end
  end

  @doc "Everything installed, oldest first."
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "F5: forgets `actor`'s key and listings; keeps what was bought from it."
  def unfollow(%__MODULE__{} = home, actor), do: %{home | peers: Map.delete(home.peers, actor)}

  @doc "Writes the home to `path`."
  def save!(%__MODULE__{} = home, path),
    do: StorefrontHost.Durable.write_state!(path, :erlang.term_to_binary(home))

  @doc "Reads a home saved by `save!/2`."
  @spec restore(Path.t()) :: {:ok, t()} | {:error, :none | :malformed}
  def restore(path) do
    # Safe decoding refuses atoms the VM does not know yet; a fresh process
    # learns a held membership's field names only once its module is loaded.
    Enum.each([Membership, Date, Calendar.ISO], &Code.ensure_loaded!/1)

    with {:ok, bytes} <- File.read(path),
         %{__struct__: __MODULE__, holder: holder, peers: peers, installed: installed} = home
         when is_binary(holder) and is_map(peers) and is_list(installed) <-
           :erlang.binary_to_term(bytes, [:safe]),
         true <- Enum.all?(peers, &valid_peer?(&1, Map.has_key?(home, :cooperative))),
         purchases when is_map(purchases) <- Map.get(home, :purchases, %{}) do
      # D3 retains the existing vendor authority. Never reinterpret a
      # cooperative key or its cached assertions as vendor authority.
      cond do
        Map.has_key?(home, :cooperative) ->
          cleared = Map.new(peers, fn {actor, peer} -> {actor, %{peer | member: nil}} end)

          {:ok,
           %__MODULE__{holder: holder, installed: installed, peers: cleared, purchases: purchases}}

        is_map(Map.get(home, :trust)) ->
          {:ok, Map.put(home, :purchases, purchases)}

        true ->
          {:error, :malformed}
      end
    else
      {:error, :enoent} -> {:error, :none}
      _ -> {:error, :malformed}
    end
  rescue
    ArgumentError -> {:error, :malformed}
  end

  defp valid_peer?(
         {actor, %{url: url, key: {id, key}, seq: seq, listings: listings, member: m}},
         clear?
       )
       when is_binary(actor) and is_binary(url) and is_binary(id) and is_binary(key) and
              is_integer(seq) and seq >= 0 and is_list(listings) do
    case if(clear?, do: nil, else: m) do
      nil ->
        true

      %Membership{home: ^actor, paid_through: %Date{} = paid, grace_days: grace} ->
        Membership.fits?(paid, grace)

      _ ->
        false
    end
  end

  defp valid_peer?(_, _), do: false

  defp peer(home, actor) do
    case home.peers do
      %{^actor => peer} -> {:ok, peer}
      _ -> {:error, :not_followed}
    end
  end

  defp vouched(home, actor, cert) do
    with {:ok, vouched} <- MemberCert.verify(cert, home.trust) do
      if vouched.actor == actor, do: {:ok, vouched}, else: {:error, :wrong_actor}
    end
  end

  # V5: the membership held after a feed carrying `cert`, which must vouch for the pinned key.
  defp carried(_home, _actor, peer, nil), do: {:ok, peer.member}

  defp carried(home, actor, peer, cert) do
    {_id, key} = peer.key

    with {:ok, vouched} <- vouched(home, actor, cert),
         :ok <-
           if(vouched.fingerprint == Feed.fingerprint(key), do: :ok, else: {:error, :fingerprint}) do
      {:ok, later(peer.member, vouched.membership)}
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

  # V4: the sale's signed date, not today, must fall while the seller was a member.
  defp sold_while_member(member, doc, today) do
    {:ok, %{issued_on: on}} = Receipt.decode(doc)
    if member?(member, on) and not Date.after?(on, today), do: :ok, else: {:error, :not_member}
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
