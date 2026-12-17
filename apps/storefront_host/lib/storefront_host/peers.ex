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
    F5 nothing removes an install: unfollowing drops the peer's listings
       and key, never what was bought.

  Every refusal leaves the state unchanged.
  """

  alias StorefrontCore.Receipt
  alias StorefrontHost.Feed

  defstruct holder: nil, peers: %{}, installed: []

  @type t :: %__MODULE__{}

  @doc "An empty home that buys as `holder`."
  def new(holder) when is_binary(holder), do: %__MODULE__{holder: holder}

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
      nil -> {:error, :fingerprint}
      key -> {:ok, put_in(home.peers[actor], %{url: url, key: key, seq: 0, listings: []})}
    end
  end

  @doc "The key pinned for `actor`, or nil."
  def pinned(%__MODULE__{peers: peers}, actor), do: get_in(peers, [actor, :key])

  @doc "The URL `actor` was followed at, or nil."
  def url(%__MODULE__{peers: peers}, actor), do: get_in(peers, [actor, :url])

  @doc "F2, F3: accepts `actor`'s feed `doc`."
  @spec ingest(t(), String.t(), term()) ::
          {:ok, t()} | {:error, :not_followed | :malformed | :tampered | :wrong_actor | :stale}
  def ingest(%__MODULE__{} = home, actor, doc) do
    with {:ok, peer} <- peer(home, actor),
         {id, key} = peer.key,
         :ok <- Feed.verify(doc, %{id => key}),
         :ok <- if(doc["actor"] == actor, do: :ok, else: {:error, :wrong_actor}),
         :ok <- if(doc["seq"] > peer.seq, do: :ok, else: {:error, :stale}) do
      {:ok, put_in(home.peers[actor], %{peer | seq: doc["seq"], listings: doc["listings"]})}
    end
  end

  @doc "Every listing of every followed peer's last accepted feed."
  def listings(%__MODULE__{peers: peers}) do
    for {actor, p} <- Enum.sort(peers), l <- p.listings do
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

  @doc "F4: installs `release` bought from `actor` with the entitlement `doc`."
  @spec accept(t(), String.t(), String.t(), term()) ::
          {:ok, t()} | {:error, :not_followed | :not_listed | :lock_mismatch | atom()}
  def accept(%__MODULE__{} = home, actor, release, doc) do
    with {:ok, peer} <- peer(home, actor),
         {:ok, lock} <- listed_lock(peer, release),
         {id, key} = peer.key,
         :ok <- verify(doc, home.holder, lock, %{id => key}) do
      entry = %{actor: actor, release: release, lock: lock}
      {:ok, %{home | installed: Enum.uniq(home.installed ++ [entry])}}
    end
  end

  @doc "Everything installed, oldest first."
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "F5: forgets `actor`'s key and listings; keeps what was bought from it."
  def unfollow(%__MODULE__{} = home, actor), do: %{home | peers: Map.delete(home.peers, actor)}

  @doc "Writes the home to `path`."
  def save!(%__MODULE__{} = home, path), do: File.write!(path, :erlang.term_to_binary(home))

  @doc "Reads a home saved by `save!/2`."
  @spec restore(Path.t()) :: {:ok, t()} | {:error, :none | :malformed}
  def restore(path) do
    with {:ok, bytes} <- File.read(path),
         %__MODULE__{} = home <- :erlang.binary_to_term(bytes, [:safe]) do
      {:ok, home}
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
