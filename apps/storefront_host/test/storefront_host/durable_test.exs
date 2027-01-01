defmodule StorefrontHost.DurableTest do
  @moduledoc """
  Gate N1 (docs/roadmap.md): a seller home started on a directory
  (`StorefrontHost.Durable`) loses no order, charge, issued entitlement or
  signing key to a restart or to a crash of its store's process.
  """
  use ExUnit.Case, async: false

  alias StorefrontHost.{Demo, Durable, Server, Verify}

  @moduletag :tmp_dir
  @holder "Ada Shop"

  defp start(dir, id \\ :home),
    do: start_supervised!(Supervisor.child_spec({Server, port: 0, dir: dir}, id: id))

  defp base(server), do: "http://127.0.0.1:#{Server.port(server)}"

  defp checkout(base) do
    {200, order} = post(base <> "/checkout", release: Demo.release(), holder: @holder)
    [_, id, token] = Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order)
    {id, token}
  end

  defp lock(base) do
    {200, home} = get(base <> "/")
    [_, lock] = Regex.run(~r/lock ([0-9a-f]{64})/, home)
    lock
  end

  test "a restart between checkout and delivery loses neither the order nor the key",
       %{tmp_dir: dir} do
    before = base(start(dir))
    {200, keys} = get(before <> "/keys.json")
    {id, token} = checkout(before)
    stop_supervised!(:home)

    again = base(start(dir))
    assert {200, ^keys} = get(again <> "/keys.json")
    assert {200, doc} = post(again <> "/orders/#{id}/entitlement", token: token)
    assert Verify.verify(doc, keys, @holder, lock(again)) == :ok

    # The same order is delivered identically after a second restart.
    stop_supervised!(:home)
    assert {200, ^doc} = post(base(start(dir)) <> "/orders/#{id}/entitlement", token: token)
  end

  test "the store's process crashing restarts it from the directory", %{tmp_dir: dir} do
    server = start(dir)
    {id, token} = checkout(base(server))

    {:store, agent, _, _} = server |> Supervisor.which_children() |> List.keyfind(:store, 0)
    ref = Process.monitor(agent)
    Process.exit(agent, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}

    assert {200, _doc} = post(base(server) <> "/orders/#{id}/entitlement", token: token)
  end

  test "a write interrupted before its rename leaves the last committed store", %{tmp_dir: dir} do
    {id, token} = checkout(base(start(dir)))
    stop_supervised!(:home)

    File.write!(Path.join(dir, "store.bin.tmp"), "half a write")
    assert {200, _} = post(base(start(dir)) <> "/orders/#{id}/entitlement", token: token)
  end

  test "a corrupt store is refused, never replaced by an empty one", %{tmp_dir: dir} do
    start(dir)
    stop_supervised!(:home)
    File.write!(Path.join(dir, "store.bin"), "not a store")

    assert Durable.open(dir, &Demo.published(&1, Demo.seller(), Demo.release(), ["extension"])) ==
             {:error, :malformed}

    assert {:error, _} = start_supervised({Server, port: 0, dir: dir})
    assert File.read!(Path.join(dir, "store.bin")) == "not a store"
  end

  test "a private write is staged where only its owner can open it, and leaves nothing when it fails",
       %{tmp_dir: dir} do
    path = Path.join(dir, "secret.key")
    stale = path <> ".tmp.d"
    File.mkdir!(stale)
    File.write!(Path.join(stale, "secret.key"), "stale")
    File.chmod!(stale, 0o755)

    stage = Durable.stage!(path)
    assert Bitwise.band(File.stat!(stage).mode, 0o777) == 0o700
    assert File.ls!(stage) == []

    assert_raise MatchError, fn -> Durable.write!(path, [:not_bytes], 0o600) end
    assert File.ls!(dir) == []

    Durable.write!(path, "seed", 0o600)
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    assert File.ls!(dir) == ["secret.key"]
  end

  test "the key is written once and readable by its owner only", %{tmp_dir: dir} do
    start(dir)
    stop_supervised!(:home)
    key = Path.join(dir, "key.bin")
    assert %File.Stat{mode: mode} = File.stat!(key)
    assert Bitwise.band(mode, 0o077) == 0
    before = File.read!(key)
    start(dir)
    assert File.read!(key) == before
  end

  test "syncing a directory reports failure instead of skipping it", %{tmp_dir: dir} do
    assert Durable.sync_dir!(dir) == :ok
    assert_raise File.Error, fn -> Durable.sync_dir!(Path.join(dir, "missing")) end
  end

  defp get(url), do: request(:get, {String.to_charlist(url), []})

  defp post(url, form),
    do:
      request(
        :post,
        {String.to_charlist(url), [], ~c"application/x-www-form-urlencoded",
         URI.encode_query(form)}
      )

  defp request(method, req) do
    {:ok, {{_, status, _}, _, body}} =
      :httpc.request(method, req, [timeout: 10_000], body_format: :binary)

    {status, body}
  end
end
