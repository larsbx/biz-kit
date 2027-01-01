defmodule StorefrontHost.Durable do
  @moduledoc """
  A seller home's state in a directory (gate N1 of docs/roadmap.md), so a
  restart loses no order, charge, issued entitlement or signing key.

    `key.bin`    the home's signing key pair and its key id, mode 0600
    `retired.bin` the public keys it replaced, by key id (gate N4), still
                  served so what they signed keeps verifying
    `store.bin`  the `StorefrontCore` store, without its signing function
    `package.bin` the standalone package, once built while the seller was
                  active (gate N3), so a sale keeps its download after a
                  lapse and a restart (S4)

  Every write is crash-safe: the bytes go to a file in `NAME.tmp.d`, a
  directory only the owner can enter (`stage!/1`), are synced, and are
  renamed over `NAME`, then the directory is synced. A reader sees the old
  file or the new one, never part of one, and no other user can read a
  private file's bytes while they are written; a stage left by a crash is
  removed by the next write. A store that does not decode is refused (`:malformed`), never
  replaced by a fresh one, so a damaged directory stops the home instead of
  silently forgetting its sales.

  The signing function is not written: it is rebuilt from `key.bin` on
  load (`StorefrontHost.Demo.signer/1`), as are the shop's key id and the
  published keys. The private key is the home's own: generated in the
  directory, never sent anywhere, and replaced by `rotate!/1`
  (docs/n4-key-custody.md).
  """

  alias StorefrontHost.Demo

  @key "key.bin"
  @retired "retired.bin"
  @first_id "demo-1"
  @store "store.bin"
  @package "package.bin"

  @type pair :: %{public: binary(), private: binary(), id: String.t()}

  @doc """
  Opens the home in `dir`, creating it on first use: a fresh key, and the
  store `seed.(pair)` returns. Returns the key pair and the stored store. A
  home whose store is there but whose key is not is refused (`:no_key`),
  never given a fresh key under its old id: `rotate!/1` recovers it.
  """
  @spec open(Path.t(), (pair() -> StorefrontCore.t())) ::
          {:ok, %{pair: pair(), store: StorefrontCore.t()}} | {:error, :malformed | :no_key}
  def open(dir, seed) do
    File.mkdir_p!(dir)

    with {:ok, pair} <- key(dir),
         {:ok, store} <- stored(dir, pair, seed) do
      {:ok, %{pair: pair, store: store}}
    end
  end

  @doc "The stored store of the home in `dir` with key `pair`; raises if it is not there or malformed."
  @spec store!(Path.t(), pair()) :: StorefrontCore.t()
  def store!(dir, pair) do
    {:ok, store} = read(dir, pair)
    store
  end

  @doc "Writes `store` to `dir`, crash-safe."
  @spec commit(Path.t(), StorefrontCore.t()) :: :ok
  def commit(dir, %StorefrontCore{shop: shop} = store),
    do:
      write!(
        Path.join(dir, @store),
        :erlang.term_to_binary(%{store | shop: %{shop | signer: nil}})
      )

  @doc """
  Replaces the signing key of the home in `dir`, which must not be running:
  a fresh key pair with a new key id becomes `key.bin`, and the old public
  key joins `retired.bin`, so the home keeps serving it in `/keys.json` and
  what it signed keeps verifying. Its private key is not kept. The home
  signs with the new key from its next start; buyers move their pin on the
  vendor certificate for it (K1, `StorefrontHost.Peers.rotate/5`). A home
  whose key was lost gets a new one this way and keeps its store.
  """
  @spec rotate!(Path.t()) :: {:ok, pair()} | {:error, :enoent | :malformed}
  def rotate!(dir) do
    with {:ok, old} <- current(dir),
         {:ok, retired} <- retired(dir) do
      new = Demo.keypair()

      new =
        Map.put(
          new,
          :id,
          "key-" <> binary_part(StorefrontHost.Feed.fingerprint(new.public), 0, 12)
        )

      # The old public key is retired before the new key replaces it: a crash
      # between the two leaves the old key current and also listed, never lost.
      retired = if old, do: Map.put(retired, old.id, old.public), else: retired
      write!(Path.join(dir, @retired), :erlang.term_to_binary(retired))

      write!(Path.join(dir, @key), :erlang.term_to_binary(new), 0o600)
      {:ok, new}
    end
  end

  @doc "Keeps `package`, built while the seller was active, in `dir`."
  @spec keep_package!(Path.t(), PackageCore.Package.t()) :: :ok
  def keep_package!(dir, %PackageCore.Package{} = package),
    do: write!(Path.join(dir, @package), :erlang.term_to_binary(package))

  @doc "The package kept in `dir`, if any."
  @spec package(Path.t()) :: {:ok, PackageCore.Package.t()} | {:error, :enoent | :malformed}
  def package(dir) do
    with {:ok, bytes} <- File.read(Path.join(dir, @package)) do
      decode(bytes, fn
        %PackageCore.Package{} = package -> package
        _ -> nil
      end)
    end
  end

  defp key(dir) do
    path = Path.join(dir, @key)

    case File.read(path) do
      {:ok, bytes} ->
        decode(bytes, &pair/1)

      {:error, :enoent} ->
        if File.exists?(Path.join(dir, @store)) do
          {:error, :no_key}
        else
          pair = Map.put(Demo.keypair(), :id, @first_id)
          write!(Path.join(dir, @key), :erlang.term_to_binary(pair), 0o600)
          {:ok, pair}
        end
    end
  end

  # The key `rotate!/1` replaces: none when it was lost but the home's store
  # is there (recovery).
  defp current(dir) do
    case File.read(Path.join(dir, @key)) do
      {:ok, bytes} ->
        decode(bytes, &pair/1)

      {:error, :enoent} ->
        if File.exists?(Path.join(dir, @store)), do: {:ok, nil}, else: {:error, :enoent}

      error ->
        error
    end
  end

  # A key written before key ids were kept is the first one.
  defp pair(%{public: <<_::256>>, private: <<_::256>>} = pair),
    do: Map.put_new(pair, :id, @first_id)

  defp pair(_), do: nil

  defp retired(dir) do
    case File.read(Path.join(dir, @retired)) do
      {:ok, bytes} ->
        decode(bytes, fn
          %{} = keys ->
            if Enum.all?(keys, &match?({id, <<_::256>>} when is_binary(id), &1)), do: keys

          _ ->
            nil
        end)

      {:error, :enoent} ->
        {:ok, %{}}
    end
  end

  defp stored(dir, pair, seed) do
    case read(dir, pair) do
      {:error, :enoent} ->
        store = seed.(pair)
        :ok = commit(dir, store)
        {:ok, store}

      result ->
        result
    end
  end

  defp read(dir, pair) do
    with {:ok, retired} <- retired(dir),
         {:ok, bytes} <- File.read(Path.join(dir, @store)) do
      decode(bytes, fn
        %StorefrontCore{shop: shop} = store ->
          %{
            store
            | shop: %{shop | signer: Demo.signer(pair), key_id: pair.id},
              keys: Map.put(retired, pair.id, pair.public)
          }

        _ ->
          nil
      end)
    end
  end

  # The applications whose terms a store or package holds: storefront_core,
  # package_core and the umbrella applications they depend on.
  @store_apps [
    :storefront_core,
    :package_core,
    :listing_core,
    :biz_kit_extension,
    :federation_core,
    :payment_port,
    :entitlement_core,
    :licence_core
  ]

  defp decode(bytes, shape) do
    # Safe decoding refuses atoms the VM does not know, and a release started
    # with `eval` loads modules lazily: load every module that can name one.
    for app <- @store_apps do
      _ = Application.load(app)
      app |> Application.spec(:modules) |> Enum.each(&Code.ensure_loaded!/1)
    end

    case shape.(:erlang.binary_to_term(bytes, [:safe])) do
      nil -> {:error, :malformed}
      value -> {:ok, value}
    end
  rescue
    ArgumentError -> {:error, :malformed}
  end

  @doc """
  Writes `bytes` to `path` crash-safe: a reader, or a process restarted
  after a kill, sees the old file or the new one, never part of one. The
  file is written inside `stage!/1` and given `mode` before it is renamed
  into place, so a private file is never readable by anyone else.
  """
  @spec write!(Path.t(), iodata(), non_neg_integer()) :: :ok
  def write!(path, bytes, mode \\ 0o644) do
    stage = stage!(path)
    tmp = Path.join(stage, Path.basename(path))

    try do
      {:ok, io} = :file.open(tmp, [:write, :exclusive, :raw, :binary])

      try do
        :ok = :file.write(io, bytes)
        :ok = :file.sync(io)
      after
        :ok = :file.close(io)
      end

      File.chmod!(tmp, mode)
      File.rename!(tmp, path)
      sync_dir!(Path.dirname(path))
    after
      File.rm_rf!(stage)
    end
  end

  @doc """
  An empty directory beside `path` that only its owner can enter, made
  before any byte is written: a file created in it cannot be opened by
  anyone else, whatever the umask, even through a handle taken before its
  own mode is set. A stage left by a crash is removed first.
  """
  @spec stage!(Path.t()) :: Path.t()
  def stage!(path) do
    stage = path <> ".tmp.d"
    File.rm_rf!(stage)
    File.mkdir!(stage)
    File.chmod!(stage, 0o700)
    stage
  end

  @doc """
  Syncs the directory `dir`, so a rename into it survives a power loss and
  not only a killed process. Raises if the directory cannot be opened or
  synced: a write is reported only once it is durable.
  """
  @spec sync_dir!(Path.t()) :: :ok
  def sync_dir!(dir) do
    # A directory opens only in :directory mode; [:read, :raw] gives :eisdir.
    case :file.open(dir, [:directory]) do
      {:ok, io} ->
        try do
          :ok = :file.sync(io)
        after
          :file.close(io)
        end

      {:error, reason} ->
        raise File.Error, reason: reason, action: "sync directory", path: dir
    end
  end
end
