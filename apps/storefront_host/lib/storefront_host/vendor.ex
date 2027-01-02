defmodule StorefrontHost.Vendor do
  @moduledoc """
  The vendor's key custody (gate N4, docs/n4-key-custody.md). Biz-kit, as
  vendor, signs membership certificates (`StorefrontHost.MemberCert`) and
  revocation lists (`StorefrontHost.Revocations`) with a key it generates
  outside this repository and never sends anywhere:

    `KEY_ID.key`  the private key's 32-byte seed, mode 0600, written once
    `trust.json`  every vendor public key by key id, the file a buyer
                  bootstraps its trust from (`peer init DIR HOLDER TRUST`)

  Rotating the vendor key is a new key id: `keygen/2` adds it to
  `trust.json` beside the old one, buyers take the new file
  (`StorefrontHost.Peers.trust/2`), and the old key signs nothing more.
  Withdrawing a key is a `trust.json` without it: what it vouched for stops
  counting at once (`Peers.trust/2`).

  The demo vendor (`StorefrontHost.Demo.vendor/0`) is a public key from a
  fixed seed, for tests and the virtual network only.
  """

  alias StorefrontHost.{Demo, Durable, MemberCert, Revocations}

  @schema "biz-kit.vendor-key.v1"
  @id ~r/\A[a-z0-9][a-z0-9._-]{0,63}\z/

  @type key :: %{key_id: String.t(), seed: binary(), public: binary()}

  @doc "Generates the vendor key `key_id` in `dir` and adds its public key to `dir/trust.json`."
  @spec keygen(Path.t(), String.t()) ::
          {:ok, %{key: Path.t(), trust: Path.t()}} | {:error, :key_id | :exists | :malformed}
  def keygen(dir, key_id) do
    path = Path.join(dir, key_id <> ".key")
    trust_path = Path.join(dir, "trust.json")

    with true <- Regex.match?(@id, key_id) || {:error, :key_id},
         :ok <- File.mkdir_p(dir),
         {:ok, trust} <- existing_trust(trust_path),
         false <- (File.exists?(path) or Map.has_key?(trust, key_id)) && {:error, :exists} do
      {public, seed} = :crypto.generate_key(:eddsa, :ed25519)
      doc = %{"schema" => @schema, "key_id" => key_id, "seed" => Base.encode64(seed)}
      :ok = File.write(path, "", [:exclusive])
      Durable.write!(path, Jason.encode!(doc), 0o600)

      Durable.write!(
        trust_path,
        trust |> Map.put(key_id, public) |> encode_trust() |> Jason.encode!(pretty: true)
      )

      {:ok, %{key: path, trust: trust_path}}
    end
  end

  @doc "The vendor key in the file `path`."
  @spec load(Path.t()) :: {:ok, key()} | {:error, :malformed | File.posix()}
  def load(path) do
    with {:ok, bytes} <- File.read(path) do
      with {:ok, %{"schema" => @schema, "key_id" => id, "seed" => encoded} = doc}
           when map_size(doc) == 3 and is_binary(id) and is_binary(encoded) <- Jason.decode(bytes),
           true <- Regex.match?(@id, id),
           {:ok, <<_::256>> = seed} <- Base.decode64(encoded) do
        {public, _} = :crypto.generate_key(:eddsa, :ed25519, seed)
        {:ok, %{key_id: id, seed: seed, public: public}}
      else
        _ -> {:error, :malformed}
      end
    end
  end

  @doc "The vendor keys in the trust file `path`, by key id."
  @spec trust(Path.t()) :: {:ok, %{String.t() => binary()}} | {:error, :malformed | File.posix()}
  def trust(path) do
    with {:ok, bytes} <- File.read(path) do
      with {:ok, %{} = keys} <- Jason.decode(bytes),
           decoded <- Enum.map(keys, fn {id, k} -> {id, is_binary(k) && Base.decode64(k)} end),
           true <- Enum.all?(decoded, &match?({_, {:ok, <<_::256>>}}, &1)) do
        {:ok, Map.new(decoded, fn {id, {:ok, k}} -> {id, k} end)}
      else
        _ -> {:error, :malformed}
      end
    end
  end

  @doc "A membership certificate for `actor`'s key `fingerprint`, signed with `key` on `today`."
  def certify(%{key_id: id} = key, actor, fingerprint, %Date{} = paid_through, grace_days, today),
    do: MemberCert.issue(actor, fingerprint, paid_through, grace_days, today, id, signer(key))

  @doc """
  Certify the next epoch or renew the exact current key. The actor journal
  lives beside the vendor's keys, across signer changes. An exclusive lock
  serializes CLI writers. After a crash inspect the journal before removing
  a stranded lock and retry with the same epoch and key.
  """
  def certify_epoch(path, actor, id, fp, epoch, paid, grace, today) do
    dir = Path.dirname(path)
    name = :sha256 |> :crypto.hash(actor) |> Base.encode16(case: :lower)
    journal = Path.join(dir, "rotation-" <> name <> ".json")
    lock = journal <> ".lock"

    with :ok <- File.mkdir(lock) do
      try do
        with {:ok, key} <- load(path),
             {:ok, trust} <- trust(Path.join(dir, "trust.json")),
             true <- trust[key.key_id] == key.public || {:error, :forged},
             {:ok, rows} <- history(journal, actor, trust, today),
             {:ok, next} <- advance(rows, [epoch, id, fp]),
             member = certify(key, actor, fp, paid, grace, today),
             {:ok, doc} <- MemberCert.checkpoint(member, next, signer(key)),
             {:ok, _} <- MemberCert.verify(doc, trust) do
          Durable.write!(journal, Jason.encode!(doc))
          {:ok, doc}
        end
      after
        File.rmdir!(lock)
      end
    end
  end

  defp history(path, actor, trust, today) do
    case File.read(path) do
      {:error, :enoent} ->
        {:ok, []}

      {:ok, bytes} ->
        with {:ok, doc} <- Jason.decode(bytes),
             {:ok, %{actor: ^actor, history: [_ | _] = rows, issued_on: on}} <-
               MemberCert.verify(doc, trust),
             false <- Date.after?(on, today) do
          {:ok, rows}
        else
          _ -> {:error, :history}
        end

      error ->
        error
    end
  end

  defp advance(rows, [epoch, _, _] = row) do
    cond do
      List.last(rows) == row -> {:ok, rows}
      epoch === length(rows) + 1 -> {:ok, rows ++ [row]}
      true -> {:error, :epoch}
    end
  end

  @doc "The revocation list numbered `seq` revoking each `{actor, from}`, signed with `key`."
  def revoke(%{key_id: id} = key, seq, revoked, %Date{} = today),
    do: Revocations.issue(seq, revoked, today, id, signer(key))

  # Signs only payloads in Biz-kit's own signing domain, through the one
  # reviewed Ed25519 signing site a home's key uses (Demo.signer/1).
  defp signer(%{seed: seed}), do: Demo.signer(%{private: seed})

  defp existing_trust(path) do
    if File.exists?(path), do: trust(path), else: {:ok, %{}}
  end

  defp encode_trust(keys), do: Map.new(keys, fn {id, k} -> {id, Base.encode64(k)} end)
end
