defmodule StorefrontHost.Federation do
  @moduledoc """
  A buyer home's side of phase C4, kept in a directory so each command can
  run in its own process: `peers.state` holds `StorefrontHost.Peers`, and
  each bought entitlement is kept beside it under `entitlements/` with the
  seller's keys, for checking offline later.

  The only network calls are to URLs the home was told to follow: the
  peer's `/keys.json` (and `/member.json`) when following, its
  `/revocations.json` and `/feed.json` when syncing (and `/keys.json`
  again when the seller has replaced its key, K1), and its checkout when
  buying. Every answer is checked by
  `Peers` before it changes anything. Memberships are judged on the day the
  command runs.
  """

  alias StorefrontHost.{Durable, Peers}

  @state "peers.state"

  @doc "Creates an empty home in `dir` that buys as `holder` and trusts the vendor keys `trust`."
  def init(dir, holder, trust) do
    File.mkdir_p!(dir)

    exclusive(dir, fn ->
      case load(dir) do
        {:error, :no_home} -> save(dir, Peers.new(holder, trust))
        {:ok, _} -> {:error, :exists}
        error -> error
      end
    end)
  end

  @doc "F1: follows `actor` at `url`, pinning the key whose fingerprint was given out of band."
  def follow(dir, actor, url, fingerprint),
    do: exclusive(dir, fn -> do_follow(dir, actor, url, fingerprint) end)

  defp do_follow(dir, actor, url, fingerprint) do
    with {:ok, home} <- load(dir),
         {:ok, keys} <- get_json(url <> "/keys.json"),
         {:ok, home} <- Peers.follow(home, actor, url, keys, fingerprint),
         do: save(dir, home)
  end

  @doc "V1: follows `actor` at `url`, pinning the key its membership certificate vouches for."
  def follow(dir, actor, url), do: exclusive(dir, fn -> do_follow(dir, actor, url) end)

  defp do_follow(dir, actor, url) do
    with {:ok, home} <- load(dir),
         {:ok, keys} <- get_json(url <> "/keys.json"),
         {:ok, cert} <- get_json(url <> "/member.json"),
         {:ok, home} <- Peers.follow_member(home, actor, url, keys, cert, Date.utc_today()),
         do: save(dir, home)
  end

  @doc """
  R1, F2, F3: learns the newest revocation list any followed peer carries,
  then fetches every followed peer's feed; returns each peer's verdict on
  its feed. A list is the vendor's, whoever carries it, so it is learned
  before any feed is judged.
  """
  def sync(dir), do: exclusive(dir, fn -> do_sync(dir) end)

  defp do_sync(dir) do
    {:ok, home} = load(dir)

    home =
      home.peers
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce(home, fn actor, home ->
        with {:ok, list} <- get_json(Peers.url(home, actor) <> "/revocations.json"),
             {:ok, home} <- Peers.learn(home, list),
             do: home,
             else: (_ -> home)
      end)

    {home, verdicts} =
      Enum.map_reduce(Map.keys(home.peers) |> Enum.sort(), home, fn actor, home ->
        result =
          with {:ok, feed} <- get_json(Peers.url(home, actor) <> "/feed.json"),
               do: ingest(home, actor, feed)

        case result do
          {:ok, home} -> {{actor, :ok}, home}
          error -> {{actor, error}, home}
        end
      end)
      |> then(fn {verdicts, home} -> {home, verdicts} end)

    :ok = save(dir, home)
    verdicts
  end

  # F2-F3, and K1 when the seller has replaced its key: the feed is then
  # checked under the key the seller serves for it and the vendor
  # certificate it carries.
  defp ingest(home, actor, feed) do
    case Peers.ingest(home, actor, feed, Date.utc_today()) do
      {:error, :rotated} ->
        with {:ok, keys} <- get_json(Peers.url(home, actor) <> "/keys.json"),
             do: Peers.rotate(home, actor, keys, feed, Date.utc_today())

      result ->
        result
    end
  end

  @doc "Replaces the vendor keys the home trusts (gate N4, `Peers.trust/2`)."
  def trust(dir, trust), do: exclusive(dir, fn -> do_trust(dir, trust) end)

  defp do_trust(dir, trust) do
    with {:ok, home} <- load(dir), do: save(dir, Peers.trust(home, trust))
  end

  @doc "R1: holds the vendor's revocation list in the file `path`, handed over by hand."
  def learn(dir, path), do: exclusive(dir, fn -> do_learn(dir, path) end)

  defp do_learn(dir, path) do
    with {:ok, home} <- load(dir),
         {:ok, list} <- Jason.decode(File.read!(path)),
         {:ok, home} <- Peers.learn(home, list),
         do: save(dir, home)
  end

  @doc "Every listing the home can see."
  def listings(dir), do: dir |> load!() |> Peers.listings(Date.utc_today())

  @doc "Everything the home has installed."
  def installed(dir), do: dir |> load!() |> Peers.installed()

  @doc "F5: unfollows `actor`, keeping what was bought from it."
  def unfollow(dir, actor),
    do: exclusive(dir, fn -> save(dir, Peers.unfollow(load!(dir), actor)) end)

  @doc "F4: buys `release` from `actor` as this home's holder and installs it."
  def buy(dir, actor, release), do: exclusive(dir, fn -> do_buy(dir, actor, release) end)

  defp do_buy(dir, actor, release) do
    with {:ok, home} <- load(dir),
         url when is_binary(url) <- Peers.url(home, actor) || {:error, :not_followed},
         true <-
           Enum.any?(
             Peers.listings(home, Date.utc_today()),
             &(&1.actor == actor and &1.release == release)
           ) ||
             {:error, :not_listed},
         {:ok, doc} <- purchase(url, release, home.holder),
         {:ok, home} <- accept(dir, home, actor, release, doc) do
      :ok = save(dir, home)
      keep(dir, actor, release, doc, Peers.purchase_key(home, actor, release, doc))
      {:ok, %{actor: actor, release: release, lock: doc["lock"]}}
    end
  end

  # F4, K2; a sale under a key the seller replaced since the last sync
  # follows the key (K1) first.
  # Commit a verified rotation even when the subsequent receipt fails.
  # Refusing a purchase must never undo a newly observed checkpoint.
  defp accept(dir, home, actor, release, doc) do
    case Peers.accept(home, actor, release, doc, Date.utc_today()) do
      {:error, :rotated} ->
        with {:ok, feed} <- get_json(Peers.url(home, actor) <> "/feed.json"),
             {:ok, home} <- ingest(home, actor, feed),
             :ok <- save(dir, home),
             do: Peers.accept(home, actor, release, doc, Date.utc_today())

      result ->
        result
    end
  end

  defp purchase(url, release, holder) do
    with {:ok, 200, order} <- post(url <> "/checkout", release: release, holder: holder),
         [_, id, token] <-
           Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order) || {:error, :checkout},
         {:ok, 200, body} <-
           post(url <> "/orders/#{URI.encode_www_form(id)}/entitlement", token: token),
         {:ok, %{} = doc} <- Jason.decode(body) do
      {:ok, doc}
    else
      {:ok, _status, _} -> {:error, :checkout}
      {:error, _} = error -> error
      _ -> {:error, :checkout}
    end
  end

  defp keep(dir, actor, release, doc, {id, key}) do
    name = :sha256 |> :crypto.hash(actor) |> Base.encode16(case: :lower) |> binary_part(0, 16)
    kept = Path.join([dir, "entitlements", "#{name}-#{release}"])
    File.mkdir_p!(kept)
    receipt = Path.join(kept, "entitlement.json")
    keys = Path.join(kept, "keys.json")

    # Preserve even a pre-upgrade pair before replacing the latest export.
    if File.exists?(receipt) and File.exists?(keys) do
      archive(kept, File.read!(receipt), File.read!(keys))
    end

    bytes = Jason.encode!(doc)
    public = Jason.encode!(%{id => Base.encode64(key)})
    archive(kept, bytes, public)
    Durable.write!(receipt, bytes)
    Durable.write!(keys, public)
  end

  defp archive(kept, receipt, keys) do
    digest = :sha256 |> :crypto.hash([receipt, 0, keys]) |> Base.encode16(case: :lower)
    dir = Path.join([kept, "history", digest])
    File.mkdir_p!(dir)
    Durable.write!(Path.join(dir, "entitlement.json"), receipt)
    Durable.write!(Path.join(dir, "keys.json"), keys)
  end

  # Atomic replacement alone cannot prevent two processes from committing
  # out of order. Fail closed on contention or a lock left by a killed VM.
  defp exclusive(dir, run) do
    lock = Path.join(dir, "peers.lock")

    case File.mkdir(lock) do
      :ok ->
        try do
          run.()
        after
          File.rmdir!(lock)
        end

      {:error, :eexist} ->
        {:error, :busy}

      {:error, :enoent} ->
        {:error, :no_home}

      error ->
        error
    end
  end

  defp load(dir) do
    case Peers.restore(Path.join(dir, @state)) do
      {:ok, home} -> {:ok, home}
      {:error, :none} -> {:error, :no_home}
      error -> error
    end
  end

  defp load!(dir) do
    {:ok, home} = load(dir)
    home
  end

  defp save(dir, home), do: Peers.save!(home, Path.join(dir, @state))

  defp get_json(url) do
    case request(:get, {String.to_charlist(url), []}) do
      {:ok, 200, body} ->
        case Jason.decode(body) do
          {:ok, %{} = doc} -> {:ok, doc}
          _ -> {:error, :malformed}
        end

      {:ok, status, _} ->
        {:error, {:http, status}}

      error ->
        error
    end
  end

  defp post(url, form) do
    body = URI.encode_query(form)
    request(:post, {String.to_charlist(url), [], ~c"application/x-www-form-urlencoded", body})
  end

  defp request(method, req) do
    case :httpc.request(method, req, [timeout: 10_000, connect_timeout: 5_000],
           body_format: :binary
         ) do
      {:ok, {{_, status, _}, _headers, body}} -> {:ok, status, body}
      {:error, _} -> {:error, :unreachable}
    end
  end
end
