defmodule ScfHost.MCPTest do
  @moduledoc "The MCP endpoint end to end: bearer auth, JSON-RPC, signed writes over the real Log."
  use CoopSubstrate.LogCase, async: false
  import Plug.Test
  alias CoopSubstrate.{Log, ProcurementTestClock, Scf}
  alias ScfHost.Web

  @now 1_800_000_000_000
  @chapter "scf-mcp"
  @entity "sarl-atlas"
  @api_token String.duplicate("a", 48)

  setup do
    ProcurementTestClock.set(@now)
    :ok = Scf.register_types!()
    gov = new_member("governance", "gov")
    accountant = new_member("scf_accountant", "accountant-key")

    gov_event =
      &signed_event(gov, &1, Map.put(&2, "entity_id", @entity),
        chapter_id: @chapter,
        timestamp_ms: @now
      )

    {:ok, [_]} =
      Log.append(
        signed_event(
          gov,
          "RoleKeyDeclared",
          %{"role" => "governance", "key_id" => "gov", "pubkey" => {:bytes, gov.signer.pubkey}},
          chapter_id: @chapter,
          timestamp_ms: @now
        )
      )

    {:ok, [_]} = Log.append(gov_event.("ScfBookOpenedV1", %{"first_year" => 2026}))

    {:ok, [_]} =
      Log.append(
        gov_event.("ScfAccountantGrantedV1", %{
          "accountant_id" => "comptable",
          "key_id" => accountant.signer.key_id,
          "pubkey" => {:bytes, accountant.signer.pubkey},
          "active" => true,
          "expires_at_ms" => @now + 7_200_000,
          "expected_version" => 0
        })
      )

    Application.put_env(:scf_host, :settings, %{
      chapter_id: @chapter,
      entity_id: @entity,
      accountant_id: "comptable",
      key_id: accountant.signer.key_id,
      seed: accountant.seed,
      grant_version: 1,
      login_digest: :crypto.hash(:sha256, String.duplicate("t", 48)),
      api_digest: :crypto.hash(:sha256, @api_token),
      secret_key_base: String.duplicate("s", 64)
    })

    :ok
  end

  defp raw(method, body, headers) do
    c = conn(method, "/mcp", body) |> Map.put(:scheme, :https)
    c = Enum.reduce(headers, c, fn {k, v}, c -> Plug.Conn.put_req_header(c, k, v) end)
    Web.call(c, Web.init([]))
  end

  @auth [
    {"content-type", "application/json"},
    {"authorization", "Bearer " <> String.duplicate("a", 48)}
  ]

  defp rpc(method, params, id \\ 1) do
    r =
      raw(:post, Jason.encode!(%{jsonrpc: "2.0", id: id, method: method, params: params}), @auth)

    {r.status, Jason.decode!(r.resp_body)}
  end

  defp tool(name, args) do
    {200, %{"result" => result}} = rpc("tools/call", %{name: name, arguments: args})
    result
  end

  test "transport: bearer token, POST only, JSON only, foreign origins refused" do
    body = Jason.encode!(%{jsonrpc: "2.0", id: 1, method: "ping"})

    r = raw(:post, body, [{"content-type", "application/json"}])
    assert r.status == 401
    assert [~s(Bearer realm="scf")] = Plug.Conn.get_resp_header(r, "www-authenticate")

    assert raw(:post, body, [
             {"content-type", "application/json"},
             {"authorization", "Bearer wrong"}
           ]).status ==
             401

    assert raw(:get, "", @auth).status == 405
    assert raw(:post, body, [{"origin", "https://evil.example"} | @auth]).status == 403
    assert raw(:post, body, [{"content-type", "text/plain"} | tl(@auth)]).status == 415
    assert raw(:post, body, [{"mcp-protocol-version", "1999-01-01"} | @auth]).status == 400
    assert raw(:post, "{", @auth).status == 400

    # A notification is accepted without a reply.
    assert raw(
             :post,
             Jason.encode!(%{jsonrpc: "2.0", method: "notifications/initialized"}),
             @auth
           ).status ==
             202

    assert {200, %{"result" => %{}}} = rpc("ping", %{})
    assert {200, %{"error" => %{"code" => -32601}}} = rpc("resources/list", %{})
  end

  test "initialize and tools/list describe the book's tools" do
    assert {200, %{"result" => init}} =
             rpc("initialize", %{
               protocolVersion: "2025-06-18",
               capabilities: %{},
               clientInfo: %{name: "t", version: "0"}
             })

    assert %{
             "protocolVersion" => "2025-06-18",
             "capabilities" => %{"tools" => %{}},
             "serverInfo" => %{"name" => "scf"}
           } =
             init

    assert init["instructions"] =~ "centimes"

    assert {200, %{"result" => %{"tools" => tools}}} = rpc("tools/list", %{})
    names = Enum.map(tools, & &1["name"])
    assert "scf_post_entry" in names and "scf_close_year" in names and "scf_journal" in names
  end

  test "upload a pièce, post, retry, read, reverse and close through tools" do
    assert %{"structuredContent" => %{"sha256" => sha}} =
             tool("scf_upload_piece", %{content_base64: Base.encode64("statuts signés")})

    entry = %{
      command_id: "mcp-1",
      journal: "od",
      date: "2026-03-05",
      label: "Apport en capital",
      piece: "statuts",
      document_sha256: sha,
      lines: [
        %{side: "debit", account: "512", amount_minor: 1_000_00},
        %{side: "credit", account: "101", amount_minor: 1_000_00}
      ]
    }

    assert %{"structuredContent" => %{"status" => "admitted", "sequence" => seq}} =
             tool("scf_post_entry", entry)

    assert is_integer(seq)

    # An exact retry is the original, not a second écriture.
    head = Log.head()
    assert %{"structuredContent" => %{"status" => "admitted"}} = tool("scf_post_entry", entry)
    assert Log.head() == head

    assert %{"structuredContent" => %{"journal" => [%{"sequence" => ^seq, "journal" => "OD"}]}} =
             tool("scf_journal", %{})

    assert %{"structuredContent" => %{"closing" => 1_000_00}} =
             tool("scf_grand_livre", %{compte: "512"})

    # Accounting refusals are tool errors the model can read; nothing is appended.
    unbalanced = %{
      entry
      | command_id: "mcp-2",
        lines: [hd(entry.lines), %{side: "credit", account: "101", amount_minor: 1}]
    }

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             tool("scf_post_entry", unbalanced)

    assert text =~ "invalid_entry" and text =~ "total debit"
    assert Log.head() == head

    # The pièce must be held on this machine.
    missing = %{entry | command_id: "mcp-3", document_sha256: String.duplicate("0", 64)}

    assert %{"isError" => true, "content" => [%{"text" => "scf_document_unavailable" <> _}]} =
             tool("scf_post_entry", missing)

    assert %{"structuredContent" => %{"status" => "admitted", "sequence" => rev}} =
             tool("scf_reverse_entry", %{
               command_id: "mcp-4",
               sequence: seq,
               date: "2026-03-06",
               piece: "AV-1",
               document_sha256: sha
             })

    assert rev > seq

    assert %{"isError" => true, "content" => [%{"text" => "entry_already_reversed" <> _}]} =
             tool("scf_reverse_entry", %{
               command_id: "mcp-5",
               sequence: seq,
               date: "2026-03-07",
               piece: "AV-2",
               document_sha256: sha
             })

    assert %{"isError" => true, "content" => [%{"text" => "unknown_invoice" <> _}]} =
             tool("scf_recognize_invoice", %{
               command_id: "mcp-6",
               invoice_sequence: 999,
               date: "2026-03-07",
               piece: "F",
               document_sha256: sha
             })

    assert %{"isError" => true, "content" => [%{"text" => "not_open_year" <> _}]} =
             tool("scf_close_year", %{
               command_id: "mcp-7",
               year: 2027,
               piece: "PV",
               document_sha256: sha
             })

    assert %{
             "structuredContent" => %{
               "status" => "admitted",
               "open_year" => 2027,
               "closed_through" => "2026-12-31"
             }
           } =
             tool("scf_close_year", %{
               command_id: "mcp-8",
               year: 2026,
               piece: "PV",
               document_sha256: sha
             })

    assert %{"structuredContent" => %{"closures" => [%{"year" => 2026, "piece" => "PV"}]}} =
             tool("scf_book", %{})
  end

  test "unknown tools and invalid arguments are JSON-RPC errors" do
    assert {200, %{"error" => %{"code" => -32602, "message" => "Unknown tool: nope"}}} =
             rpc("tools/call", %{name: "nope", arguments: %{}})

    assert {200, %{"error" => %{"code" => -32602}}} =
             rpc("tools/call", %{name: "scf_grand_livre", arguments: %{compte: "x"}})

    assert {200, %{"error" => %{"code" => -32602}}} =
             rpc("tools/call", %{name: "scf_book", arguments: []})
  end
end
