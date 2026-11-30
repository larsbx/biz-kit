defmodule ScfHost.HTML do
  @moduledoc """
  Server-rendered console in French, Arabic (right-to-left) or English; the
  language `l` is passed explicitly to every page. Every value is escaped;
  no secrets or authority fields in forms. Western digits throughout.
  """
  alias ScfCore.{Chart, Money}
  alias ScfHost.{I18n, Reports}

  @journals ~w(AC VE BQ CA OD)
  @blank_lines 8
  @nav [
    {"/journal", :nav_journal},
    {"/ecriture", :nav_entry},
    {"/balance", :nav_balance},
    {"/etats", :nav_statements},
    {"/tva", :nav_tva}
  ]

  def escape(v), do: v |> to_string() |> Plug.HTML.html_escape()
  defp t(l, key, bindings \\ []), do: escape(I18n.t(l, key, bindings))
  # The number is a left-to-right isolate, or right-to-left layout reorders
  # its digit groups; the Arabic sign stays in the surrounding flow.
  defp money(:ar, amount),
    do:
      "<bdi dir=\"ltr\">#{escape(String.replace_suffix(Money.format(amount, :ar), " د.ج", ""))}</bdi> د.ج"

  defp money(l, amount), do: "<bdi dir=\"ltr\">#{escape(Money.format(amount, l))}</bdi>"

  @doc "A full page; `path` is the current path, for the language links."
  def page(l, title_key, body, entity, path) do
    "<!doctype html><html lang=\"#{l}\" dir=\"#{I18n.dir(l)}\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" <>
      "<title>#{t(l, title_key)} · #{t(l, :app)}</title><style>#{css()}</style><body><nav><strong>SCF · <bdi>#{escape(entity)}</bdi></strong>" <>
      Enum.map_join(@nav, fn {href, key} -> "<a href=\"#{href}\">#{t(l, key)}</a>" end) <>
      "<span class=langs>" <>
      Enum.map_join(I18n.locales(), fn code ->
        current = if code == l, do: " aria-current=\"true\"", else: ""

        "<a href=\"#{escape(path)}?lang=#{code}\" lang=\"#{code}\"#{current}><bdi>#{I18n.name(code)}</bdi></a>"
      end) <>
      "</span></nav><main><h1>#{t(l, title_key)}</h1>" <>
      body <>
      "</main><footer><p>#{t(l, :footer)}</p><form method=\"post\" action=\"/logout\">#{csrf()}<button>#{t(l, :sign_out)}</button></form></footer></body></html>"
  end

  # Logical properties: one stylesheet for left-to-right and right-to-left.
  defp css,
    do:
      "body{font:16px system-ui,'Noto Sans Arabic','Segoe UI',sans-serif;max-width:1100px;margin:1.5rem auto;padding:0 1rem;color:#18232b;background:#fafafa}" <>
        "nav a{margin-inline-start:1rem}.langs{display:inline-flex;gap:1rem;margin-inline-start:1.5rem}.langs a{margin:0}.langs a[aria-current]{font-weight:600;text-decoration:none}" <>
        "section,form.card{background:#fff;border:1px solid #d8dfe3;padding:1rem;margin:1rem 0}" <>
        "table{width:100%;border-collapse:collapse;margin:1rem 0}td,th{padding:.4rem .5rem;border-bottom:1px solid #e3e7ea;text-align:start;vertical-align:top}" <>
        "td.n,th.n{text-align:end;font-variant-numeric:tabular-nums;white-space:nowrap}tfoot td{font-weight:600}" <>
        "input,select,button{font:inherit;padding:.35rem;max-width:100%;box-sizing:border-box}label{display:inline-block;margin-block:.4rem;margin-inline-end:1rem}" <>
        ".error{border-inline-start:4px solid #a33;padding:.6rem 1rem;background:#fff}.muted{color:#5b6770}details{margin:.3rem 0}" <>
        "@media(max-width:700px){table{display:block;overflow-x:auto}}"

  def csrf, do: hidden("_csrf_token", Plug.CSRFProtection.get_csrf_token())

  defp hidden(name, value),
    do: "<input type=\"hidden\" name=\"#{escape(name)}\" value=\"#{escape(value)}\">"

  def error(l, reason), do: "<p class=\"error\">#{escape(I18n.message(l, reason))}</p>"

  def refused(l, reason, back),
    do: error(l, reason) <> "<p><a href=\"#{escape(back)}\">#{t(l, :back)}</a></p>"

  def login(l, error \\ nil),
    do:
      ((error && error(l, error)) || "") <>
        "<form class=\"card\" method=\"post\" action=\"/login\">#{csrf()}<label>#{t(l, :token_label)} " <>
        "<input type=\"password\" name=\"token\" required autocomplete=\"current-password\" dir=\"ltr\"></label><button>#{t(l, :sign_in)}</button></form>"

  # -- journal ------------------------------------------------------------------

  def journal(l, rows, command_id, open_year) do
    if rows == [] do
      "<p class=\"muted\">#{t(l, :journal_empty)} <a href=\"/ecriture\">#{t(l, :journal_first)}</a>.</p>"
    else
      "<table><thead><tr>" <>
        Enum.map_join(
          ~w(col_number col_date col_journal col_piece col_label_account)a,
          &"<th>#{t(l, &1)}</th>"
        ) <>
        "<th class=n>#{t(l, :col_debit)}</th><th class=n>#{t(l, :col_credit)}</th></tr></thead><tbody>" <>
        Enum.map_join(rows, &journal_row(l, &1, command_id, open_year)) <> "</tbody></table>"
    end
  end

  defp journal_row(l, r, command_id, open_year) do
    note =
      if r.reverses,
        do: " <span class=muted>(#{t(l, :reverses_note, n: r.reverses)})</span>",
        else: ""

    "<tr><td>#{r.sequence}</td><td><bdi>#{I18n.date(l, r.date)}</bdi></td><td>#{escape(r.journal)}</td><td>#{piece_link(r)}</td>" <>
      "<td><strong>#{escape(r.label)}</strong>#{note}#{reverse_form(l, r, command_id, open_year)}</td><td></td><td></td></tr>" <>
      Enum.map_join(r.lines, fn {side, a, m} ->
        {d, c} = if side == :debit, do: {money(l, m), ""}, else: {"", money(l, m)}

        "<tr><td></td><td></td><td></td><td></td><td><bdi>#{escape(a)}</bdi> · <bdi lang=\"fr\">#{escape(Chart.label(a))}</bdi></td><td class=n>#{d}</td><td class=n>#{c}</td></tr>"
      end)
  end

  defp piece_link(%{document: hex, piece: piece}) when is_binary(hex),
    do: "<a href=\"/pieces/#{hex}\"><bdi>#{escape(piece)}</bdi></a>"

  defp piece_link(r), do: "<bdi>#{escape(r.piece)}</bdi>"

  defp reverse_form(_, %{reversible: false}, _, _), do: ""

  defp reverse_form(l, r, command_id, open_year),
    do:
      "<details><summary>#{t(l, :reverse)}</summary><form method=\"post\" action=\"/journal/#{r.sequence}/contrepasser\" enctype=\"multipart/form-data\">" <>
        csrf() <>
        hidden("command_id", "#{command_id}-r#{r.sequence}") <>
        "<label>#{t(l, :col_date)} <input type=\"date\" name=\"date\" value=\"#{Reports.reversal_date(r, open_year)}\" required></label>" <>
        document_fields(l) <>
        "<button>#{t(l, :reverse_button, n: r.sequence)}</button></form></details>"

  defp document_fields(l),
    do:
      "<label>#{t(l, :piece_label)} <input name=\"piece\" required maxlength=\"128\"></label>" <>
        "<label>#{t(l, :file_label)} <input type=\"file\" name=\"document\" required></label>"

  # -- saisie -------------------------------------------------------------------

  def entry_form(l, command_id, params \\ %{}) do
    rows = if is_map(params["lines"]), do: params["lines"], else: %{}
    text = fn map, key -> if is_binary(map[key]), do: map[key], else: "" end

    "<form class=\"card\" method=\"post\" action=\"/ecriture\" enctype=\"multipart/form-data\">" <>
      csrf() <>
      hidden("command_id", command_id) <>
      "<label>#{t(l, :field_journal)} <select name=\"journal\">" <>
      Enum.map_join(@journals, fn code ->
        selected = if params["journal"] == code, do: " selected", else: ""

        "<option value=\"#{code}\"#{selected}>#{code} · #{t(l, :"journal_#{String.downcase(code)}")}</option>"
      end) <>
      "</select></label><label>#{t(l, :col_date)} <input type=\"date\" name=\"date\" required value=\"#{escape(text.(params, "date"))}\"></label>" <>
      "<label>#{t(l, :field_label)} <input name=\"label\" maxlength=\"256\" dir=\"auto\" value=\"#{escape(text.(params, "label"))}\"></label><br>" <>
      document_fields(l) <>
      "<table><thead><tr><th>#{t(l, :col_account)}</th><th class=n>#{t(l, :col_amount_debit)}</th><th class=n>#{t(l, :col_amount_credit)}</th></tr></thead><tbody>" <>
      Enum.map_join(0..(@blank_lines - 1), fn i ->
        row = if is_map(rows[Integer.to_string(i)]), do: rows[Integer.to_string(i)], else: %{}

        cell = fn field ->
          "<input name=\"lines[#{i}][#{field}]\" value=\"#{escape(text.(row, field))}\" inputmode=\"decimal\" dir=\"ltr\">"
        end

        "<tr><td><input name=\"lines[#{i}][account]\" list=\"comptes\" value=\"#{escape(text.(row, "account"))}\" pattern=\"[1-7][0-9]{1,7}\" dir=\"ltr\"></td><td class=n>#{cell.("debit")}</td><td class=n>#{cell.("credit")}</td></tr>"
      end) <>
      "</tbody></table><datalist id=\"comptes\">" <>
      Enum.map_join(Enum.sort(Chart.accounts()), fn {n, label} ->
        "<option value=\"#{n}\">#{escape(label)}</option>"
      end) <>
      "</datalist><button>#{t(l, :save_entry)}</button><p class=muted>#{t(l, :entry_hint)} #{t(l, :accounts_note)}</p></form>"
  end

  # -- états ----------------------------------------------------------------------

  def window_form(l, action, from: from, to: to),
    do:
      "<form method=\"get\" action=\"#{action}\"><label>#{t(l, :from)} <input type=\"date\" name=\"du\" value=\"#{from}\"></label>" <>
        "<label>#{t(l, :to)} <input type=\"date\" name=\"au\" value=\"#{to}\"></label><button>#{t(l, :show)}</button></form>"

  def balance(l, s) do
    tb = s.trial_balance

    window_form(l, "/balance", s.window) <>
      "<table><thead><tr><th>#{t(l, :col_account)}</th><th>#{t(l, :col_name)}</th>" <>
      Enum.map_join(
        ~w(col_moves_debit col_moves_credit col_balance_debit col_balance_credit)a,
        &"<th class=n>#{t(l, &1)}</th>"
      ) <>
      "</tr></thead><tbody>" <>
      Enum.map_join(tb.rows, fn r ->
        "<tr><td><bdi>#{escape(r.account)}</bdi></td><td lang=\"fr\">#{escape(r.label)}</td><td class=n>#{money(l, r.debit)}</td><td class=n>#{money(l, r.credit)}</td>" <>
          "<td class=n>#{if r.balance > 0, do: money(l, r.balance)}</td><td class=n>#{if r.balance < 0, do: money(l, -r.balance)}</td></tr>"
      end) <>
      "</tbody><tfoot><tr><td colspan=2>#{t(l, :totals)}</td><td class=n>#{money(l, tb.total_debit)}</td><td class=n>#{money(l, tb.total_credit)}</td><td></td><td></td></tr></tfoot></table>" <>
      "<p class=muted>#{t(l, :accounts_note)}</p>"
  end

  @tcr ~w(production consommation valeur_ajoutee ebe resultat_operationnel resultat_financier
          resultat_ordinaire_avant_impots impots_sur_resultats resultat_extraordinaire resultat_net)a

  def statements(l, s, close_command_id, open_year) do
    b = s.bilan

    window_form(l, "/etats", s.window) <>
      "<section><h2>#{t(l, :tcr)}</h2><table><tbody>" <>
      Enum.map_join(@tcr, &row(t(l, :"tcr_#{&1}"), money(l, s.tcr[&1]))) <>
      "</tbody></table></section><section><h2>#{t(l, :bilan_at, date: I18n.date(l, s.window[:to]))}</h2><table><tbody>" <>
      row(t(l, :actif_non_courant), money(l, b.actif.non_courant)) <>
      row(t(l, :actif_courant), money(l, b.actif.courant)) <>
      row("<strong>#{t(l, :total_actif)}</strong>", money(l, b.total_actif)) <>
      row(
        t(l, :capitaux_propres, result: I18n.amount(l, b.resultat)),
        money(l, b.passif.capitaux_propres)
      ) <>
      row(t(l, :passif_non_courant), money(l, b.passif.non_courant)) <>
      row(t(l, :passif_courant), money(l, b.passif.courant)) <>
      row("<strong>#{t(l, :total_passif)}</strong>", money(l, b.total_passif)) <>
      "</tbody></table></section>" <> close_form(l, close_command_id, open_year)
  end

  defp row(label, amount), do: "<tr><td>#{label}</td><td class=n>#{amount}</td></tr>"

  defp close_form(l, command_id, year),
    do:
      "<form class=\"card\" method=\"post\" action=\"/cloture\" enctype=\"multipart/form-data\"><h2>#{t(l, :close_title, year: year)}</h2>" <>
        csrf() <>
        hidden("command_id", command_id) <>
        hidden("through", "#{year}-12-31") <>
        document_fields(l) <>
        "<button>#{t(l, :close_button, year: year)}</button><p class=muted>#{t(l, :close_warning, year: year)}</p></form>"

  def tva(l, s) do
    [from: from, to: to] = s.window
    g = s.g50

    "<form method=\"get\" action=\"/tva\"><label>#{t(l, :month)} <input type=\"month\" name=\"mois\" value=\"#{Calendar.strftime(from, "%Y-%m")}\"></label><button>#{t(l, :show)}</button></form>" <>
      "<section><h2>#{t(l, :tva_position, from: I18n.date(l, from), to: I18n.date(l, to))}</h2><table><tbody>" <>
      row(t(l, :tva_collectee), money(l, g.collectee)) <>
      row(t(l, :tva_deductible), money(l, g.deductible)) <>
      row("<strong>#{t(l, :tva_due)}</strong>", money(l, g.due)) <>
      row(t(l, :tva_credit), money(l, g.credit)) <>
      "</tbody></table><p class=muted>#{t(l, :tva_note)}</p></section>"
  end
end
