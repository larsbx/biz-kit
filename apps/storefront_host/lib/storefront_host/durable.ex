defmodule StorefrontHost.Durable do
  @moduledoc """
  A seller home's state in a directory (gate N1 of docs/roadmap.md), so a
  restart loses no order, charge, issued entitlement or signing key.

    `key.bin`    the home's signing key pair, written once, mode 0600
    `store.bin`  the `StorefrontCore` store, without its signing function
    `package.bin` the standalone package, once built while the seller was
                  active (gate N3), so a sale keeps its download after a
                  lapse and a restart (S4)

  Every write is crash-safe: the bytes go to `NAME.tmp`, are synced, and are
  renamed over `NAME`, then the directory is synced. A reader sees the old
  file or the new one, never part of one; a `.tmp` left by a crash is
  ignored. A store that does not decode is refused (`:malformed`), never
  replaced by a fresh one, so a damaged directory stops the home instead of
  silently forgetting its sales.

  The signing function is not written: it is rebuilt from `key.bin` on
  load (`StorefrontHost.Demo.signer/1`). The private key on disk is the
  demo's custody; real custody is gate N4.
  """

  alias StorefrontHost.Demo

  @key "key.bin"
  @store "store.bin"
  @package "package.bin"

  @type pair :: %{public: binary(), private: binary()}

  @doc """
  Opens the home in `dir`, creating it on first use: a fresh key, and the
  store `seed.(pair)` returns. Returns the key pair and the stored store.
  """
  @spec open(Path.t(), (pair() -> StorefrontCore.t())) ::
          {:ok, %{pair: pair(), store: StorefrontCore.t()}} | {:error, :malformed}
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
        decode(bytes, fn
          %{public: <<_::256>>, private: <<_::256>>} = pair -> pair
          _ -> nil
        end)

      {:error, :enoent} ->
        pair = Demo.keypair()
        write!(Path.join(dir, @key), :erlang.term_to_binary(pair), 0o600)
        {:ok, pair}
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
    with {:ok, bytes} <- File.read(Path.join(dir, @store)) do
      decode(bytes, fn
        %StorefrontCore{shop: shop} = store ->
          %{store | shop: %{shop | signer: Demo.signer(pair)}}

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
  after a kill, sees the old file or the new one, never part of one.
  """
  @spec write!(Path.t(), iodata(), non_neg_integer()) :: :ok
  def write!(path, bytes, mode \\ 0o644) do
    tmp = path <> ".tmp"
    {:ok, io} = :file.open(tmp, [:write, :raw, :binary])

    try do
      :ok = :file.write(io, bytes)
      :ok = :file.sync(io)
    after
      :ok = :file.close(io)
    end

    File.chmod!(tmp, mode)
    File.rename!(tmp, path)
    sync_dir!(Path.dirname(path))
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
