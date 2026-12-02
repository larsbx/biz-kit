defmodule ScfHost.MCPToolsTest do
  @moduledoc "Tool schemas and the read tools over a fixture book (no Log)."
  use ExUnit.Case, async: true

  alias ScfCore.Ledger
  alias ScfHost.MCP.Tools

  defp book do
    {:ok, l} =
      Ledger.post(Ledger.new(), %{
        id: "signed-scf-v1:3",
        journal: "OD",
        date: ~D[2026-03-05],
        piece: "S",
        label: "Capital",
        lines: [{:debit, "512", 1_000_00}, {:credit, "101", 1_000_00}]
      })

    %{
      entity_id: "sarl",
      first_year: 2026,
      open_year: 2026,
      ledger: l,
      reversed: MapSet.new(),
      postings: %{
        3 => %{
          source: %{sequence: 3, digest: <<3::256>>, type: "ScfJournalEntryPostedV1"},
          reverses: nil
        }
      },
      closures: %{},
      invoices: [
        %{
          sequence: 2,
          digest: <<2::256>>,
          invoice_id: "F1",
          member_id: "m",
          amount_minor: 5_00,
          recognized_by: nil
        }
      ],
      accountant: %{
        accountant_id: "comptable",
        key_id: "k",
        grant_version: 1,
        expires_at_ms: 1,
        session_expires_at_ms: 1
      }
    }
  end

  test "every tool has a unique name, an object schema whose required keys exist, and annotations" do
    tools = Tools.list()
    names = Enum.map(tools, & &1.name)
    assert names == Enum.uniq(names)

    for t <- tools do
      assert %{type: "object", properties: props, required: req, additionalProperties: false} =
               t.inputSchema

      assert Enum.all?(req, &Map.has_key?(props, String.to_atom(&1))), t.name
      assert is_boolean(t.annotations.readOnlyHint)
      assert {:ok, _} = Jason.encode(t)
    end

    assert %{annotations: %{destructiveHint: true}} =
             Enum.find(tools, &(&1.name == "scf_close_year"))

    for name <-
          ~w(scf_book scf_journal scf_grand_livre scf_statements scf_chart_of_accounts scf_tva_calc) do
      assert %{annotations: %{readOnlyHint: true}} = Enum.find(tools, &(&1.name == name))
    end
  end

  test "read tools return plain JSON views of the book" do
    b = book()
    call = &Tools.call(&1, &2, nil, b)

    assert {:ok, %{"open_year" => 2026, "invoices" => [%{"invoice_id" => "F1", "digest" => hex}]}} =
             call.("scf_book", %{})

    assert hex == Base.encode16(<<2::256>>, case: :lower)

    assert {:ok, %{"journal" => [%{"sequence" => 3, "kind" => "entry", "lines" => [_, _]}]}} =
             call.("scf_journal", %{"journal" => "od"})

    assert {:ok, %{"journal" => []}} = call.("scf_journal", %{"du" => "2026-04-01"})

    assert {:ok, %{"account" => "512", "closing" => 1_000_00}} =
             call.("scf_grand_livre", %{"compte" => "512"})

    assert {:error, {:invalid_arguments, "compte"}} = call.("scf_grand_livre", %{"compte" => "9"})

    assert {:ok, %{"bilan" => %{"total_actif" => 1_000_00}, "trial_balance" => _, "g50" => _}} =
             call.("scf_statements", %{"mois" => "2026-03"})

    assert {:ok, %{"classes" => [%{"class" => 1, "accounts" => [_ | _]} | _]}} =
             call.("scf_chart_of_accounts", %{})

    assert {:ok, %{"ht" => 100_00, "tva" => 19_00, "ttc" => 119_00, "rate" => 19}} =
             call.("scf_tva_calc", %{"amount_minor" => 100_00, "date" => "2026-05-01"})

    assert {:ok, %{"ht" => 100_00, "rate" => 9}} =
             call.("scf_tva_calc", %{
               "amount_minor" => 109_00,
               "base" => "ttc",
               "taux" => "reduit",
               "date" => "2026-05-01"
             })

    assert {:error, :no_rate_in_force} =
             call.("scf_tva_calc", %{"amount_minor" => 1, "date" => "1990-01-01"})

    for result <- [call.("scf_book", %{}), call.("scf_statements", %{})] do
      assert {:ok, value} = result
      assert {:ok, _} = Jason.encode(value)
    end
  end

  test "unknown tools and malformed arguments are told apart" do
    assert {:error, :unknown_tool} = Tools.call("rm_rf", %{}, nil, book())

    assert {:error, :invalid_arguments} =
             Tools.call("scf_tva_calc", %{"amount_minor" => "x"}, nil, book())

    assert {:error, :invalid_arguments} =
             Tools.call("scf_post_entry", %{"lines" => "x"}, nil, book())

    # A syntactically valid wrong year needs the real Log, not a fixture.
    assert {:error, :invalid_arguments} =
             Tools.call("scf_close_year", %{"year" => "2025", "command_id" => "k"}, nil, book())
  end

  test "refusals are explained by code and in English" do
    assert Tools.explain(:invoice_already_recognized) =~
             "invoice_already_recognized: This invoice"

    assert Tools.explain({:period_closed, ~D[2025-12-31]}) =~ "period_closed: Period closed"

    assert Tools.explain({:invalid_entry, [{:unbalanced, 1, 2}]}) =~
             "invalid_entry: Entry refused"

    assert Tools.explain({:not_open_year, 2026}) =~ "2026"
  end
end
