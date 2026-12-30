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

  # A home serving a demo membership certificate paid through `paid` (none when nil).
  defp home(actor, release, id \\ nil, paid \\ Date.add(Date.utc_today(), 365), opts \\ []) do
    pair = Demo.keypair()
    member = if paid, do: Demo.member(actor, pair.public, paid)

    spec =
      {Server, [port: 0, keypair: pair, seller: actor, release: release, member: member] ++ opts}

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
    :ok = Federation.init(da, "Alpha Home", Demo.trust())
    :ok = Federation.init(db, "Beta Home", Demo.trust())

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
    :ok = Federation.init(dir, "Beta Home", Demo.trust())

    assert Federation.follow(dir, @alpha, mallory.url, a.fingerprint) == {:error, :fingerprint}
    :ok = Federation.follow(dir, @alpha, a.url, a.fingerprint)
    assert Federation.sync(dir) == [{@alpha, :ok}]
    assert Federation.sync(dir) == [{@alpha, :ok}]
  end

  @tag :tmp_dir
  test "nothing is bought from a home that was never followed", %{tmp_dir: dir} do
    _a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home", Demo.trust())
    assert Federation.buy(dir, @alpha, "bakery") == {:error, :not_followed}
    assert Federation.installed(dir) == []
  end

  @tag :tmp_dir
  test "a release the feed did not list is not bought", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home", Demo.trust())
    :ok = Federation.follow(dir, @alpha, a.url, a.fingerprint)
    [{@alpha, :ok}] = Federation.sync(dir)
    assert Federation.buy(dir, @alpha, "school") == {:error, :not_listed}
  end

  @tag :tmp_dir
  test "V1: a home follows another by its membership certificate alone", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home", Demo.trust())
    :ok = Federation.follow(dir, @alpha, a.url)
    assert [{@alpha, :ok}] = Federation.sync(dir)
    assert {:ok, %{release: "bakery"}} = Federation.buy(dir, @alpha, "bakery")
  end

  @tag :tmp_dir
  test "V1, V2: a lapsed seller is not followed by certificate, and its feed sells nothing", %{
    tmp_dir: dir
  } do
    lapsed = home(@alpha, "bakery", nil, Date.add(Date.utc_today(), -30))
    :ok = Federation.init(dir, "Beta Home", Demo.trust())
    assert Federation.follow(dir, @alpha, lapsed.url) == {:error, :lapsed}

    :ok = Federation.follow(dir, @alpha, lapsed.url, lapsed.fingerprint)
    assert Federation.sync(dir) == [{@alpha, {:error, :not_member}}]
    assert Federation.listings(dir) == []
    assert Federation.buy(dir, @alpha, "bakery") == {:error, :not_listed}
  end

  @tag :tmp_dir
  test "V1: a home trusting another vendor follows no one by certificate", %{tmp_dir: dir} do
    a = home(@alpha, "bakery")
    :ok = Federation.init(dir, "Beta Home", %{"biz-kit-demo-vendor" => Demo.keypair().public})
    assert Federation.follow(dir, @alpha, a.url) == {:error, :tampered}
  end

  @tag :tmp_dir
  test "a home with no certificate is not a member", %{tmp_dir: dir} do
    a = home(@alpha, "bakery", nil, nil)
    :ok = Federation.init(dir, "Beta Home", Demo.trust())
    assert Federation.follow(dir, @alpha, a.url) == {:error, {:http, 404}}
    :ok = Federation.follow(dir, @alpha, a.url, a.fingerprint)
    assert Federation.sync(dir) == [{@alpha, {:error, :not_member}}]
  end

  @tag :tmp_dir
  test "R1-R3: a revocation carried by one peer stops another's sales, keeping what was bought",
       %{tmp_dir: dir} do
    list = Path.join(dir, "revocations.json")
    a = home(@alpha, "bakery", nil, Date.add(Date.utc_today(), 365), revocations: list)
    b = home(@beta, "garage")
    buyer = Path.join(dir, "gamma")
    :ok = Federation.init(buyer, "Gamma Home", Demo.trust())
    :ok = Federation.follow(buyer, @alpha, a.url)
    :ok = Federation.follow(buyer, @beta, b.url)

    # Before the vendor revokes anyone, alpha serves no list.
    assert {:ok, 404, _} = get(a.url <> "/revocations.json")
    assert Federation.sync(buyer) == [{@alpha, :ok}, {@beta, :ok}]
    assert {:ok, %{release: "garage"}} = Federation.buy(buyer, @beta, "garage")

    # The vendor revokes beta from today; alpha carries the list.
    today = Date.utc_today()
    File.write!(list, Jason.encode!(Demo.revocations(1, [{@beta, today}])))
    assert {:ok, 200, _} = get(a.url <> "/revocations.json")
    assert Federation.sync(buyer) == [{@alpha, :ok}, {@beta, {:error, :revoked}}]
    assert [%{actor: @alpha}] = Federation.listings(buyer)
    assert Federation.buy(buyer, @beta, "garage") == {:error, :not_listed}
    assert [%{actor: @beta, release: "garage"}] = Federation.installed(buyer)

    # A buyer can also be handed the list directly; an older one is refused.
    assert {:error, :stale} = Federation.learn(buyer, list)
  end

  defp get(url) do
    {:ok, {{_, status, _}, _, body}} = :httpc.request(:get, {String.to_charlist(url), []}, [], [])
    {:ok, status, body}
  end
end
