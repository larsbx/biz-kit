defmodule StorefrontHost.Federation do
  @moduledoc """
  A buyer home's side of phase C4, kept in a directory so each command can
  run in its own process: `peers.state` holds `StorefrontHost.Peers`, and
  each bought entitlement is kept beside it under `entitlements/` with the
  seller's keys, for checking offline later.

  The only network calls are to URLs the home was told to follow: the
  peer's `/keys.json` (and `/member.json`) when following, its `/feed.json`
  when syncing, and its checkout when buying. Every answer is checked by
  `Peers` before it changes anything. Memberships are judged on the day the
  command runs.
  """

  alias StorefrontHost.Peers

  @state "peers.state"

  @doc "Creates an empty home in `dir` that buys as `holder` and trusts the vendor keys `trust`."
  def init(dir, holder, trust) do
    File.mkdir_p!(dir)

    case load(dir) do
      {:error, :no_home} -> save(dir, Peers.new(holder, trust))
      {:ok, _} -> {:error, :already_initialized}
      error -> error
    end
  end

  @doc "Provision an untrusted migrated home without reinitializing its purchases."
  def provision(dir, trust) when is_map(trust) and map_size(trust) > 0 do
    with {:ok, home} <- load(dir),
         true <- map_size(home.trust) == 0 || {:error, :already_trusted} do
      save(dir, %{home | trust: trust})
    end
  end

  @doc "F1: follows `actor` at `url`, pinning the key whose fingerprint was given out of band."
  def follow(dir, actor, url, fingerprint) do
    with {:ok, home} <- load(dir),
         {:ok, keys} <- get_json(url <> "/keys.json"),
         {:ok, home} <- Peers.follow(home, actor, url, keys, fingerprint),
         do: save(dir, home)
  end

  @doc "V1: follows `actor` at `url`, pinning the key its membership certificate vouches for."
  def follow(dir, actor, url) do
    with {:ok, home} <- load(dir),
         {:ok, keys} <- get_json(url <> "/keys.json"),
         {:ok, cert} <- get_json(url <> "/member.json"),
         {:ok, home} <- Peers.follow_member(home, actor, url, keys, cert, Date.utc_today()),
         do: save(dir, home)
  end

  @doc "F2, F3: fetches every followed peer's feed; returns each peer's verdict."
  def sync(dir) do
    {:ok, home} = load(dir)

    {home, verdicts} =
      Enum.map_reduce(Map.keys(home.peers) |> Enum.sort(), home, fn actor, home ->
        result =
          with {:ok, feed} <- get_json(Peers.url(home, actor) <> "/feed.json"),
               do: Peers.ingest(home, actor, feed, Date.utc_today())

        case result do
          {:ok, home} -> {{actor, :ok}, home}
          error -> {{actor, error}, home}
        end
      end)
      |> then(fn {verdicts, home} -> {home, verdicts} end)

    :ok = save(dir, home)
    verdicts
  end

  @doc "Every listing the home can see."
  def listings(dir), do: dir |> load!() |> Peers.listings(Date.utc_today())

  @doc "Everything the home has installed."
  def installed(dir), do: dir |> load!() |> Peers.installed()

  @doc "F5: unfollows `actor`, keeping what was bought from it."
  def unfollow(dir, actor), do: save(dir, Peers.unfollow(load!(dir), actor))

  @doc "F4: buys `release` from `actor` as this home's holder and installs it."
  def buy(dir, actor, release) do
    with {:ok, home} <- load(dir),
         url when is_binary(url) <- Peers.url(home, actor) || {:error, :not_followed},
         true <-
           Enum.any?(
             Peers.listings(home, Date.utc_today()),
             &(&1.actor == actor and &1.release == release)
           ) ||
             {:error, :not_listed},
         {:ok, doc} <- purchase(url, release, home.holder),
         {:ok, home} <- Peers.observe(home, actor, release, doc, Date.utc_today()),
         :ok <- save(dir, home) do
      finish(dir, home, {actor, doc["id"]})
    end
  end

  @doc "Complete any purchase interrupted between durable observation and installation."
  def recover(dir) do
    with {:ok, home} <- load(dir) do
      Enum.reduce_while(Enum.sort(Map.keys(home.purchases)), :ok, fn ref, :ok ->
        with {:ok, latest} <- load(dir), {:ok, _} <- finish(dir, latest, ref) do
          {:cont, :ok}
        else
          error -> {:halt, error}
        end
      end)
    end
  end

  defp finish(dir, home, ref) do
    with {:ok, home} <- Peers.install_recorded(home, ref) do
      %{entry: entry, doc: doc, key: key} = Map.fetch!(home.purchases, ref)
      keep(dir, entry.actor, entry.release, doc, key)
      :ok = save(dir, home)
      {:ok, entry}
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
    File.write!(Path.join(kept, "entitlement.json"), Jason.encode!(doc))
    File.write!(Path.join(kept, "keys.json"), Jason.encode!(%{id => Base.encode64(key)}))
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
