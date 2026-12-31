defmodule StorefrontHost.CLI do
  @moduledoc """
  The commands of a networked home, shared by the mix tasks
  (`mix storefront.home`, `.peer`, `.local`, `.verify`) and the `home`
  release, which runs them with `bin/home eval "StorefrontHost.CLI.main([...])"`:

      home ACTOR RELEASE [--dir DIR] [--port PORT] [--ip IP] [--url URL]
                         [--info FILE] [--lapsed | --no-member] [--standalone]
                         [--revocations FILE]
      peer init|follow|sync|list|buy|installed|unfollow|learn DIR ...
      vendor revoke OUT SEQ [ACTOR FROM]...
      local demo-files|install|suite|grant|read|relay|revoke|export DIR ...
      verify ENTITLEMENT.json KEYS.json --holder NAME --lock LOCK

  `home` serves one seller home (`StorefrontHost.Server`) until stopped.
  With `--dir` it is durable (gate N1): its key and sales are kept in DIR
  and a restart, even after `kill -9`, keeps them. Without it the home is
  in memory, as phase C4 started it. `--ip` is the address it listens on
  (127.0.0.1 by default); `--url` is the one it gives out, in `--info` and
  to buyers. `--info` writes the home's actor, URL, key fingerprint and
  OS process id as JSON. The home serves a demo membership certificate (`/member.json`) paid
  through a year from today; `--lapsed` makes it one that ran out, grace
  included, and `--no-member` serves none. `--standalone` lists the release
  as a standalone product as well as an extension. `--revocations` serves
  the vendor's revocation list in FILE at `/revocations.json`, read on each
  request. Payments use the test adapter only.

  `peer` is the buyer home kept in DIR (`StorefrontHost.Federation`), see
  `Mix.Tasks.Storefront.Peer`. `local` is one command on the home installed
  in DIR (phase C1, `StorefrontHost.Install`), see `Mix.Tasks.Storefront.Local`.
  `verify` checks a bought entitlement offline from the two files alone
  (`StorefrontHost.Verify`). `vendor revoke` writes to OUT a revocation list
  numbered SEQ revoking each ACTOR from the day FROM (YYYY-MM-DD), signed by
  the demo vendor key (`StorefrontHost.Revocations`); a real vendor signs
  with its own key, outside this repository (gate N4).

  Each command returns `{:ok, lines}` or `{:error, message}`; `main/1`
  prints the lines and, on a refusal, the message, exiting non-zero.
  """

  alias StorefrontHost.{Demo, Durable, Federation, Feed, Install, Server, Verify}

  @home [
    dir: :string,
    port: :integer,
    ip: :string,
    url: :string,
    info: :string,
    lapsed: :boolean,
    member: :boolean,
    standalone: :boolean,
    revocations: :string
  ]

  @doc "Runs `args` from the release: prints, and halts non-zero on a refusal."
  def main(args) do
    {:ok, _} = Application.ensure_all_started(:storefront_host)

    case run(args) do
      {:ok, lines} ->
        Enum.each(lines, &IO.puts/1)

      {:error, message} ->
        IO.puts(:stderr, message)
        System.halt(1)
    end
  end

  @doc "Runs one command."
  def run(["home" | args]), do: home(args)
  def run(["peer" | args]), do: peer(args)
  def run(["local" | args]), do: local(args)
  def run(["verify" | args]), do: verify(args)
  def run(["vendor", "revoke", out, seq | pairs]), do: revoke(out, seq, pairs)

  def run(_),
    do:
      {:error,
       "usage: home ACTOR RELEASE [OPTIONS] | peer|local COMMAND DIR ... | verify ... | vendor revoke ..."}

  defp local(["demo-files", dir]) do
    File.mkdir_p!(dir)
    Demo.install_files(dir)
    {:ok, ["ok"]}
  end

  defp local(args) do
    case Install.command(args) do
      {:ok, %{digest: digest}} ->
        {:ok, ["digest #{digest}"]}

      {:ok, value} ->
        {:ok, ["ok: #{inspect(value)}"]}

      {:error, :usage} ->
        {:error, "usage: local demo-files|install|suite|grant|read|relay|revoke|export DIR ..."}

      {:error, reason} ->
        {:error, "refused: #{inspect(reason)}"}
    end
  end

  defp revoke(out, seq, pairs) do
    with {n, ""} when n > 0 <- Integer.parse(seq),
         true <- rem(length(pairs), 2) == 0,
         {:ok, revoked} <- revoked(pairs) do
      Durable.write!(out, Jason.encode!(Demo.revocations(n, revoked)))
      {:ok, ["ok: revocation list #{n} with #{length(revoked)} entries"]}
    else
      _ -> {:error, "usage: vendor revoke OUT SEQ [ACTOR FROM]..."}
    end
  end

  defp revoked(pairs) do
    pairs
    |> Enum.chunk_every(2)
    |> Enum.reduce_while({:ok, []}, fn [actor, from], {:ok, acc} ->
      case Date.from_iso8601(from) do
        {:ok, day} -> {:cont, {:ok, acc ++ [{actor, day}]}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp verify(args) do
    with {opts, [entitlement, keys], []} <-
           OptionParser.parse(args, strict: [holder: :string, lock: :string]),
         {:ok, holder} <- Keyword.fetch(opts, :holder),
         {:ok, lock} <- Keyword.fetch(opts, :lock) do
      case Verify.verify(File.read!(entitlement), File.read!(keys), holder, lock) do
        :ok -> {:ok, ["ok: a genuine entitlement of #{holder} to #{lock}"]}
        {:error, reason} -> {:error, "not verified: #{inspect(reason)}"}
      end
    else
      _ -> {:error, "usage: verify ENTITLEMENT.json KEYS.json --holder NAME --lock LOCK"}
    end
  end

  defp home(args) do
    case OptionParser.parse(args, strict: @home) do
      {opts, [actor, release], []} ->
        serve(actor, release, opts)

      _ ->
        {:error,
         "usage: home ACTOR RELEASE [--dir DIR] [--port PORT] [--ip IP] [--url URL] " <>
           "[--info FILE] [--lapsed | --no-member] [--standalone]"}
    end
  end

  defp serve(actor, release, opts) do
    {:ok, ip} =
      opts |> Keyword.get(:ip, "127.0.0.1") |> String.to_charlist() |> :inet.parse_address()

    today = Date.utc_today()
    paid = if opts[:lapsed], do: Date.add(today, -30), else: Date.add(today, 365)

    {:ok, server} =
      Server.start_link(
        dir: opts[:dir],
        port: Keyword.get(opts, :port, 0),
        ip: ip,
        seller: actor,
        release: release,
        member: if(Keyword.get(opts, :member, true), do: &Demo.member(actor, &1, paid)),
        forms: if(opts[:standalone], do: ["extension", "standalone"], else: ["extension"]),
        revocations: opts[:revocations]
      )

    port = Server.port(server)
    url = opts[:url] || "http://#{:inet.ntoa(ip)}:#{port}"
    fingerprint = Feed.fingerprint(Server.public(server))
    info = %{"actor" => actor, "url" => url, "fingerprint" => fingerprint, "pid" => System.pid()}

    if path = opts[:info], do: Durable.write!(path, Jason.encode!(info))
    IO.puts("home #{actor} at #{url}, key #{fingerprint}")
    Process.sleep(:infinity)
  end

  defp peer(args) do
    args |> command() |> report()
  rescue
    e in [File.Error, Jason.DecodeError, ArgumentError] -> {:error, Exception.message(e)}
  end

  defp command(["init", dir, holder]), do: Federation.init(dir, holder, Demo.trust())

  defp command(["init", dir, holder, trust]),
    do: Federation.init(dir, holder, trust |> File.read!() |> Jason.decode!() |> decode_keys())

  defp command(["follow", dir, actor, url]), do: Federation.follow(dir, actor, url)
  defp command(["follow", dir, actor, url, fp]), do: Federation.follow(dir, actor, url, fp)
  defp command(["unfollow", dir, actor]), do: Federation.unfollow(dir, actor)
  defp command(["buy", dir, actor, release]), do: Federation.buy(dir, actor, release)
  defp command(["learn", dir, path]), do: Federation.learn(dir, path)

  defp command(["sync", dir]) do
    verdicts = Federation.sync(dir)
    lines = Enum.map(verdicts, fn {actor, v} -> "sync #{actor}: #{inspect(v)}" end)

    if Enum.all?(verdicts, &match?({_, :ok}, &1)),
      do: {:lines, lines},
      else: {:refused, lines, :sync}
  end

  defp command(["list", dir]),
    do:
      {:lines,
       Enum.map(
         Federation.listings(dir),
         &"#{&1.actor} #{&1.release} #{&1.lock} #{&1.total} #{&1.currency}"
       )}

  defp command(["installed", dir]),
    do: {:lines, Enum.map(Federation.installed(dir), &"#{&1.actor} #{&1.release} #{&1.lock}")}

  defp command(_), do: :usage

  defp decode_keys(keys), do: Map.new(keys, fn {id, key} -> {id, Base.decode64!(key)} end)

  defp report(:ok), do: {:ok, ["ok"]}
  defp report({:ok, entry}), do: {:ok, ["ok: installed #{entry.release} #{entry.lock}"]}
  defp report({:lines, lines}), do: {:ok, lines}

  defp report({:refused, lines, reason}),
    do: {:error, Enum.join(lines ++ ["refused: #{inspect(reason)}"], "\n")}

  defp report({:error, reason}), do: {:error, "refused: #{inspect(reason)}"}

  defp report(:usage),
    do: {:error, "usage: peer init|follow|sync|list|buy|installed|unfollow|learn DIR ..."}
end
