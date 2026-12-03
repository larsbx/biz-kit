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
    {"/grand-livre", :nav_grand_livre},
    {"/balance", :nav_balance},
    {"/etats", :nav_statements},
    {"/tva", :nav_tva},
    {"/recettes", :nav_invoices},
    {"/plan-comptable", :nav_chart}
  ]
  # A grant this close to expiry is flagged on every page.
  @grant_warning_ms 7 * 86_400_000

  def escape(v), do: v |> to_string() |> Plug.HTML.html_escape()
  defp t(l, key, bindings \\ []), do: escape(I18n.t(l, key, bindings))
  # The number is a left-to-right isolate, or right-to-left layout reorders
  # its digit groups; the Arabic sign stays in the surrounding flow.
  defp money(:ar, amount),
    do:
      "<bdi dir=\"ltr\">#{escape(String.replace_suffix(Money.format(amount, :ar), " د.ج", ""))}</bdi> د.ج"

  defp money(l, amount), do: "<bdi dir=\"ltr\">#{escape(Money.format(amount, l))}</bdi>"

  # A signed débit − crédit balance as an amount and its side.
  defp side_amount(_l, 0), do: "—"
  defp side_amount(l, s) when s > 0, do: "#{money(l, s)} #{t(l, :side_debit)}"
  defp side_amount(l, s), do: "#{money(l, -s)} #{t(l, :side_credit)}"

  defp date(l, d), do: "<bdi>#{escape(I18n.date(l, d))}</bdi>"
  defp entry_link(n), do: "<a href=\"/journal#e#{n}\">#{n}</a>"

  # A translated note whose entry number `n` (an integer) links to its row:
  # the text is escaped first, then the marked number becomes the link.
  defp linked(l, key, n) when is_integer(n),
    do: Regex.replace(~r/\x{0}(\d+)/u, t(l, key, n: "\u0000#{n}"), fn _, d -> entry_link(d) end)

  defp account_link(a),
    do: "<a href=\"/grand-livre?compte=#{escape(a)}\"><bdi>#{escape(a)}</bdi></a>"

  @doc """
  A full page; `path` is the current path, for the language links. `status`
  is the book's standing (`Reports.status/1` plus `now_ms`), or nil before
  sign-in.
  """
  def page(l, title_key, body, status, path) do
    entity = if is_map(status), do: status.entity_id, else: "—"

    "<!doctype html><html lang=\"#{l}\" dir=\"#{I18n.dir(l)}\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" <>
      "<title>#{t(l, title_key)} · #{t(l, :app)}</title><style>#{css()}</style><body><nav><strong>SCF · <bdi>#{escape(entity)}</bdi></strong>" <>
      Enum.map_join(@nav, fn {href, key} ->
        current = if href == path, do: " aria-current=\"page\"", else: ""
        "<a href=\"#{href}\"#{current}>#{t(l, key)}</a>"
      end) <>
      "<span class=langs>" <>
      Enum.map_join(I18n.locales(), fn code ->
        current = if code == l, do: " aria-current=\"true\"", else: ""

        "<a href=\"#{escape(path)}?lang=#{code}\" lang=\"#{code}\"#{current}><bdi>#{I18n.name(code)}</bdi></a>"
      end) <>
      "</span></nav>" <>
      status_strip(l, status) <>
      "<main><h1>#{t(l, title_key)}</h1>" <>
      body <>
      "</main><footer><p>#{t(l, :footer)}</p><form method=\"post\" action=\"/logout\">#{csrf()}<button>#{t(l, :sign_out)}</button></form></footer></body></html>"
  end

  defp status_strip(_l, nil), do: ""

  defp status_strip(l, s) do
    closed =
      case s.closed_through do
        nil -> t(l, :status_never_closed)
        d -> t(l, :status_closed_through, date: I18n.date(l, d))
      end

    accountant =
      case s.accountant do
        %{
          accountant_id: id,
          grant_version: v,
          expires_at_ms: grant,
          session_expires_at_ms: session
        } ->
          warn = if grant - s.now_ms < @grant_warning_ms, do: " class=warn", else: ""

          " · " <>
            t(l, :status_accountant, accountant: id, version: v) <>
            " · <span#{warn}>#{t(l, :status_grant_until, at: I18n.datetime(l, Reports.local_datetime(grant)))}</span>" <>
            " · " <>
            t(l, :status_session_until, at: I18n.time(l, Reports.local_datetime(session)))

        _ ->
          ""
      end

    "<p class=status>" <>
      t(l, :status_open_year, year: s.open_year) <>
      " · " <>
      t(l, :status_first_year, year: s.first_year) <>
      " · " <> closed <> accountant <> "</p>"
  end

  # Logical properties: one stylesheet for left-to-right and right-to-left.
  defp css,
    do:
      "body{font:16px system-ui,'Noto Sans Arabic','Segoe UI',sans-serif;max-width:1100px;margin:1.5rem auto;padding:0 1rem;color:#18232b;background:#fafafa}" <>
        "nav a{margin-inline-start:1rem}nav a[aria-current=page]{font-weight:600}.langs{display:inline-flex;gap:1rem;margin-inline-start:1.5rem}.langs a{margin:0}.langs a[aria-current]{font-weight:600;text-decoration:none}" <>
        ".status{font-size:.9rem;color:#3d4a53;border-block:1px solid #d8dfe3;padding:.4rem 0;margin:.8rem 0}.warn{color:#a33;font-weight:600}" <>
        "section,form.card{background:#fff;border:1px solid #d8dfe3;padding:1rem;margin:1rem 0}" <>
        "table{width:100%;border-collapse:collapse;margin:1rem 0}td,th{padding:.4rem .5rem;border-bottom:1px solid #e3e7ea;text-align:start;vertical-align:top}" <>
        "td.n,th.n{text-align:end;font-variant-numeric:tabular-nums;white-space:nowrap}tfoot td{font-weight:600}td table{margin:.2rem 0}" <>
        ".badge{display:inline-block;font-size:.8rem;padding:0 .4rem;border:1px solid #b7c2c9;border-radius:.3rem;margin-inline-end:.4rem}" <>
        "input,select,button{font:inherit;padding:.35rem;max-width:100%;box-sizing:border-box}label{display:inline-block;margin-block:.4rem;margin-inline-end:1rem}" <>
        ".error{border-inline-start:4px solid #a33;padding:.6rem 1rem;background:#fff}.muted{color:#5b6770}details{margin:.3rem 0}" <>
        "@media(max-width:700px){table{display:block;overflow-x:auto}nav a{display:inline-block;margin-block:.2rem}}"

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
        "<input type=\"password\" name=\"token\" required autocomplete=\"one-time-code\" dir=\"ltr\"></label><button>#{t(l, :sign_in)}</button></form>"

  # -- journal ------------------------------------------------------------------

  @doc "The journal's filter: a du/au window and a journal code."
  def journal_filter(l, params, codes) do
    value = fn key -> if is_binary(params[key]), do: escape(params[key]), else: "" end
    chosen = Reports.journal_code(params["journal"])

    "<form method=\"get\" action=\"/journal\"><label>#{t(l, :from)} <input type=\"date\" name=\"du\" value=\"#{value.("du")}\"></label>" <>
      "<label>#{t(l, :to)} <input type=\"date\" name=\"au\" value=\"#{value.("au")}\"></label>" <>
      "<label>#{t(l, :field_journal)} <select name=\"journal\"><option value=\"\">#{t(l, :all_journals)}</option>" <>
      Enum.map_join(codes, fn code ->
        selected = if code == chosen, do: " selected", else: ""
        "<option value=\"#{escape(code)}\"#{selected}>#{escape(code)}</option>"
      end) <>
      "</select></label><button>#{t(l, :show)}</button></form>"
  end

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
    notes =
      [
        r.reverses && linked(l, :reverses_note, r.reverses),
        r.reversed_by && linked(l, :reversed_by_note, r.reversed_by),
        r.invoice && "<a href=\"/recettes\">#{t(l, :invoice_note, n: r.invoice)}</a>"
      ]
      |> Enum.reject(&(&1 in [nil, false]))
      |> Enum.map_join(&" <span class=muted>(#{&1})</span>")

    "<tr id=\"e#{r.sequence}\"><td>#{r.sequence}</td><td>#{date(l, r.date)}</td><td>#{escape(r.journal)}</td><td>#{piece_link(r)}</td>" <>
      "<td><span class=badge>#{t(l, :"kind_#{r.kind}")}</span><strong>#{escape(r.label)}</strong>#{notes}#{reverse_form(l, r, command_id, open_year)}</td>" <>
      "<td class=n>#{money(l, r.debit)}</td><td class=n>#{money(l, r.credit)}</td></tr>" <>
      Enum.map_join(r.lines, fn {side, a, m} ->
        {d, c} = if side == :debit, do: {money(l, m), ""}, else: {"", money(l, m)}

        "<tr><td></td><td></td><td></td><td></td><td>#{account_link(a)} · <bdi lang=\"fr\">#{escape(Chart.label(a))}</bdi></td><td class=n>#{d}</td><td class=n>#{c}</td></tr>"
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
      "<label>#{t(l, :field_journal)} <input name=\"journal\" list=\"journaux\" required pattern=\"[A-Za-z]{2,4}\" maxlength=\"4\" size=\"6\" dir=\"ltr\" value=\"#{escape(text.(params, "journal"))}\"></label>" <>
      "<datalist id=\"journaux\">" <>
      Enum.map_join(@journals, fn code ->
        "<option value=\"#{code}\">#{t(l, :"journal_#{String.downcase(code)}")}</option>"
      end) <>
      "</datalist><label>#{t(l, :col_date)} <input type=\"date\" name=\"date\" required value=\"#{escape(text.(params, "date"))}\"></label>" <>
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
      "</datalist><button>#{t(l, :save_entry)}</button><p class=muted>#{t(l, :entry_hint)} #{t(l, :journal_code_hint)} #{t(l, :accounts_note)} " <>
      "<a href=\"/tva#calc\">#{t(l, :tva_calc_link)}</a> · <a href=\"/plan-comptable\">#{t(l, :nav_chart)}</a></p></form>"
  end

  # -- grand livre, plan comptable --------------------------------------------------

  def grand_livre(l, g) do
    [from: from, to: to] = g.window

    "<form method=\"get\" action=\"/grand-livre\"><label>#{t(l, :col_account)} <input name=\"compte\" list=\"mouvementes\" required pattern=\"[1-7][0-9]{0,7}\" dir=\"ltr\" value=\"#{escape(g.account || "")}\"></label>" <>
      "<datalist id=\"mouvementes\">" <>
      Enum.map_join(g.accounts, fn {a, label} ->
        "<option value=\"#{escape(a)}\">#{escape(label)}</option>"
      end) <>
      "</datalist><label>#{t(l, :from)} <input type=\"date\" name=\"du\" value=\"#{from}\"></label>" <>
      "<label>#{t(l, :to)} <input type=\"date\" name=\"au\" value=\"#{to}\"></label><button>#{t(l, :show)}</button></form>" <>
      grand_livre_body(l, g)
  end

  defp grand_livre_body(l, %{account: nil, accounts: []}),
    do: "<p class=muted>#{t(l, :journal_empty)}</p>"

  defp grand_livre_body(l, %{account: nil, accounts: accounts}),
    do:
      "<p>#{t(l, :grand_livre_pick)}</p><ul>" <>
        Enum.map_join(accounts, fn {a, label} ->
          "<li>#{account_link(a)} · <bdi lang=\"fr\">#{escape(label)}</bdi></li>"
        end) <> "</ul>"

  defp grand_livre_body(l, g) do
    [from: from, to: to] = g.window

    "<section><h2><bdi>#{escape(g.account)}</bdi> · <bdi lang=\"fr\">#{escape(g.label || "")}</bdi></h2><table><thead><tr>" <>
      Enum.map_join(
        ~w(col_date col_number col_journal col_piece col_name col_account)a,
        &"<th>#{t(l, &1)}</th>"
      ) <>
      "<th class=n>#{t(l, :col_debit)}</th><th class=n>#{t(l, :col_credit)}</th><th class=n>#{t(l, :col_running_balance)}</th></tr></thead><tbody>" <>
      "<tr><td>#{date(l, from)}</td><td colspan=6>#{t(l, :brought_forward)}</td><td></td><td class=n>#{side_amount(l, g.opening)}</td></tr>" <>
      Enum.map_join(g.lines, fn r ->
        {d, c} = {r.debit > 0 && money(l, r.debit), r.credit > 0 && money(l, r.credit)}

        "<tr><td>#{date(l, r.date)}</td><td>#{entry_link(r.sequence)}</td><td>#{escape(r.journal)}</td><td><bdi>#{escape(r.piece)}</bdi></td>" <>
          "<td dir=auto>#{escape(r.label)}</td><td><bdi>#{escape(r.account)}</bdi></td><td class=n>#{d || ""}</td><td class=n>#{c || ""}</td><td class=n>#{side_amount(l, r.balance)}</td></tr>"
      end) <>
      "</tbody><tfoot><tr><td colspan=6>#{t(l, :totals_to, date: I18n.date(l, to))}</td><td class=n>#{money(l, g.total_debit)}</td><td class=n>#{money(l, g.total_credit)}</td><td class=n>#{side_amount(l, g.closing)}</td></tr></tfoot></table></section>" <>
      "<p class=muted>#{t(l, :grand_livre_note)}</p>"
  end

  def chart(l, classes) do
    Enum.map_join(classes, fn {class, rows} ->
      "<section><h2>#{t(l, :"class_#{class}")}</h2><table><thead><tr><th>#{t(l, :col_account)}</th><th>#{t(l, :col_name)}</th><th class=n>#{t(l, :col_balance)}</th></tr></thead><tbody>" <>
        Enum.map_join(rows, fn r ->
          number =
            if r.moved, do: account_link(r.account), else: "<bdi>#{escape(r.account)}</bdi>"

          indent =
            if byte_size(r.account) > 2, do: " style=\"padding-inline-start:1.5rem\"", else: ""

          "<tr><td#{indent}>#{number}</td><td lang=\"fr\">#{escape(r.label)}</td><td class=n>#{if r.moved, do: side_amount(l, r.balance), else: ""}</td></tr>"
        end) <> "</tbody></table></section>"
    end) <> "<p class=muted>#{t(l, :chart_note)} #{t(l, :accounts_note)}</p>"
  end

  # -- recettes -----------------------------------------------------------------

  def invoices(l, [], _, _),
    do: "<p class=muted>#{t(l, :invoices_empty)}</p><p class=muted>#{t(l, :invoices_note)}</p>"

  def invoices(l, rows, command_id, open_year) do
    "<table><thead><tr>" <>
      Enum.map_join(~w(col_number col_invoice col_member)a, &"<th>#{t(l, &1)}</th>") <>
      "<th class=n>#{t(l, :col_amount)}</th><th>#{t(l, :col_recognition)}</th></tr></thead><tbody>" <>
      Enum.map_join(rows, fn i ->
        status =
          case i.recognized_by do
            nil -> recognize_form(l, i, command_id, open_year)
            n -> linked(l, :recognized_by, n)
          end

        "<tr><td>#{i.sequence}</td><td><bdi>#{escape(i.invoice_id)}</bdi></td><td><bdi>#{escape(i.member_id || "")}</bdi></td>" <>
          "<td class=n>#{money(l, i.amount_minor)}</td><td>#{status}</td></tr>"
      end) <> "</tbody></table><p class=muted>#{t(l, :invoices_note)}</p>"
  end

  defp recognize_form(l, i, command_id, open_year),
    do:
      "<details><summary>#{t(l, :recognize)}</summary><form method=\"post\" action=\"/recettes/#{i.sequence}/comptabiliser\" enctype=\"multipart/form-data\">" <>
        csrf() <>
        hidden("command_id", "#{command_id}-f#{i.sequence}") <>
        "<label>#{t(l, :col_date)} <input type=\"date\" name=\"date\" min=\"#{open_year}-01-01\" max=\"#{open_year}-12-31\" required></label>" <>
        document_fields(l) <>
        "<button>#{t(l, :recognize_button, invoice: i.invoice_id)}</button></form></details>"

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
        "<tr><td>#{account_link(r.account)}</td><td lang=\"fr\">#{escape(r.label)}</td><td class=n>#{money(l, r.debit)}</td><td class=n>#{money(l, r.credit)}</td>" <>
          "<td class=n>#{if r.balance > 0, do: money(l, r.balance)}</td><td class=n>#{if r.balance < 0, do: money(l, -r.balance)}</td></tr>"
      end) <>
      "</tbody><tfoot><tr><td colspan=2>#{t(l, :totals)}</td><td class=n>#{money(l, tb.total_debit)}</td><td class=n>#{money(l, tb.total_credit)}</td><td></td><td></td></tr></tfoot></table>" <>
      "<p class=muted>#{t(l, :accounts_note)}</p>"
  end

  @tcr ~w(production consommation valeur_ajoutee ebe resultat_operationnel resultat_financier
          resultat_ordinaire_avant_impots impots_sur_resultats resultat_extraordinaire resultat_net)a

  def statements(l, s, close_command_id, open_year) do
    b = s.bilan
    detail = fn line -> bilan_detail(l, Map.get(s.bilan_detail, line, [])) end

    result_row =
      if b.resultat != 0,
        do: [%{account: nil, label: I18n.t(l, :result_line), amount: b.resultat}],
        else: []

    window_form(l, "/etats", s.window) <>
      "<section><h2>#{t(l, :tcr)}</h2><table><tbody>" <>
      Enum.map_join(@tcr, &row(t(l, :"tcr_#{&1}"), money(l, s.tcr[&1]))) <>
      "</tbody></table></section><section><h2>#{t(l, :bilan_at, date: I18n.date(l, s.window[:to]))}</h2><table><tbody>" <>
      row(t(l, :actif_non_courant), money(l, b.actif.non_courant)) <>
      detail.(:actif_non_courant) <>
      row(t(l, :actif_courant), money(l, b.actif.courant)) <>
      detail.(:actif_courant) <>
      row("<strong>#{t(l, :total_actif)}</strong>", money(l, b.total_actif)) <>
      row(
        t(l, :capitaux_propres, result: I18n.amount(l, b.resultat)),
        money(l, b.passif.capitaux_propres)
      ) <>
      bilan_detail(l, Map.get(s.bilan_detail, :capitaux_propres, []) ++ result_row) <>
      row(t(l, :passif_non_courant), money(l, b.passif.non_courant)) <>
      detail.(:passif_non_courant) <>
      row(t(l, :passif_courant), money(l, b.passif.courant)) <>
      detail.(:passif_courant) <>
      row("<strong>#{t(l, :total_passif)}</strong>", money(l, b.total_passif)) <>
      "</tbody></table></section>" <> close_form(l, close_command_id, open_year)
  end

  defp row(label, amount), do: "<tr><td>#{label}</td><td class=n>#{amount}</td></tr>"

  defp bilan_detail(_l, []), do: ""

  defp bilan_detail(l, rows),
    do:
      "<tr><td colspan=2><details><summary class=muted>#{t(l, :bilan_accounts, n: length(rows))}</summary><table><tbody>" <>
        Enum.map_join(rows, fn r ->
          account = if r.account, do: account_link(r.account) <> " · ", else: ""

          "<tr><td>#{account}<bdi lang=\"fr\">#{escape(r.label)}</bdi></td><td class=n>#{money(l, r.amount)}</td></tr>"
        end) <> "</tbody></table></details></td></tr>"

  defp close_form(l, command_id, year),
    do:
      "<form class=\"card\" method=\"post\" action=\"/cloture\" enctype=\"multipart/form-data\"><h2>#{t(l, :close_title, year: year)}</h2>" <>
        csrf() <>
        hidden("command_id", command_id) <>
        hidden("through", "#{year}-12-31") <>
        document_fields(l) <>
        "<button>#{t(l, :close_button, year: year)}</button><p class=muted>#{t(l, :close_warning, year: year)}</p></form>"

  @doc "Every clôture of this book, with its procès-verbal."
  def closures(l, []),
    do:
      "<section><h2>#{t(l, :closures)}</h2><p class=muted>#{t(l, :closures_empty)}</p></section>"

  def closures(l, rows),
    do:
      "<section><h2>#{t(l, :closures)}</h2><table><thead><tr>" <>
        Enum.map_join(~w(col_year col_closed_at col_number col_pv)a, &"<th>#{t(l, &1)}</th>") <>
        "</tr></thead><tbody>" <>
        Enum.map_join(rows, fn c ->
          pv =
            if c.document,
              do: "<a href=\"/pieces/#{c.document}\"><bdi>#{escape(c.piece)}</bdi></a>",
              else: "<bdi>#{escape(c.piece)}</bdi>"

          "<tr><td>#{c.year}</td><td>#{date(l, c.through)}</td><td>#{c.sequence}</td><td>#{pv}</td></tr>"
        end) <> "</tbody></table></section>"

  # -- TVA ------------------------------------------------------------------------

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

  @doc """
  HT ↔ TTC at the dated rate (`ScfCore.Tva`), computed on the server: the
  console runs no scripts.
  """
  def tva_calculator(l, params, result, today) do
    value = fn key, default -> if is_binary(params[key]), do: params[key], else: default end
    selected = fn key, v, default -> if value.(key, default) == v, do: " selected", else: "" end

    keep =
      if is_binary(params["mois"]), do: hidden("mois", params["mois"]), else: ""

    "<form class=\"card\" id=\"calc\" method=\"get\" action=\"/tva#calc\"><h2>#{t(l, :tva_calc)}</h2>" <>
      keep <>
      "<label>#{t(l, :col_amount)} <input name=\"montant\" required inputmode=\"decimal\" dir=\"ltr\" value=\"#{escape(value.("montant", ""))}\"></label>" <>
      "<label>#{t(l, :tva_base)} <select name=\"base\"><option value=\"ht\"#{selected.("base", "ht", "ht")}>#{t(l, :tva_from_ht)}</option><option value=\"ttc\"#{selected.("base", "ttc", "ht")}>#{t(l, :tva_from_ttc)}</option></select></label>" <>
      "<label>#{t(l, :tva_rate)} <select name=\"taux\"><option value=\"normal\"#{selected.("taux", "normal", "normal")}>#{t(l, :tva_normal)}</option><option value=\"reduit\"#{selected.("taux", "reduit", "normal")}>#{t(l, :tva_reduit)}</option></select></label>" <>
      "<label>#{t(l, :col_date)} <input type=\"date\" name=\"date\" required value=\"#{escape(value.("date", Date.to_iso8601(today)))}\"></label>" <>
      "<button>#{t(l, :tva_compute)}</button>" <>
      tva_result(l, result) <> "</form>"
  end

  defp tva_result(_l, nil), do: ""
  defp tva_result(l, {:error, reason}), do: error(l, reason)

  defp tva_result(l, {:ok, r}),
    do:
      "<table><tbody>" <>
        row(
          t(l, :tva_rate_in_force, date: I18n.date(l, r.date)),
          "<bdi dir=\"ltr\">#{r.rate} %</bdi>"
        ) <>
        row(t(l, :tva_ht), money(l, r.ht)) <>
        row(t(l, :tva_amount), money(l, r.tva)) <>
        row("<strong>#{t(l, :tva_ttc)}</strong>", money(l, r.ttc)) <>
        "</tbody></table><p class=muted>#{t(l, :tva_calc_note)}</p>"
end
