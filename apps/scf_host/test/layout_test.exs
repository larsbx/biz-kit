defmodule ScfHost.LayoutTest do
  use ExUnit.Case, async: true

  alias ScfCore.Ledger
  alias ScfHost.Layout

  defp book do
    {:ok, l} =
      Ledger.post(Ledger.new(), %{
        id: "signed-scf-v1:3",
        journal: "OD",
        date: ~D[2026-01-05],
        piece: "statuts",
        label: "Apport",
        lines: [{:debit, "512", 2_500_000_00}, {:credit, "101", 2_500_000_00}]
      })

    {:ok, l} =
      Ledger.post(l, %{
        id: "signed-scf-v1:4",
        journal: "VE",
        date: ~D[2026-02-20],
        piece: "V-7",
        label: "Vente",
        lines: [
          {:debit, "411", 714_000_00},
          {:credit, "700", 600_000_00},
          {:credit, "4457", 114_000_00}
        ]
      })

    %{
      entity_id: "sarl",
      first_year: 2026,
      open_year: 2026,
      ledger: l,
      reversed: MapSet.new(),
      closures: %{},
      postings: %{3 => %{}, 4 => %{}}
    }
  end

  defp panel(overrides),
    do:
      Map.merge(
        %{
          "id" => "p1",
          "type" => "journal",
          "title" => nil,
          "width" => "full",
          "du" => nil,
          "au" => nil,
          "mois" => nil,
          "compte" => nil,
          "journal" => nil,
          "limit" => nil
        },
        overrides
      )

  defp layout(panels, overrides \\ %{}),
    do: Map.merge(%{"lang" => "fr", "columns" => 2, "panels" => panels}, overrides)

  test "the default layout is valid and shows the statements and the journal" do
    assert {:ok, default} = Layout.validate(Layout.default())
    assert Enum.map(default["panels"], & &1["type"]) == ["tcr", "bilan", "journal"]
  end

  test "a valid layout is normalized; unknown keys are dropped" do
    input =
      layout([panel(%{"type" => "grand_livre", "compte" => "411", "extra" => "x"})], %{"x" => 1})

    assert {:ok, out} = Layout.validate(input)
    refute Map.has_key?(out, "x")
    assert [%{"type" => "grand_livre", "compte" => "411"} = p] = out["panels"]
    refute Map.has_key?(p, "extra")
  end

  test "only allowlisted panels, fields and values are accepted" do
    for {bad, reason} <- [
          {layout([panel(%{"type" => "script"})]), {:panel, 0, :type}},
          {layout([panel(%{"type" => "grand_livre"})]), {:panel, 0, :compte}},
          {layout([panel(%{"compte" => "9"})]), {:panel, 0, :compte}},
          {layout([panel(%{"width" => "huge"})]), {:panel, 0, :width}},
          {layout([panel(%{"id" => "<b>"})]), {:panel, 0, :id}},
          {layout([panel(%{}), panel(%{})]), :duplicate_panel_ids},
          {layout([panel(%{"du" => "2026-02-30"})]), {:panel, 0, :du}},
          {layout([panel(%{"du" => "2026-05-01", "au" => "2026-04-01"})]), {:panel, 0, :window}},
          {layout([panel(%{"mois" => "2026-13"})]), {:panel, 0, :mois}},
          {layout([panel(%{"limit" => 500})]), {:panel, 0, :limit}},
          {layout([panel(%{"title" => String.duplicate("x", 81)})]), {:panel, 0, :title}},
          {layout([panel(%{"journal" => "<x>"})]), {:panel, 0, :journal}},
          {layout(for(i <- 1..9, do: panel(%{"id" => "p#{i}"}))), :too_many_panels},
          {layout([], %{"lang" => "de"}), :lang},
          {layout([], %{"columns" => 3}), :columns},
          {"nope", :not_a_layout}
        ],
        do: assert(Layout.validate(bad) == {:error, reason}, inspect(reason))
  end

  test "rendering gives display-ready tables in the layout's language" do
    {:ok, l} =
      Layout.validate(
        layout([
          panel(%{"id" => "j", "type" => "journal"}),
          panel(%{"id" => "g", "type" => "grand_livre", "compte" => "4", "width" => "half"}),
          panel(%{"id" => "t", "type" => "tcr", "width" => "half", "title" => "Résultat"}),
          panel(%{"id" => "b", "type" => "bilan"}),
          panel(%{"id" => "v", "type" => "tva", "mois" => "2026-02"}),
          panel(%{"id" => "bg", "type" => "balance"})
        ])
      )

    view = Layout.render(book(), l)
    assert view["lang"] == "fr" and view["dir"] == "ltr" and view["columns"] == 2
    assert Enum.map(view["panels"], & &1["id"]) == ~w(j g t b v bg)

    [j, g, t, _b, v, bg] = view["panels"]
    assert j["title"] == "Journal"
    assert t["title"] == "Résultat"
    assert Enum.any?(j["rows"], &("2 500 000,00 DA" in &1))
    assert hd(g["rows"]) |> Enum.member?("714 000,00 DA")
    # A wide table (grand livre: 8 columns) takes the full row even when asked for half:
    # half-width, it scrolls and hides its amounts (in RTL, the credit and balance first).
    assert g["width"] == "full"
    assert t["width"] == "half"

    # A bare class prefix is titled with its class name, never a dangling separator.
    refute String.ends_with?(g["title"], " · ")
    assert g["title"] =~ ScfHost.I18n.t(:fr, :class_4)
    assert Enum.any?(t["rows"], &("IX. Résultat net de l'exercice" in &1))
    assert Enum.any?(v["rows"], &("114 000,00 DA" in &1))
    assert bg["footer"] |> Enum.member?("3 214 000,00 DA")

    # Numeric columns are flagged, so the page can isolate them left-to-right.
    assert Enum.any?(j["columns"], & &1["numeric"])
    refute hd(j["columns"])["numeric"]
  end

  test "Arabic renders right-to-left with Western digits; English with English amounts" do
    {:ok, ar} = Layout.validate(layout([panel(%{"type" => "tcr"})], %{"lang" => "ar"}))
    view = Layout.render(book(), ar)
    assert view["dir"] == "rtl"
    [tcr] = view["panels"]
    assert Enum.any?(tcr["rows"], &("200 000,00 د.ج" in &1 or "600 000,00 د.ج" in &1))
    refute inspect(view) =~ ~r/[\x{0660}-\x{0669}]/u

    {:ok, en} = Layout.validate(layout([panel(%{"type" => "tcr"})], %{"lang" => "en"}))
    [tcr] = Layout.render(book(), en)["panels"]
    assert Enum.any?(tcr["rows"], &("DZD 600,000.00" in &1))
  end

  test "the journal panel is capped so a view always fits the wire's 512 KiB result" do
    {:ok, l} = Layout.validate(layout([panel(%{"limit" => 1})]))
    [j] = Layout.render(book(), l)["panels"]
    # One entry, rendered as its header row plus one row per line.
    assert j["truncated"] == true
    assert byte_size(Jason.encode!(Layout.render(book(), Layout.default()))) < 400_000
  end
end
