defmodule ScfHost.Layout do
  @moduledoc """
  The accountant's view as data: a language, a grid of one or two columns,
  and up to eight panels, each an allowlisted report over the book (journal,
  grand livre, balance, TCR, bilan, TVA) with its own window and filters.

  The layout is the only thing the HTML Clay page saves, and the only thing
  the assistant may change (through `set_layout`). Everything goes through
  `validate/1`: unknown panel types, fields or values are refused, never
  rendered. `render/2` turns a valid layout into display-ready tables
  (titles, columns, formatted cells) using `ScfHost.Reports`, `ScfCore.Money`
  and `ScfHost.I18n`, so the page is a plain table renderer and no figure is
  ever produced by the model.
  """
  alias ScfCore.{Chart, Money}
  alias ScfHost.{I18n, Reports}

  @types ~w(journal grand_livre balance tcr bilan tva)
  @fields ~w(id type title width du au mois compte journal limit)
  @max_panels 8
  @default_limit 50
  @max_half_columns 5
  @max_limit 200

  @tcr ~w(production consommation valeur_ajoutee ebe resultat_operationnel resultat_financier
          resultat_ordinaire_avant_impots impots_sur_resultats resultat_extraordinaire resultat_net)a

  def types, do: @types

  def default,
    do: %{
      "lang" => "fr",
      "columns" => 2,
      "panels" => [
        blank(%{"id" => "resultat", "type" => "tcr", "width" => "half"}),
        blank(%{"id" => "bilan", "type" => "bilan", "width" => "half"}),
        blank(%{"id" => "journal", "type" => "journal", "width" => "full"})
      ]
    }

  defp blank(panel), do: Map.merge(Map.new(@fields, &{&1, nil}), panel)

  @doc "The JSON schema of a layout, for the assistant's `set_layout` tool (strict)."
  def schema do
    nullable = fn type, extra -> Map.merge(%{"type" => [type, "null"]}, extra) end
    date = %{"pattern" => "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"}

    panel = %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => @fields,
      "properties" => %{
        "id" => %{
          "type" => "string",
          "pattern" => "^[a-z0-9][a-z0-9-]{0,31}$",
          "description" => "Stable id; keep a panel's id when only its settings change"
        },
        "type" => %{
          "type" => "string",
          "enum" => @types,
          "description" =>
            "journal (entries), grand_livre (one account or class, needs compte), balance (balance générale), tcr (compte de résultat), bilan, tva (G50 TVA position)"
        },
        "title" =>
          nullable.("string", %{"maxLength" => 80, "description" => "null: the standard title"}),
        "width" => %{"type" => "string", "enum" => ["full", "half"]},
        "du" =>
          nullable.(
            "string",
            Map.put(date, "description", "Window start (ISO date); null: open exercice")
          ),
        "au" =>
          nullable.(
            "string",
            Map.put(date, "description", "Window end (ISO date); for bilan, the date")
          ),
        "mois" =>
          nullable.("string", %{
            "pattern" => "^[0-9]{4}-[0-9]{2}$",
            "description" => "A month instead of du/au"
          }),
        "compte" =>
          nullable.("string", %{
            "pattern" => "^[1-7][0-9]{0,7}$",
            "description" => "Account or class prefix (grand_livre)"
          }),
        "journal" =>
          nullable.("string", %{
            "pattern" => "^[A-Za-z]{2,4}$",
            "description" => "Journal code filter (journal panel)"
          }),
        "limit" =>
          nullable.("integer", %{
            "minimum" => 1,
            "maximum" => @max_limit,
            "description" => "Max entries (journal); default 50"
          })
      }
    }

    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["lang", "columns", "panels"],
      "properties" => %{
        "lang" => %{
          "type" => "string",
          "enum" => ["fr", "ar", "en"],
          "description" => "View language (ar is right-to-left)"
        },
        "columns" => %{
          "type" => "integer",
          "enum" => [1, 2],
          "description" => "Grid columns; half panels pair up when 2"
        },
        "panels" => %{"type" => "array", "maxItems" => @max_panels, "items" => panel}
      }
    }
  end

  # -- validation ---------------------------------------------------------------------

  @doc "A normalized layout, or the first violation found."
  def validate(%{"lang" => lang, "columns" => columns, "panels" => panels})
      when is_list(panels) do
    with :ok <- check(lang in ~w(fr ar en), :lang),
         :ok <- check(columns in [1, 2], :columns),
         :ok <- check(length(panels) <= @max_panels, :too_many_panels),
         {:ok, panels} <- panels(panels),
         :ok <- check(unique?(panels), :duplicate_panel_ids) do
      {:ok, %{"lang" => lang, "columns" => columns, "panels" => panels}}
    end
  end

  def validate(_), do: {:error, :not_a_layout}

  defp panels(panels) do
    panels
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {p, i}, {:ok, acc} ->
      case panel(p) do
        {:ok, p} -> {:cont, {:ok, [p | acc]}}
        {:error, field} -> {:halt, {:error, {:panel, i, field}}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp panel(%{} = p) do
    p = blank(Map.take(p, @fields))

    with :ok <- field(p["id"], &(is_binary(&1) and &1 =~ ~r/\A[a-z0-9][a-z0-9-]{0,31}\z/), :id),
         :ok <- field(p["type"], &(&1 in @types), :type),
         :ok <- field(p["width"], &(&1 in ~w(full half)), :width),
         :ok <- optional(p["title"], &(is_binary(&1) and String.length(&1) <= 80), :title),
         :ok <- optional(p["du"], &date?/1, :du),
         :ok <- optional(p["au"], &date?/1, :au),
         :ok <- optional(p["mois"], &month?/1, :mois),
         :ok <- optional(p["journal"], &(is_binary(&1) and &1 =~ ~r/\A[A-Za-z]{2,4}\z/), :journal),
         :ok <- optional(p["limit"], &(is_integer(&1) and &1 in 1..@max_limit), :limit),
         :ok <- optional(p["compte"], &(Reports.account_prefix(&1) == &1), :compte),
         :ok <- check(p["type"] != "grand_livre" or p["compte"] != nil, :compte),
         :ok <- check(ordered?(p["du"], p["au"]), :window) do
      {:ok, p}
    end
  end

  defp panel(_), do: {:error, :type}

  defp field(v, ok?, name), do: check(ok?.(v), name)
  defp optional(nil, _, _), do: :ok
  defp optional(v, ok?, name), do: field(v, ok?, name)
  defp check(true, _), do: :ok
  defp check(false, reason), do: {:error, reason}
  defp unique?(panels), do: panels |> Enum.map(& &1["id"]) |> then(&(&1 == Enum.uniq(&1)))
  defp date?(v), do: is_binary(v) and match?({:ok, _}, Date.from_iso8601(v))
  defp month?(v), do: is_binary(v) and v =~ ~r/\A[0-9]{4}-[0-9]{2}\z/ and date?(v <> "-01")
  defp ordered?(du, au) when is_binary(du) and is_binary(au), do: du <= au
  defp ordered?(_, _), do: true

  # -- rendering ----------------------------------------------------------------------

  @doc "Display-ready tables for a validated layout (see `validate/1`)."
  def render(book, %{"lang" => lang, "columns" => columns, "panels" => panels}) do
    l = I18n.parse(lang)

    %{
      "lang" => lang,
      "dir" => I18n.dir(l),
      "columns" => columns,
      "panels" => Enum.map(panels, &panel_view(book, l, &1))
    }
  end

  defp panel_view(book, l, p) do
    params = for k <- ~w(du au mois compte journal), is_binary(p[k]), into: %{}, do: {k, p[k]}
    view = table(p["type"], book, l, params, p["limit"] || @default_limit)

    Map.merge(view, %{
      "id" => p["id"],
      "type" => p["type"],
      # Wide tables span the row: half-width they scroll and hide their amounts.
      "width" => if(length(view["columns"]) > @max_half_columns, do: "full", else: p["width"]),
      "title" => p["title"] || view["title"]
    })
  end

  defp table("journal", book, l, params, limit) do
    entries = Reports.journal(book, params)

    rows =
      for e <- Enum.take(entries, limit), {side, a, m} <- e.lines do
        {d, c} = if side == :debit, do: {money(l, m), ""}, else: {"", money(l, m)}
        [I18n.date(l, e.date), "#{e.sequence}", e.journal, e.piece, e.label, account(a), d, c]
      end

    %{
      "title" => I18n.t(l, :title_journal),
      "columns" =>
        cols(l,
          col_date: false,
          col_number: false,
          col_journal: false,
          col_piece: false,
          col_name: false,
          col_account: false,
          col_debit: true,
          col_credit: true
        ),
      "rows" => rows,
      "footer" => nil,
      "truncated" => length(entries) > limit,
      "note" => window_note(l, Reports.window(params, book.open_year))
    }
  end

  defp table("grand_livre", book, l, params, _) do
    g = Reports.grand_livre(book, params)

    rows =
      for r <- g.lines,
          do: [
            I18n.date(l, r.date),
            "#{r.sequence}",
            r.piece,
            r.label,
            r.account,
            blank_zero(l, r.debit),
            blank_zero(l, r.credit),
            money(l, r.balance)
          ]

    %{
      "title" => I18n.t(l, :title_grand_livre) <> " · " <> account(l, g.account),
      "columns" =>
        cols(l,
          col_date: false,
          col_number: false,
          col_piece: false,
          col_name: false,
          col_account: false,
          col_debit: true,
          col_credit: true,
          col_running_balance: true
        ),
      "rows" => rows,
      "footer" => [
        I18n.t(l, :totals),
        "",
        "",
        "",
        "",
        money(l, g.total_debit),
        money(l, g.total_credit),
        money(l, g.closing)
      ],
      "truncated" => false,
      "note" =>
        I18n.t(l, :brought_forward) <>
          " " <> money(l, g.opening) <> " · " <> window_note(l, g.window)
    }
  end

  defp table("balance", book, l, params, _) do
    s = Reports.statements(book, params)
    tb = s.trial_balance

    rows =
      for r <- tb.rows,
          do: [
            r.account,
            r.label,
            money(l, r.debit),
            money(l, r.credit),
            if(r.balance > 0, do: money(l, r.balance), else: ""),
            if(r.balance < 0, do: money(l, -r.balance), else: "")
          ]

    %{
      "title" => I18n.t(l, :title_balance),
      "columns" =>
        cols(l,
          col_account: false,
          col_name: false,
          col_moves_debit: true,
          col_moves_credit: true,
          col_balance_debit: true,
          col_balance_credit: true
        ),
      "rows" => rows,
      "footer" => [
        I18n.t(l, :totals),
        "",
        money(l, tb.total_debit),
        money(l, tb.total_credit),
        "",
        ""
      ],
      "truncated" => false,
      "note" => window_note(l, s.window)
    }
  end

  defp table("tcr", book, l, params, _) do
    s = Reports.statements(book, params)

    %{
      "title" => I18n.t(l, :tcr),
      "columns" => [%{"label" => "", "numeric" => false}, %{"label" => "", "numeric" => true}],
      "rows" => for(k <- @tcr, do: [I18n.t(l, :"tcr_#{k}"), money(l, s.tcr[k])]),
      "footer" => nil,
      "truncated" => false,
      "note" => window_note(l, s.window)
    }
  end

  defp table("bilan", book, l, params, _) do
    s = Reports.statements(book, params)
    b = s.bilan

    rows = [
      [I18n.t(l, :actif_non_courant), money(l, b.actif.non_courant)],
      [I18n.t(l, :actif_courant), money(l, b.actif.courant)],
      [I18n.t(l, :total_actif), money(l, b.total_actif)],
      [
        I18n.t(l, :capitaux_propres, result: I18n.amount(l, b.resultat)),
        money(l, b.passif.capitaux_propres)
      ],
      [I18n.t(l, :passif_non_courant), money(l, b.passif.non_courant)],
      [I18n.t(l, :passif_courant), money(l, b.passif.courant)],
      [I18n.t(l, :total_passif), money(l, b.total_passif)]
    ]

    %{
      "title" => I18n.t(l, :bilan_at, date: I18n.date(l, s.window[:to])),
      "columns" => [%{"label" => "", "numeric" => false}, %{"label" => "", "numeric" => true}],
      "rows" => rows,
      "footer" => nil,
      "truncated" => false,
      "note" => nil
    }
  end

  defp table("tva", book, l, params, _) do
    s = Reports.statements(book, params)
    g = s.g50
    [from: from, to: to] = s.window

    %{
      "title" => I18n.t(l, :tva_position, from: I18n.date(l, from), to: I18n.date(l, to)),
      "columns" => [%{"label" => "", "numeric" => false}, %{"label" => "", "numeric" => true}],
      "rows" => [
        [I18n.t(l, :tva_collectee), money(l, g.collectee)],
        [I18n.t(l, :tva_deductible), money(l, g.deductible)],
        [I18n.t(l, :tva_due), money(l, g.due)],
        [I18n.t(l, :tva_credit), money(l, g.credit)]
      ],
      "footer" => nil,
      "truncated" => false,
      "note" => I18n.t(l, :tva_note)
    }
  end

  defp cols(l, specs),
    do: for({key, numeric} <- specs, do: %{"label" => I18n.t(l, key), "numeric" => numeric})

  defp money(l, centimes), do: Money.format(centimes, l)
  defp blank_zero(_, 0), do: ""
  defp blank_zero(l, m), do: money(l, m)
  defp account(a), do: account(:fr, a)

  # A class (one digit) is named by its translated class; an account by its SCF libellé.
  defp account(l, <<c>> = a) when c in ?1..?7, do: I18n.t(l, :"class_#{a}")
  defp account(_, a), do: Enum.join(Enum.reject([a, Chart.label(a)], &is_nil/1), " · ")

  defp window_note(l, from: from, to: to),
    do:
      I18n.t(l, :from) <>
        " " <> I18n.date(l, from) <> " " <> I18n.t(l, :to) <> " " <> I18n.date(l, to)
end
