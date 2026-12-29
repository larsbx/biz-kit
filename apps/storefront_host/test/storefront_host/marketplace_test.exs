defmodule StorefrontHost.MarketplaceTest do
  @moduledoc """
  The host's composition of membership, storefront and packaging (ADR
  2026-12-09 M2, P1, S4; storefront_host.marketplace):

    H1 publishing and packaging need an active membership
    H2 a lapse withdraws listings from the seller and the storefront together,
       and nothing earlier, so the shown pages always equal the published ones
    H3 a lapse removes no sale, entitlement or install
  """
  use ExUnit.Case, async: true

  alias EntitlementCore.Owner
  alias MembershipCore.{Cooperative, Membership}
  alias StorefrontCore.Receipt
  alias StorefrontHost.{Demo, Marketplace}

  @seller "https://acme.example/actor"
  @paid ~D[2026-12-31]
  @active ~D[2026-12-14]
  @grace ~D[2027-01-05]
  @lapsed ~D[2027-01-20]

  setup do
    pair = Demo.keypair()
    market = Marketplace.new(Demo.store(pair, @seller, ["school", "clinic"]), membership())
    %{pair: pair, market: market}
  end

  defp membership, do: Membership.new(@seller, @paid, 14)

  # Dues paid to the cooperative: the membership its records now grant.
  defp paid(market, day, days),
    do:
      Marketplace.adopt(
        market,
        Cooperative.membership(@seller, [
          %{state: :member, paid_through: Date.add(day, days), grace_days: 14}
        ])
      )

  defp listing(release, forms \\ ["extension"]), do: Demo.listing(@seller, release, forms)

  defp publish(market, release, today, forms \\ ["extension"]),
    do:
      Marketplace.publish(
        market,
        listing(release, forms),
        Demo.manifest(release),
        Demo.host(@seller),
        Demo.price(),
        today
      )

  defp shown(market), do: market.store |> StorefrontCore.catalogue() |> Enum.map(& &1.release)

  defp published(market),
    do: for({id, :published} <- market.seller.listings, do: id) |> Enum.sort()

  describe "H1: an active membership publishes and packages" do
    test "an active seller's listing is shown", %{market: market} do
      assert {:ok, market} = publish(market, "school", @active)
      assert shown(market) == ["school"] and published(market) == ["school"]
    end

    test "a seller in grace or lapsed publishes nothing", %{market: market} do
      for day <- [@grace, @lapsed] do
        assert {:error, :not_active} = publish(market, "school", day)
      end
    end

    test "a listing the storefront refuses is not recorded as published", %{market: market} do
      dishonest = put_in(listing("school")["software"]["evidence"]["stage"], "I6")

      assert {:error, :refused} =
               Marketplace.publish(
                 market,
                 dishonest,
                 Demo.manifest("school"),
                 Demo.host(@seller),
                 Demo.price(),
                 @active
               )

      assert published(market) == [] and shown(market) == []
    end

    test "packaging needs an active membership", %{market: market} do
      build =
        &Marketplace.package(
          market,
          Demo.release("school"),
          Demo.manifest("school"),
          Demo.pins(),
          Demo.available(),
          &1
        )

      assert {:ok, _package} = build.(@active)
      assert {:error, :lapsed} = build.(@grace)
      assert {:error, :lapsed} = build.(@lapsed)
    end
  end

  describe "H2: a lapse withdraws listings, only once lapsed" do
    test "grace keeps listings shown; a lapse withdraws them everywhere", %{market: market} do
      {:ok, market} = publish(market, "school", @active)
      {:ok, market} = publish(market, "clinic", @active)

      assert {market, []} = Marketplace.sweep(market, @grace)
      assert shown(market) == ["clinic", "school"]

      assert {market, ["clinic", "school"]} = Marketplace.sweep(market, @lapsed)
      assert shown(market) == [] and published(market) == []
      assert {:error, :hidden} = StorefrontCore.checkout(market.store, "school", "Ada", "o1", "t")
    end

    test "a seller whose dues the cooperative records publishes again", %{market: market} do
      {market, []} = Marketplace.sweep(market, @lapsed)
      market = paid(market, @lapsed, 365)
      assert {:ok, market} = publish(market, "school", @lapsed)
      assert shown(market) == ["school"]
    end

    test "shown pages equal published listings through any sequence of steps" do
      days = [@active, @grace, @lapsed]

      for seed <- 1..200 do
        :rand.seed(:exsss, {seed, seed, seed})
        pair = Demo.keypair()
        market = Marketplace.new(Demo.store(pair, @seller, ["school", "clinic"]), membership())

        Enum.reduce(1..12, market, fn _, market ->
          day = Enum.random(days)

          market =
            case Enum.random([:publish, :sweep, :pay, :depart]) do
              :publish ->
                case publish(market, Enum.random(["school", "clinic"]), day) do
                  {:ok, market} -> market
                  {:error, _} -> market
                end

              :sweep ->
                elem(Marketplace.sweep(market, day), 0)

              :pay ->
                paid(market, day, 30)

              :depart ->
                Marketplace.adopt(market, Cooperative.none(@seller))
            end

          assert shown(market) == published(market), "seed #{seed}"
          market
        end)
      end
    end
  end

  describe "H3: a lapse removes no sale, entitlement or install" do
    test "a buyer's entitlement verifies and its install runs after the seller lapsed",
         %{market: market, pair: pair} do
      {:ok, market} = publish(market, "school", @active)
      {market, doc} = Marketplace.buy(market, "school", "Ada Shop", "o1", "tok", @active)

      {market, ["school"]} = Marketplace.sweep(market, @lapsed)
      {:ok, entitlement} = Receipt.decode(doc)
      lock = Demo.fingerprint("school")

      keys = StorefrontCore.keys(market.store)
      assert Receipt.verify(doc, "Ada Shop", lock, keys) == :ok

      assert {:ok, :new, home} =
               Owner.accept(Owner.new("Ada Shop", %{Demo.key_id() => pair.public}), entitlement)

      assert {:ok, home} = Owner.install(home, {@seller, "o1"}, lock)
      assert Owner.admit?(home, {@seller, "school"})
      assert MapSet.member?(market.seller.sold, "school")
    end
  end
end
