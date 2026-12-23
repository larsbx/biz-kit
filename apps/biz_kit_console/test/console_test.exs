defmodule BizKit.ConsoleTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  alias BizKit.Console.{Credential, Response, Session}

  @token String.duplicate("t", 43)
  @digest :crypto.hash(:sha256, @token)

  describe "Credential.matches?/2" do
    test "accepts the token whose SHA-256 is the configured digest" do
      assert Credential.matches?(@token, @digest)
    end

    test "refuses a wrong token, and any token outside 43..256 bytes" do
      refute Credential.matches?(String.duplicate("u", 43), @digest)
      short = String.duplicate("t", 42)
      refute Credential.matches?(short, :crypto.hash(:sha256, short))
      long = String.duplicate("t", 257)
      refute Credential.matches?(long, :crypto.hash(:sha256, long))
    end

    test "refuses non-binaries and a missing digest" do
      refute Credential.matches?(nil, @digest)
      refute Credential.matches?(@token, nil)
    end
  end

  describe "Credential.validate!/2" do
    @valid %{seed: <<0::256>>, login_digest: @digest, secret_key_base: String.duplicate("k", 64)}

    test "returns the settings when every present secret has its length" do
      assert Credential.validate!(@valid, "test") == @valid

      full = Map.merge(@valid, %{api_digest: @digest, totp_secret: <<0::160>>})
      assert Credential.validate!(full, "test") == full
      assert Credential.validate!(%{full | api_digest: nil, totp_secret: nil}, "x")
    end

    for {key, bad} <- [
          seed: <<0::248>>,
          login_digest: <<0::248>>,
          secret_key_base: String.duplicate("k", 63),
          api_digest: <<0::248>>,
          totp_secret: <<0::152>>
        ] do
      test "raises naming the console when #{key} has the wrong length" do
        assert_raise RuntimeError, "invalid demo secret lengths", fn ->
          Credential.validate!(Map.put(@valid, unquote(key), unquote(bad)), "demo")
        end
      end
    end
  end

  describe "Session" do
    defp session(conn \\ conn(:get, "/")),
      do: conn |> init_test_session(%{}) |> fetch_session()

    test "an open session checks out until it expires" do
      conn = Session.open(session(), "operator", 3, 1_000, "cred")

      assert get_session(conn, "operator") == %{
               "grant" => 3,
               "expires" => 1_000,
               "credential" => "cred"
             }

      assert Session.check(conn, "operator", 3, "cred", 999) == {:ok, 1_000}
      assert Session.check(conn, "operator", 3, "cred", 1_000) == {:error, :session_expired}
    end

    test "a new grant version or a rotated credential ends the session" do
      conn = Session.open(session(), "operator", 3, 1_000, "cred")
      assert Session.check(conn, "operator", 4, "cred", 0) == {:error, :session_expired}
      assert Session.check(conn, "operator", 3, "rotated", 0) == {:error, :session_expired}
    end

    test "no session, another key or a malformed one needs authentication" do
      assert Session.check(session(), "operator", 3, "cred", 0) ==
               {:error, :authentication_required}

      conn = Session.open(session(), "accountant", 3, 1_000, "cred")
      assert Session.check(conn, "operator", 3, "cred", 0) == {:error, :authentication_required}

      bad =
        put_session(session(), "operator", %{
          "grant" => 3,
          "expires" => "1000",
          "credential" => "cred"
        })

      assert Session.check(bad, "operator", 3, "cred", 0) == {:error, :authentication_required}
    end

    test "open renews and clears what was there; close drops it" do
      conn = session() |> put_session("other", 1) |> Session.open("operator", 3, 1_000, "cred")
      assert get_session(conn, "other") == nil
      assert conn.private[:plug_session_info] == :renew
      assert Session.close(conn).private[:plug_session_info] == :drop
    end
  end

  describe "Response" do
    test "lockdown sets no-store, nosniff, no-referrer and the strict default CSP" do
      conn = Response.lockdown(conn(:get, "/"))
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]

      assert get_resp_header(conn, "content-security-policy") == [
               "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
             ]
    end

    test "lockdown takes another CSP" do
      conn = Response.lockdown(conn(:get, "/"), "default-src 'self'")
      assert get_resp_header(conn, "content-security-policy") == ["default-src 'self'"]
    end

    test "redirect is a 303 See Other with an empty body" do
      conn = Response.redirect(conn(:post, "/login"), "/journal")
      assert {303, headers, ""} = sent_resp(conn)
      assert {"location", "/journal"} in headers
    end

    test "html sends an HTML body with its status" do
      conn = Response.html(conn(:get, "/"), "<p>hi</p>", 401)
      assert conn.status == 401
      assert conn.resp_body == "<p>hi</p>"
      assert [type] = get_resp_header(conn, "content-type")
      assert type =~ "text/html"
      assert Response.html(conn(:get, "/"), "x").status == 200
    end
  end
end
