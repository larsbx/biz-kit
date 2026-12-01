defmodule ScfHost.HTMLTest do
  @moduledoc "Every part of the signed book reaches a page, in each console language."
  use ExUnit.Case, async: true

  alias ScfCore.Ledger
  alias ScfHost.{HTML, Reports}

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
        label: "Prestation",
        lines: [{:debit, "411", 119_00}, {:credit, "706", 119_00}]
      })

    {:ok, l} =
      Ledger.reverse(l, "signed-scf-v1:5", %{
        id: "signed-scf-v1:6",
        date: ~D[2026-04-03],
        piece: "AV"
      })

    ref = fn seq, type -> %{sequence: seq, digest: <<seq::256>>, type: type} end

    %{
      entity_id: "sarl-<atlas>",
      first_year: 2025,
      open_year: 2026,
      ledger: %{l | closed_through: ~D[2025-12-31]},
      reversed: MapSet.new([5]),
      postings: %{
        3 => %{source: ref.(3, "ScfJournalEntryPostedV1"), reverses: nil, invoice: nil},
        5 => %{
          source: ref.(5, "ScfServiceRevenueRecognizedV1"),
          reverses: nil,
          invoice: %{sequence: 4},
          document: %{"id" => "F1", "sha256" => <<1::256>>}
        },
        6 => %{source: ref.(6, "ScfEntryReversedV1"), reverses: %{sequence: 5}, invoice: nil}
      },
      closures: %{
        2025 => %{
          source: ref.(2, "ScfFiscalYearClosedV1"),
          document: %{"id" => "PV-2025", "sha256" => <<2::256>>}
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
        },
        %{
          sequence: 7,
          digest: <<7::256>>,
          invoice_id: "F<2>",
          member_id: "m",
          amount_minor: 50_00,
          recognized_by: nil
        }
      ],
      accountant: %{
        accountant_id: "comptable",
        key_id: "k",
        grant_version: 3,
        expires_at_ms: 1_800_000_000_000,
        session_expires_at_ms: 1_799_990_000_000
      }
    }
  end

  defp pages(l) do
    b = book()
    s = Reports.statements(b, %{})
    status = b |> Reports.status() |> Map.put(:now_ms, 1_799_900_000_000)
    page = &HTML.page(l, :title_journal, &1, status, "/journal")

    %{
      journal:
        page.(
          HTML.journal_filter(l, %{"journal" => "ve"}, Reports.journal_codes(b)) <>
            HTML.journal(l, Reports.journal(b), "c", 2026)
        ),
      entry: page.(HTML.entry_form(l, "c")),
      grand_livre: page.(HTML.grand_livre(l, Reports.grand_livre(b, %{"compte" => "411"}))),
      grand_livre_pick: page.(HTML.grand_livre(l, Reports.grand_livre(b, %{}))),
      chart: page.(HTML.chart(l, Reports.chart(b))),
      invoices: page.(HTML.invoices(l, Reports.invoices(b), "c", 2026)),
      etats: page.(HTML.statements(l, s, "c", 2026) <> HTML.closures(l, Reports.closures(b))),
      tva:
        page.(
          HTML.tva(l, s) <>
            HTML.tva_calculator(
              l,
              %{"montant" => "100"},
              Reports.tva_calc(%{"montant" => "100", "date" => "2026-05-01"}),
              ~D[2026-05-01]
            )
        )
    }
  end

  test "the book's standing heads every signed-in page" do
    for l <- [:fr, :ar, :en], {name, html} <- pages(l) do
      assert html =~ "2026" and html =~ "2025", "#{l} #{name}"
      assert html =~ "comptable", "#{l} #{name}"
      assert html =~ "sarl-&lt;atlas&gt;", "#{l} #{name}: entity escaped"
      refute html =~ "\u0000", "#{l} #{name}: no link markers left"
      refute html =~ ~r/[\x{0660}-\x{0669}\x{06F0}-\x{06F9}]/u, "#{l} #{name}: Western digits"
    end

    fr = pages(:fr).journal
    assert fr =~ "clôturé jusqu&#39;au 31/12/2025"
    assert fr =~ "habilitation v3"
    # Expiry within a week is flagged.
    assert fr =~ "class=warn"

    login = HTML.page(:fr, :title_login, HTML.login(:fr), nil, "/login")
    refute login =~ "class=status"
  end

  test "the journal names each posting's kind and links reversals both ways and the invoice" do
    j = pages(:fr).journal
    assert j =~ ~s(id="e5")
    assert j =~ "Constatation de recette"
    assert j =~ ~s(contrepassée par n° <a href="/journal#e6">6</a>)
    assert j =~ ~s(contrepasse n° <a href="/journal#e5">5</a>)
    assert j =~ ~s(<a href="/recettes">facture, position 4</a>)
    assert j =~ ~s(<a href="/grand-livre?compte=411">)
    assert j =~ ~s(<option value="VE" selected>VE</option>)
    # Only unreversed postings that are not themselves reversed offer the form.
    assert length(Regex.scan(~r/Contrepasser l&#39;écriture/, j)) == 2
  end

  test "any journal code may be typed; the usual ones are suggested" do
    e = pages(:fr).entry
    assert e =~ ~s(name="journal" list="journaux")
    assert e =~ ~s(pattern="[A-Za-z]{2,4}")
    assert e =~ ~s(<option value="BQ">Banque</option>)
    assert e =~ ~s(href="/tva#calc")
  end

  test "grand livre shows the brought-forward and running balances" do
    g = pages(:fr).grand_livre
    assert g =~ "Solde à nouveau"
    assert g =~ "119,00 DA</bdi> D"
    assert g =~ ~s(<a href="/journal#e6">6</a>)

    assert pages(:fr).grand_livre_pick =~ ~s(<a href="/grand-livre?compte=512">)
  end

  test "plan comptable lists every class with moved accounts linked" do
    c = pages(:en).chart
    for n <- 1..7, do: assert(c =~ "Class #{n} —")
    assert c =~ ~s(<a href="/grand-livre?compte=51">)
    refute c =~ ~s(<a href="/grand-livre?compte=53">)
  end

  test "invoices: recognized ones link their entry, the others offer the recognition form" do
    i = pages(:fr).invoices
    assert i =~ ~s(comptabilisée, écriture n° <a href="/journal#e5">5</a>)
    assert i =~ ~s(action="/recettes/7/comptabiliser")
    assert i =~ "F&lt;2&gt;"
    refute i =~ "/recettes/4/comptabiliser"
    assert i =~ ~s(min="2026-01-01" max="2026-12-31")

    assert HTML.invoices(:fr, [], "c", 2026) =~ "Aucune facture"
  end

  test "états: bilan lines open onto their accounts; clôtures link their procès-verbal" do
    e = pages(:fr).etats
    assert e =~ "compte(s)"
    assert e =~ ~s(<a href="/grand-livre?compte=512">)

    assert e =~
             ~s(<a href="/pieces/#{Base.encode16(<<2::256>>, case: :lower)}"><bdi>PV-2025</bdi></a>)

    assert HTML.closures(:fr, []) =~ "Aucun exercice clôturé"
  end

  test "the TVA calculator shows HT, TVA and TTC at the dated rate" do
    t = pages(:fr).tva
    assert t =~ ~s(id="calc")
    assert t =~ "19 %"
    assert t =~ "119,00 DA"

    assert HTML.tva_calculator(:fr, %{}, {:error, :no_rate_in_force}, ~D[2026-05-01]) =~
             "Aucun taux"
  end
end
