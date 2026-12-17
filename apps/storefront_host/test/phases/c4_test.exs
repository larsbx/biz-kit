defmodule StorefrontHost.Phases.C4Test do
  @moduledoc """
  Phase C4 of ADR 2026-12-09, over real HTTP in one test process: two homes,
  each serving its own store and signed feed, follow each other by URL and
  key fingerprint alone, discover each other's listings, buy from each other
  and install what they bought. No directory or relay is involved. The same
  flow runs across two separate OS processes in
  scripts/federation-two-homes.sh.
  """
  use ExUnit.Case, async: false

  alias StorefrontHost.{Demo, Federation, Feed, Server}

  @alpha "https://alpha.example/actor"
  @beta "https://beta.example/actor"

  defp home(actor, release, id \\ nil) do
    pair = Demo.keypair()
    spec = {Server, port: 0, keypair: pair, seller: actor, release: release}
    server = start_supervised!(spec, id: id || actor)

    %{
      url: "http://127.0.0.1:#{Server.port(server)}",
      fingerprint: Feed.fingerprint(pair.public),
      pair: pair
    }
  end

  @tag :tmp_dir
  test "two homes discover and buy each other's listings", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    b = home(@beta, "garage")
    {da, db} = {Path.join(dir, "alpha"), Path.join(dir, "beta")}
    :ok = Federation.init(da, "Alpha Home")
    :ok = Federation.init(db, "Beta Home")

    :ok = Federation.follow(da, @beta, b.url, b.fingerprint)
    :ok = Federation.follow(db, @alpha, a.url, a.fingerprint)
    assert Federation.sync(da) == [{@beta, :ok}]
    assert Federation.sync(db) == [{@alpha, :ok}]

    assert [%{actor: @beta, release: "garage"}] = Federation.listings(da)
    assert [%{actor: @alpha, release: "bakery"}] = Federation.listings(db)

    assert {:ok, %{release: "garage"}} = Federation.buy(da, @beta, "garage")
    assert {:ok, %{release: "bakery"}} = Federation.buy(db, @alpha, "bakery")

    assert [%{actor: @beta, release: "garage", lock: lock}] = Federation.installed(da)
    assert lock == Demo.fingerprint("garage")
    assert [%{actor: @alpha, release: "bakery"}] = Federation.installed(db)

    # F5: the seller goes offline and is unfollowed; the install stays.
    stop_supervised!(@beta)
    assert [{@beta, {:error, _}}] = Federation.sync(da)
    :ok = Federation.unfollow(da, @beta)
    assert Federation.listings(da) == []
    assert [%{release: "garage"}] = Federation.installed(da)
  end

  @tag :tmp_dir
  test "a home serving another key under a followed name is refused", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    mallory = home(@alpha, "bakery", :mallory)
    :ok = Federation.init(dir, "Beta Home")

    assert Federation.follow(dir, @alpha, mallory.url, a.fingerprint) == {:error, :fingerprint}
    :ok = Federation.follow(dir, @alpha, a.url, a.fingerprint)
    assert Federation.sync(dir) == [{@alpha, :ok}]
    assert Federation.sync(dir) == [{@alpha, :ok}]
  end

  @tag :tmp_dir
  test "nothing is bought from a home that was never followed", %{tmp_dir: dir} do
    _a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home")
    assert Federation.buy(dir, @alpha, "bakery") == {:error, :not_followed}
    assert Federation.installed(dir) == []
  end

  @tag :tmp_dir
  test "a release the feed did not list is not bought", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home")
    :ok = Federation.follow(dir, @alpha, a.url, a.fingerprint)
    [{@alpha, :ok}] = Federation.sync(dir)
    assert Federation.buy(dir, @alpha, "school") == {:error, :not_listed}
  end
end
