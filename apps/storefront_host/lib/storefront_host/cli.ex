defmodule StorefrontHost.CLI do
  @moduledoc """
  The commands of a networked home, shared by the mix tasks
  (`mix storefront.home`, `.peer`, `.local`, `.verify`) and the `home`
  release, which runs them with `bin/home eval "StorefrontHost.CLI.main([...])"`:

      home ACTOR RELEASE [--dir DIR] [--port PORT] [--ip IP] [--url URL]
                         [--info FILE] [--lapsed | --no-member | --member-cert FILE]
                         [--trust FILE] [--standalone] [--revocations FILE]
      rotate DIR
      peer init|follow|sync|list|buy|installed|unfollow|learn|trust DIR ...
      vendor keygen DIR KEY_ID
      vendor certify KEY ACTOR FINGERPRINT PAID_THROUGH OUT [--grace DAYS]
                     [--seller-key-id ID --epoch N]
      vendor revoke [--key KEY] OUT SEQ [ACTOR FROM]...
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
  included, and `--no-member` serves none; `--member-cert` serves the
  certificate in FILE instead, one a vendor signed with its own key, and
  `--trust` is the vendor trust (`trust.json`) the home checks it against
  before building a standalone package. `--standalone` lists the release
  as a standalone product as well as an extension. `--revocations` serves
  the vendor's revocation list in FILE at `/revocations.json`, read on each
  request. Payments use the test adapter only.

  `peer` is the buyer home kept in DIR (`StorefrontHost.Federation`), see
  `Mix.Tasks.Storefront.Peer`. `local` is one command on the home installed
  in DIR (phase C1, `StorefrontHost.Install`), see `Mix.Tasks.Storefront.Local`.
  `verify` checks a bought entitlement offline from the two files alone
  (`StorefrontHost.Verify`).

  Keys (gate N4, docs/n4-key-custody.md): `rotate` replaces the signing key
  of the stopped home in DIR, keeping the old public key served
  (`StorefrontHost.Durable.rotate!/1`). `vendor keygen` makes the vendor
  key KEY_ID in DIR, outside this repository, and adds it to DIR's
  `trust.json` (`StorefrontHost.Vendor`); `vendor certify` signs with KEY a
  membership certificate for ACTOR's key FINGERPRINT paid through
  PAID_THROUGH, 14 days of grace by default; `vendor revoke` writes to OUT a
  revocation list numbered SEQ revoking each ACTOR from the day FROM
  (YYYY-MM-DD), signed with KEY or, without it, the public demo vendor key.
  `peer trust DIR TRUST` replaces the vendor keys a buyer home trusts.

  Each command returns `{:ok, lines}` or `{:error, message}`; `main/1`
  prints the lines and, on a refusal, the message, exiting non-zero.
  """

  alias StorefrontHost.{Demo, Durable, Federation, Feed, Install, Server, Vendor, Verify}

  @home [
    dir: :string,
    port: :integer,
    ip: :string,
    url: :string,
    info: :string,
    lapsed: :boolean,
    member: :boolean,
    member_cert: :string,
    trust: :string,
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
  def run(["rotate", dir]), do: rotate(dir)
  def run(["vendor", "keygen", dir, key_id]), do: keygen(dir, key_id)
  def run(["vendor", "certify" | args]), do: certify(args)
  def run(["vendor", "revoke", "--key", key, out, seq | pairs]), do: revoke(key, out, seq, pairs)
  def run(["vendor", "revoke", out, seq | pairs]), do: revoke(nil, out, seq, pairs)

  def run(_),
    do:
      {:error,
       "usage: home ACTOR RELEASE [OPTIONS] | rotate DIR | peer|local COMMAND DIR ... | " <>
         "verify ... | vendor keygen|certify|revoke ..."}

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

  defp rotate(dir) do
    case Durable.rotate!(dir) do
      {:ok, pair} -> {:ok, ["ok: key #{pair.id} fingerprint #{Feed.fingerprint(pair.public)}"]}
      {:error, reason} -> {:error, "refused: #{inspect(reason)}"}
    end
  end

  defp keygen(dir, key_id) do
    case Vendor.keygen(dir, key_id) do
      {:ok, %{key: key, trust: trust}} ->
        {:ok, ["ok: vendor key #{key_id} in #{key}, trust #{trust}"]}

      {:error, reason} ->
        {:error, "refused: #{inspect(reason)}"}
    end
  end

  defp certificate(key, actor, fp, paid, grace, opts) do
    today = Date.utc_today()

    case {opts[:seller_key_id], opts[:epoch]} do
      {nil, nil} ->
        with {:ok, vendor} <- Vendor.load(key),
             do: {:ok, Vendor.certify(vendor, actor, fp, paid, grace, today)}

      {id, n} when is_binary(id) and is_integer(n) and n > 0 ->
        Vendor.certify_epoch(key, actor, id, fp, n, paid, grace, today)

      _ ->
        {:error, :epoch}
    end
  end

  defp certify(args) do
    with {opts, [key, actor, fp, paid, out], []} <-
           OptionParser.parse(args,
             strict: [grace: :integer, seller_key_id: :string, epoch: :integer]
           ),
         {:ok, paid} <- Date.from_iso8601(paid),
         grace when grace >= 0 <- Keyword.get(opts, :grace, 14) do
      with {:ok, cert} <- certificate(key, actor, fp, paid, grace, opts) do
        Durable.write!(out, Jason.encode!(cert))
        {:ok, ["ok: certificate for #{actor} key #{fp} paid through #{paid}"]}
      else
        {:error, reason} -> {:error, "refused: #{inspect(reason)}"}
      end
    else
      _ ->
        {:error, "usage: vendor certify KEY ACTOR FINGERPRINT PAID_THROUGH OUT [--grace DAYS]"}
    end
  end

  defp revoke(key, out, seq, pairs) do
    with {n, ""} when n > 0 <- Integer.parse(seq),
         true <- rem(length(pairs), 2) == 0,
         {:ok, revoked} <- revoked(pairs) do
      with {:ok, doc} <- revocation_list(key, n, revoked) do
        Durable.write!(out, Jason.encode!(doc))
        {:ok, ["ok: revocation list #{n} with #{length(revoked)} entries"]}
      else
        {:error, reason} -> {:error, "refused: #{inspect(reason)}"}
      end
    else
      _ -> {:error, "usage: vendor revoke [--key KEY] OUT SEQ [ACTOR FROM]..."}
    end
  end

  defp revocation_list(nil, n, revoked), do: {:ok, Demo.revocations(n, revoked)}

  defp revocation_list(key, n, revoked) do
    with {:ok, vendor} <- Vendor.load(key),
         do: {:ok, Vendor.revoke(vendor, n, revoked, Date.utc_today())}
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
           "[--info FILE] [--lapsed | --no-member | --member-cert FILE] [--trust FILE] " <>
           "[--standalone] [--revocations FILE]"}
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
        member: member(actor, paid, opts),
        trust: if(opts[:trust], do: trust!(opts[:trust]), else: Demo.trust()),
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

  defp member(actor, paid, opts) do
    cond do
      file = opts[:member_cert] -> file |> File.read!() |> Jason.decode!()
      Keyword.get(opts, :member, true) -> &Demo.member(actor, &1, paid)
      true -> nil
    end
  end

  defp trust!(path) do
    {:ok, trust} = Vendor.trust(path)
    trust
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

  defp command(["trust", dir, path]) do
    with {:ok, trust} <- Vendor.trust(path), do: Federation.trust(dir, trust)
  end

  defp command(["sync", dir]) do
    case Federation.sync(dir) do
      {:error, _} = error -> error
      verdicts -> sync_report(verdicts)
    end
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

  defp sync_report(verdicts) do
    lines = Enum.map(verdicts, fn {actor, v} -> "sync #{actor}: #{inspect(v)}" end)

    if Enum.all?(verdicts, &match?({_, :ok}, &1)),
      do: {:lines, lines},
      else: {:refused, lines, :sync}
  end

  defp decode_keys(keys), do: Map.new(keys, fn {id, key} -> {id, Base.decode64!(key)} end)

  defp report(:ok), do: {:ok, ["ok"]}
  defp report({:ok, entry}), do: {:ok, ["ok: installed #{entry.release} #{entry.lock}"]}
  defp report({:lines, lines}), do: {:ok, lines}

  defp report({:refused, lines, reason}),
    do: {:error, Enum.join(lines ++ ["refused: #{inspect(reason)}"], "\n")}

  defp report({:error, reason}), do: {:error, "refused: #{inspect(reason)}"}

  defp report(:usage),
    do: {:error, "usage: peer init|follow|sync|list|buy|installed|unfollow|learn|trust DIR ..."}
end
