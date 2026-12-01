defmodule ScfHost.ReportsTest do
  use ExUnit.Case, async: true

  alias ScfCore.Ledger
  alias ScfHost.Reports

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

    {:ok, l} =
      Ledger.post(l, %{
        id: "signed-scf-v1:5",
        journal: "VE",
        date: ~D[2026-04-02],
        piece: "F1",
        label: "Vente",
        lines: [{:debit, "411", 119_00}, {:credit, "706", 100_00}, {:credit, "4457", 19_00}]
      })

    {:ok, l} =
      Ledger.reverse(l, "signed-scf-v1:5", %{
        id: "signed-scf-v1:6",
        date: ~D[2026-04-03],
        piece: "AV"
      })

    %{
      entity_id: "sarl",
      first_year: 2026,
      open_year: 2026,
      ledger: l,
      reversed: MapSet.new([5]),
      postings: %{3 => %{reverses: nil}, 5 => %{reverses: nil}, 6 => %{reverses: %{sequence: 5}}}
    }
  end

  test "journal rows carry their log position, reversal links and totals" do
    assert [capital, sale, reversal] = Reports.journal(book())

    assert %{sequence: 3, reversible: true, reverses: nil, debit: 1_000_00, credit: 1_000_00} =
             capital

    assert %{sequence: 5, reversible: false} = sale
    assert %{sequence: 6, reversible: true, reverses: 5} = reversal
  end

  test "statements default to the open exercice and agree with ScfCore" do
    s = Reports.statements(book(), %{})
    assert s.window == [from: ~D[2026-01-01], to: ~D[2026-12-31]]
    assert s.trial_balance.total_debit == s.trial_balance.total_credit
    assert s.bilan.total_actif == s.bilan.total_passif
    assert s.tcr.resultat_net == 0
    assert s.g50 == %{collectee: 0, deductible: 0, due: 0, credit: 0}
  end

  test "a window is read from du/au or from/to, and a month for the G50" do
    assert Reports.window(%{"du" => "2026-04-01", "au" => "2026-04-02"}, 2026) == [
             from: ~D[2026-04-01],
             to: ~D[2026-04-02]
           ]

    assert Reports.window(%{"from" => "2026-04-01", "to" => "2026-04-30"}, 2026) == [
             from: ~D[2026-04-01],
             to: ~D[2026-04-30]
           ]

    assert Reports.window(%{"mois" => "2026-02"}, 2026) == [
             from: ~D[2026-02-01],
             to: ~D[2026-02-28]
           ]

    assert Reports.window(%{"du" => "garbage"}, 2026) == [
             from: ~D[2026-01-01],
             to: ~D[2026-12-31]
           ]

    april = Reports.statements(book(), %{"du" => "2026-04-02", "au" => "2026-04-02"})
    assert april.g50 == %{collectee: 19_00, deductible: 0, due: 19_00, credit: 0}
  end

  test "JSON form is plain data: ISO dates, integer centimes, string sides" do
    json =
      Reports.to_json(%{
        journal: Reports.journal(book()),
        statements: Reports.statements(book(), %{})
      })

    assert {:ok, encoded} = Jason.encode(json)
    assert encoded =~ ~s("date":"2026-03-05")
    assert encoded =~ ~s("side":"debit")
  end

  test "journal rows follow (date, log position) numerically, not as text" do
    l =
      Enum.reduce([10, 9, 2], Ledger.new(), fn n, l ->
        {:ok, l} =
          Ledger.post(l, %{
            id: "signed-scf-v1:#{n}",
            journal: "OD",
            date: ~D[2026-03-05],
            piece: "p",
            lines: [{:debit, "512", 1}, {:credit, "101", 1}]
          })

        l
      end)

    book = %{book() | ledger: l, postings: %{}, reversed: MapSet.new()}
    assert Enum.map(Reports.journal(book), & &1.sequence) == [2, 9, 10]
  end

  test "a contrepassation defaults to a date the open exercice accepts" do
    assert Reports.reversal_date(%{date: ~D[2026-03-05]}, 2026) == ~D[2026-03-05]
    assert Reports.reversal_date(%{date: ~D[2026-03-05]}, 2027) == ~D[2027-01-01]
  end

  test "today is Algeria's date (UTC+1, no DST), not UTC's" do
    {:ok, utc, 0} = DateTime.from_iso8601("2026-03-31T23:30:00Z")
    assert Reports.local_today(DateTime.to_unix(utc, :millisecond)) == ~D[2026-04-01]
    {:ok, utc, 0} = DateTime.from_iso8601("2026-07-31T22:59:59Z")
    assert Reports.local_today(DateTime.to_unix(utc, :millisecond)) == ~D[2026-07-31]
  end

  # The fixture with signed provenance: event types, an invoice, a clôture.
  defp signed_book do
    ref = fn seq, type -> %{sequence: seq, digest: <<seq::256>>, type: type} end

    %{
      book()
      | postings: %{
          3 => %{source: ref.(3, "ScfJournalEntryPostedV1"), reverses: nil, invoice: nil},
          5 => %{
            source: ref.(5, "ScfServiceRevenueRecognizedV1"),
            reverses: nil,
            invoice: %{sequence: 4},
            document: %{"id" => "F1", "sha256" => <<1::256>>}
          },
          6 => %{
            source: ref.(6, "ScfEntryReversedV1"),
            reverses: %{sequence: 5},
            invoice: %{sequence: 4}
          }
        }
    }
    |> Map.merge(%{
      closures: %{
        2025 => %{
          source: ref.(2, "ScfFiscalYearClosedV1"),
          document: %{"id" => "PV", "sha256" => <<2::256>>}
        }
      },
      invoices: [
        %{
          sequence: 4,
          digest: <<4::256>>,
          invoice_id: "F1",
          member_id: "m",
          amount_minor: 119_00,
          recognized_by: 5
        }
      ],
      accountant: %{accountant_id: "comptable", grant_version: 1, expires_at_ms: 0}
    })
  end

  test "journal rows name their event, both reversal links and the recognized invoice" do
    assert [capital, sale, reversal] = Reports.journal(signed_book())
    assert %{kind: :entry, reversed_by: nil, invoice: nil, document: nil} = capital

    assert %{kind: :recognition, reversed_by: 6, invoice: 4, document: hex} = sale
    assert hex == Base.encode16(<<1::256>>, case: :lower)
    assert %{kind: :reversal, reverses: 5, reversed_by: nil} = reversal
  end

  test "the journal filters by window and journal code; codes are case-folded" do
    seqs = &Enum.map(Reports.journal(book(), &1), fn r -> r.sequence end)

    assert seqs.(%{"du" => "2026-04-01"}) == [5, 6]
    assert seqs.(%{"au" => "2026-04-02"}) == [3, 5]
    assert seqs.(%{"journal" => "ve"}) == [5, 6]
    assert seqs.(%{"journal" => "OD"}) == [3]
    # A malformed filter is ignored, never an error.
    assert seqs.(%{"journal" => "<x>", "du" => "nope"}) == [3, 5, 6]
    assert Reports.journal_codes(book()) == ["OD", "VE"]
  end

  test "grand livre: balance brought forward, running balance, totals, prefixes" do
    g = Reports.grand_livre(book(), %{"compte" => "411", "du" => "2026-04-01"})
    assert g.opening == 0
    assert [%{debit: 119_00, balance: 119_00}, %{credit: 119_00, balance: 0}] = g.lines
    assert {g.total_debit, g.total_credit, g.closing} == {119_00, 119_00, 0}

    # The capital entry of March is brought forward into an April window.
    g = Reports.grand_livre(book(), %{"compte" => "5", "du" => "2026-04-01"})
    assert g.opening == 1_000_00 and g.lines == [] and g.closing == 1_000_00

    # A class prefix gathers every account under it.
    g = Reports.grand_livre(book(), %{"compte" => "7"})
    assert g.label == nil or is_binary(g.label)
    assert g.closing == 0 and length(g.lines) == 2

    assert %{account: nil, accounts: accounts} = Reports.grand_livre(book(), %{"compte" => "9"})
    assert {"512", "Banques, comptes courants"} in accounts
  end

  test "bilan detail: each line's accounts sum to the bilan's figure" do
    {:ok, l} =
      Ledger.post(book().ledger, %{
        id: "signed-scf-v1:9",
        journal: "AC",
        date: ~D[2026-05-01],
        piece: "FA",
        label: "Matériel à crédit",
        lines: [
          {:debit, "218", 300_00},
          {:debit, "4456", 57_00},
          {:credit, "404", 357_00}
        ]
      })

    {:ok, l} =
      Ledger.post(l, %{
        id: "signed-scf-v1:10",
        journal: "VE",
        date: ~D[2026-05-02],
        piece: "F2",
        label: "Prestation",
        lines: [{:debit, "512", 50_00}, {:credit, "706", 50_00}]
      })

    s = Reports.statements(%{book() | ledger: l}, %{})
    sum = &(s.bilan_detail |> Map.get(&1, []) |> Enum.sum_by(fn r -> r.amount end))

    assert sum.(:actif_non_courant) == s.bilan.actif.non_courant
    assert sum.(:actif_courant) == s.bilan.actif.courant
    assert sum.(:passif_non_courant) == s.bilan.passif.non_courant
    assert sum.(:passif_courant) == s.bilan.passif.courant
    assert sum.(:capitaux_propres) + sum.(:resultat) == s.bilan.passif.capitaux_propres
    assert sum.(:resultat) == s.bilan.resultat
  end

  test "plan comptable: every listed account by class, with balances under it" do
    classes = Reports.chart(book())
    assert Enum.map(classes, &elem(&1, 0)) == [1, 2, 3, 4, 5, 6, 7]
    rows = Enum.flat_map(classes, &elem(&1, 1))
    assert length(rows) == map_size(ScfCore.Chart.accounts())

    assert %{moved: true, balance: 1_000_00} = Enum.find(rows, &(&1.account == "51"))
    assert %{moved: false, balance: 0} = Enum.find(rows, &(&1.account == "53"))
  end

  test "standing, clôtures and invoices are plain views of the book" do
    b = signed_book()
    assert %{open_year: 2026, first_year: 2026, closed_through: nil} = Reports.status(b)

    assert [%{year: 2025, through: ~D[2025-12-31], sequence: 2, piece: "PV", document: pv}] =
             Reports.closures(b)

    assert pv == Base.encode16(<<2::256>>, case: :lower)
    assert [%{digest: digest, recognized_by: 5}] = Reports.invoices(b)
    assert digest == Base.encode16(<<4::256>>, case: :lower)

    # The API's JSON of these views encodes (no raw digests).
    assert {:ok, _} =
             Jason.encode(
               Reports.to_json(%{
                 status: Reports.status(b),
                 invoices: Reports.invoices(b),
                 journal: Reports.journal(b),
                 grand_livre: Reports.grand_livre(b, %{"compte" => "4"}),
                 statements: Reports.statements(b, %{})
               })
             )
  end

  test "the TVA calculator uses the rate in force on the date, both ways" do
    assert {:ok, %{rate: 19, ht: 100_00, tva: 19_00, ttc: 119_00}} =
             Reports.tva_calc(%{"montant" => "100", "date" => "2026-05-01"})

    assert {:ok, %{rate: 9, ht: 100_00, tva: 9_00, ttc: 109_00}} =
             Reports.tva_calc(%{
               "montant" => "109,00",
               "base" => "ttc",
               "taux" => "reduit",
               "date" => "2026-05-01"
             })

    assert {:ok, %{rate: 17}} = Reports.tva_calc(%{"montant" => "1", "date" => "2016-12-31"})

    assert {:error, :no_rate_in_force} =
             Reports.tva_calc(%{"montant" => "1", "date" => "1999-01-01"})

    assert {:error, :invalid_tva_input} =
             Reports.tva_calc(%{"montant" => "1,234", "date" => "2026-01-01"})

    assert {:error, :invalid_tva_input} = Reports.tva_calc(%{"montant" => "1"})
    assert Reports.tva_calc(%{}) == nil
  end
end
