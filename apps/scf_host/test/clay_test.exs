defmodule ScfHost.ClayTest do
  @moduledoc "The HTML Clay helper endpoint end to end: wire envelopes in, one terminal record out, over the real Log."
  use CoopSubstrate.LogCase, async: false
  import Plug.Test
  alias CoopSubstrate.{Log, ProcurementTestClock, Scf}
  alias ScfHost.{Layout, Web}

  @now 1_800_000_000_000
  @chapter "scf-clay"
  @entity "sarl-atlas"
  @clay_token String.duplicate("c", 48)
  @api_token String.duplicate("a", 48)

  defmodule ScriptedLLM do
    @moduledoc false
    @behaviour ScfHost.Assistant.LLM
    def request(_body, _opts) do
      case :persistent_term.get({__MODULE__, :script}, []) do
        [next | rest] ->
          :persistent_term.put({__MODULE__, :script}, rest)
          next

        [] ->
          {:error, :script_exhausted}
      end
    end
  end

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

    settings = %{
      chapter_id: @chapter,
      entity_id: @entity,
      accountant_id: "comptable",
      key_id: accountant.signer.key_id,
      seed: accountant.seed,
      grant_version: 1,
      login_digest: :crypto.hash(:sha256, String.duplicate("t", 48)),
      api_digest: :crypto.hash(:sha256, @api_token),
      clay_digest: :crypto.hash(:sha256, @clay_token),
      assistant: false,
      assistant_key: nil,
      secret_key_base: String.duplicate("s", 64)
    }

    Application.put_env(:scf_host, :settings, settings)
    Application.put_env(:scf_host, :assistant_llm, ScriptedLLM)
    on_exit(fn -> Application.delete_env(:scf_host, :assistant_llm) end)
    {:ok, settings: settings}
  end

  defp wire(envelope, token \\ @clay_token) do
    c =
      conn(:post, "/clay/wire", Jason.encode!(envelope))
      |> Map.put(:scheme, :https)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)

    r = Web.call(c, Web.init([]))
    {r.status, r.resp_body}
  end

  defp request(payload),
    do: %{
      "v" => 1,
      "helperProtocol" => 1,
      "type" => "wire/request",
      "id" => "r1",
      "file" => "/home/x/SCF/scf.htmlclay",
      "helper" => "scf-assistant",
      "document" => "none",
      "payload" => payload
    }

  # The body must be exactly one JSON Lines record: the helper prints it as is.
  defp record({200, body}) do
    refute body =~ "\n"
    Jason.decode!(body)
  end

  test "wire/describe names the contract and its operations" do
    describe = %{
      "v" => 1,
      "helperProtocol" => 1,
      "type" => "wire/describe",
      "id" => "d",
      "helper" => "scf-assistant"
    }

    assert %{
             "type" => "result",
             "value" => %{
               "helperProtocol" => 1,
               "contract" => "scf-view/1",
               "operations" => ["view", "chat"]
             }
           } =
             record(wire(describe))
  end

  test "view renders a layout without the model; an invalid layout is an error record" do
    assert %{"type" => "result", "value" => %{"layout" => layout, "view" => view}} =
             record(wire(request(%{"op" => "view", "layout" => Layout.default()})))

    assert layout == Layout.default()
    assert Enum.map(view["panels"], & &1["id"]) == ["resultat", "bilan", "journal"]

    bad = %{Layout.default() | "panels" => [%{"id" => "x", "type" => "iframe"}]}

    assert %{"type" => "error", "code" => "invalid_layout"} =
             record(wire(request(%{"op" => "view", "layout" => bad})))

    assert %{"type" => "error", "code" => "invalid_request"} =
             record(wire(request(%{"op" => "rm"})))

    assert %{"type" => "error", "code" => "invalid_request"} =
             record(wire(%{"type" => "wire/other"}))
  end

  test "chat is off unless the operator opted in; then the model can re-lay the view" do
    chat =
      request(%{
        "op" => "chat",
        "layout" => Layout.default(),
        "messages" => [%{"role" => "user", "text" => "TVA de février"}]
      })

    assert %{"type" => "error", "code" => "assistant_disabled"} = record(wire(chat))

    Application.put_env(:scf_host, :settings, %{
      Application.fetch_env!(:scf_host, :settings)
      | assistant: true,
        assistant_key: "k"
    })

    tva =
      Map.merge(hd(Layout.default()["panels"]), %{
        "id" => "tva",
        "type" => "tva",
        "mois" => "2026-02"
      })

    new = %{Layout.default() | "panels" => [tva], "lang" => "ar"}

    :persistent_term.put({ScriptedLLM, :script}, [
      {:ok,
       %{
         "stop_reason" => "tool_use",
         "content" => [
           %{"type" => "tool_use", "id" => "t", "name" => "set_layout", "input" => new}
         ]
       }},
      {:ok, %{"stop_reason" => "end_turn", "content" => [%{"type" => "text", "text" => "تم."}]}}
    ])

    assert %{
             "type" => "result",
             "value" => %{
               "reply" => "تم.",
               "changed" => true,
               "layout" => %{"lang" => "ar"},
               "view" => view
             }
           } =
             record(wire(chat))

    assert view["dir"] == "rtl"
    assert [%{"id" => "tva"}] = view["panels"]

    :persistent_term.put({ScriptedLLM, :script}, [
      {:ok, %{"stop_reason" => "refusal", "content" => []}}
    ])

    assert %{"type" => "error", "code" => "refused"} = record(wire(chat))
  end

  test "only the helper's token reaches the endpoint; never the API token or a browser" do
    describe = %{"type" => "wire/describe"}
    assert {401, _} = wire(describe, @api_token)
    assert {401, _} = wire(describe, String.duplicate("x", 48))

    browser =
      conn(:post, "/clay/wire", Jason.encode!(describe))
      |> Map.put(:scheme, :https)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> @clay_token)
      |> Plug.Conn.put_req_header("origin", "http://htmlclay.localhost:1212")
      |> Web.call(Web.init([]))

    assert browser.status == 403
  end
end
