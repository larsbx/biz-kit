defmodule StorefrontCore.WebTest do
  use ExUnit.Case, async: true
  import Plug.Test

  # The ADR gate for the public storefront: a buyer with only a browser
  # purchases, and gets an entitlement it can verify offline.

  alias StorefrontCore.{Receipt, Web}
  alias StorefrontCore.Test.Fixture

  setup do
    pair = Fixture.keypair()
    store = start_supervised!({Agent, fn -> Fixture.published(pair) end})
    %{opts: Web.init(store: store, today: fn -> ~D[2026-12-10] end), store: store}
  end

  defp call(conn, opts), do: Web.call(conn, opts)

  test "a browser-only buyer purchases and gets a verifiable entitlement", %{opts: opts} do
    page = call(conn(:get, "/"), opts)
    assert page.status == 200
    assert page.resp_body =~ "School"
    assert page.resp_body =~ "103.29 USD"

    bought =
      call(
        conn(:post, "/checkout", %{"release" => "school", "holder" => "Corner <Bakery>"}),
        opts
      )

    assert bought.status == 200
    assert bought.resp_body =~ "Corner &lt;Bakery&gt;"
    refute bought.resp_body =~ "Corner <Bakery>"
    [_, order] = Regex.run(~r/data-order="([^"]+)"/, bought.resp_body)
    [_, token] = Regex.run(~r/data-token="([^"]+)"/, bought.resp_body)

    got = call(conn(:post, "/orders/#{order}/entitlement", %{"token" => token}), opts)
    assert got.status == 200
    assert ["application/json" <> _] = Plug.Conn.get_resp_header(got, "content-type")
    doc = Jason.decode!(got.resp_body)

    keys =
      call(conn(:get, "/keys.json"), opts).resp_body
      |> Jason.decode!()
      |> Map.new(fn {k, v} -> {k, Base.decode64!(v)} end)

    lock = Fixture.fingerprint(Fixture.manifest())
    assert :ok = Receipt.verify(doc, "Corner <Bakery>", lock, keys)
  end

  test "another token gets nothing; an unknown release is not sold", %{opts: opts} do
    bought = call(conn(:post, "/checkout", %{"release" => "school", "holder" => "B"}), opts)
    [_, order] = Regex.run(~r/data-order="([^"]+)"/, bought.resp_body)

    assert call(conn(:post, "/orders/#{order}/entitlement", %{"token" => "x"}), opts).status ==
             403

    assert call(conn(:post, "/checkout", %{"release" => "other", "holder" => "B"}), opts).status ==
             404

    assert call(conn(:post, "/checkout", %{"release" => "school", "holder" => ""}), opts).status ==
             422
  end

  test "every order gets its own unguessable id and token", %{opts: opts} do
    ids =
      for _ <- 1..5 do
        body =
          call(conn(:post, "/checkout", %{"release" => "school", "holder" => "B"}), opts).resp_body

        [_, o] = Regex.run(~r/data-order="([^"]+)"/, body)
        [_, t] = Regex.run(~r/data-token="([^"]+)"/, body)
        assert byte_size(t) >= 43
        {o, t}
      end

    assert ids |> Enum.uniq() |> length() == 5
  end

  test "a price is shown in its currency's minor units, as the adapter charges it" do
    pair = Fixture.keypair()

    for {currency, shown} <- [{"JPY", "10329 JPY"}, {"KWD", "10.329 KWD"}, {"EUR", "103.29 EUR"}] do
      {:ok, store} =
        StorefrontCore.publish(
          Fixture.store(pair),
          Fixture.listing(),
          Fixture.manifest(),
          Fixture.host(),
          %{Fixture.price() | currency: currency}
        )

      agent = start_supervised!({Agent, fn -> store end}, id: currency)
      body = call(conn(:get, "/"), Web.init(store: agent)).resp_body
      assert [%{quote: %{total: 10_329}}] = StorefrontCore.catalogue(store)
      assert body =~ shown, "#{currency}: #{body}"
    end
  end

  test "the browser verifier is served as the page in priv, and the catalogue links to it", %{
    opts: opts
  } do
    page = call(conn(:get, "/verify"), opts)
    assert page.status == 200
    assert ["text/html; charset=utf-8"] = Plug.Conn.get_resp_header(page, "content-type")

    assert page.resp_body ==
             File.read!(Application.app_dir(:storefront_core, "priv/static/verify.html"))

    assert [csp] = Plug.Conn.get_resp_header(page, "content-security-policy")
    assert csp =~ "connect-src 'none'"
    assert call(conn(:get, "/"), opts).resp_body =~ ~s(href="/verify")
  end
end
