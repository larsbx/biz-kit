defmodule ScfHost.Reports do
  @moduledoc """
  Views of a signed book (`CoopSubstrate.Scf.book/2`): the journal with log
  positions and reversal links, the grand livre, the plan comptable, the
  book's standing and invoices, and the statements of a window, all computed
  by `ScfCore`. Pure.
  """
  alias ScfCore.{Chart, Ledger, Statements, Tva}

  @kinds %{
    "ScfJournalEntryPostedV1" => :entry,
    "ScfServiceRevenueRecognizedV1" => :recognition,
    "ScfEntryReversedV1" => :reversal
  }

  @doc """
  Journal rows in (date, position) order, optionally filtered by a `du`/`au`
  window and a `journal` code. Each row names the kind of signed event that
  posted it, the posting it reverses, the posting that reverses it and the
  invoice it recognizes.
  """
  def journal(book, params \\ %{}) do
    reversed_by =
      for {seq, %{reverses: %{sequence: target}}} <- book.postings,
          into: %{},
          do: {target, seq}

    code = journal_code(params["journal"])

    rows =
      for e <- Ledger.entries(book.ledger, filter_window(params)),
          code == nil or e.journal == code do
        seq = sequence(e.id)
        posting = book.postings[seq] || %{}

        %{
          sequence: seq,
          date: e.date,
          journal: e.journal,
          piece: e.piece,
          label: e.label,
          lines: e.lines,
          debit: ScfCore.Entry.total(e, :debit),
          credit: ScfCore.Entry.total(e, :credit),
          kind: Map.get(@kinds, get_in(posting, [:source, :type]), :entry),
          reverses: get_in(posting, [:reverses, :sequence]),
          reversed_by: reversed_by[seq],
          invoice: get_in(posting, [:invoice, :sequence]),
          document: document_hex(posting),
          reversible: Map.has_key?(book.postings, seq) and not MapSet.member?(book.reversed, seq)
        }
      end

    # Log positions are integers: "signed-scf-v1:10" must follow ":9".
    Enum.sort_by(rows, &{Date.to_gregorian_days(&1.date), &1.sequence})
  end

  @doc "The journal codes in use, sorted."
  def journal_codes(book),
    do: book.ledger |> Ledger.entries() |> Enum.map(& &1.journal) |> Enum.uniq() |> Enum.sort()

  @doc "A well-formed journal code (`[A-Z]{2,4}`, case-folded), or nil."
  def journal_code(code) when is_binary(code) do
    code = code |> String.trim() |> String.upcase()
    if code =~ ~r/\A[A-Z]{2,4}\z/, do: code
  end

  def journal_code(_), do: nil

  # Only an explicit du/au bounds the journal: by default it shows every exercice.
  defp filter_window(params) do
    for {key, names} <- [from: ~w(du from), to: ~w(au to)],
        text = Enum.find_value(names, &params[&1]),
        is_binary(text),
        {:ok, d} <- [Date.from_iso8601(text)],
        do: {key, d}
  end

  @doc "Default date of a contrepassation: the target's, but never before the open exercice."
  def reversal_date(%{date: date}, open_year) do
    first = Date.new!(open_year, 1, 1)
    if Date.before?(date, first), do: first, else: date
  end

  @doc "Today in Algeria (UTC+1, no daylight saving) at `ms` since the epoch."
  def local_today(ms), do: ms |> local_datetime() |> DateTime.to_date()

  @doc "Algerian wall-clock time (UTC+1) at `ms` since the epoch."
  def local_datetime(ms),
    do: ms |> div(1_000) |> Kernel.+(3_600) |> DateTime.from_unix!()

  # -- the book's standing --------------------------------------------------------

  @doc """
  The book's standing: exercices, the closed-through date, its clôtures and
  the accountant's grant and session.
  """
  def status(book) do
    %{
      entity_id: book.entity_id,
      first_year: book.first_year,
      open_year: book.open_year,
      closed_through: book.ledger.closed_through,
      accountant: Map.get(book, :accountant),
      closures: closures(book)
    }
  end

  @doc "Each clôture, oldest first: year, date, log position and procès-verbal."
  def closures(book) do
    for {year, %{source: ref, document: doc} = c} <- Enum.sort(Map.get(book, :closures, %{})) do
      %{
        year: year,
        through: Date.new!(year, 12, 31),
        sequence: ref.sequence,
        piece: doc["id"],
        document: document_hex(c)
      }
    end
  end

  @doc "The entity's admitted invoices, each with its recognition; digests as hex."
  def invoices(book) do
    for i <- Map.get(book, :invoices, []),
        do: %{i | digest: Base.encode16(i.digest, case: :lower)}
  end

  # -- grand livre, plan comptable --------------------------------------------------

  @doc """
  Grand livre of `compte` (an account or a prefix such as `411` or `4`) over
  the window: the balance brought forward, each line with its running balance
  (débit − crédit), and the window's totals.
  """
  def grand_livre(book, params) do
    window = window(params, book.open_year)
    accounts = moved_accounts(book)

    case account_prefix(params["compte"]) do
      nil ->
        %{window: window, account: nil, accounts: accounts}

      account ->
        before = Date.add(window[:from], -1)
        opening = sum_under(Ledger.balances(book.ledger, to: before), account)

        {lines, closing} =
          for e <- Ledger.entries(book.ledger, window),
              {side, a, m} <- e.lines,
              String.starts_with?(a, account),
              reduce: {[], opening} do
            {acc, running} ->
              {d, c} = if side == :debit, do: {m, 0}, else: {0, m}
              running = running + d - c

              row = %{
                sequence: sequence(e.id),
                date: e.date,
                journal: e.journal,
                piece: e.piece,
                label: e.label,
                account: a,
                debit: d,
                credit: c,
                balance: running
              }

              {[row | acc], running}
          end

        lines = Enum.reverse(lines)

        %{
          window: window,
          account: account,
          label: Chart.label(account),
          opening: opening,
          lines: lines,
          total_debit: Enum.sum_by(lines, & &1.debit),
          total_credit: Enum.sum_by(lines, & &1.credit),
          closing: closing,
          accounts: accounts
        }
    end
  end

  @doc "An account number or class prefix (1 to 8 digits, classes 1–7), or nil."
  def account_prefix(text) when is_binary(text) do
    text = String.trim(text)
    if text =~ ~r/\A[1-7][0-9]{0,7}\z/, do: text
  end

  def account_prefix(_), do: nil

  defp moved_accounts(book) do
    for a <- book.ledger |> Ledger.movements() |> Map.keys() |> Enum.sort(),
        do: {a, Chart.label(a)}
  end

  @doc """
  The plan comptable by class: every listed account with its balance in this
  book (every exercice, sub-accounts included) and whether it has moved.
  """
  def chart(book) do
    balances = Ledger.balances(book.ledger)
    moved = book.ledger |> Ledger.movements() |> Map.keys()

    Chart.accounts()
    |> Enum.sort()
    |> Enum.map(fn {n, label} ->
      %{
        account: n,
        label: label,
        class: Chart.class(n),
        moved: Enum.any?(moved, &String.starts_with?(&1, n)),
        balance: sum_under(balances, n)
      }
    end)
    |> Enum.group_by(& &1.class)
    |> Enum.sort()
  end

  defp sum_under(balances, prefix),
    do: for({a, s} <- balances, String.starts_with?(a, prefix), reduce: 0, do: (acc -> acc + s))

  # -- statements -----------------------------------------------------------------

  @doc "Balance générale, TCR, bilan (at the window's end, with its accounts) and G50 TVA position."
  def statements(book, params) do
    window = window(params, book.open_year)

    %{
      window: window,
      trial_balance: Ledger.trial_balance(book.ledger, window),
      tcr: Statements.tcr(book.ledger, window),
      bilan: Statements.bilan(book.ledger, at: window[:to]),
      bilan_detail: bilan_detail(book.ledger, window[:to]),
      g50: Tva.g50(book.ledger, window[:from], window[:to])
    }
  end

  @doc """
  The accounts behind each bilan line at `at`, by the rules of
  `ScfCore.Statements.bilan/2`: class 2 (net of 28/29) non courant; class 3
  and debtor classes 4–5 courant; 10–12 capitaux propres, with the result
  carried by classes 6–7; 13–18 passif non courant; creditor classes 4–5
  passif courant. Amounts are signed to their side, so each line sums to the
  bilan's figure.
  """
  def bilan_detail(ledger, at) do
    for {a, s} <- Enum.sort(Ledger.balances(ledger, to: at)), reduce: %{} do
      acc ->
        {line, amount} = bilan_line(a, s)
        row = %{account: a, label: Chart.label(a), amount: amount}
        Map.update(acc, line, [row], &(&1 ++ [row]))
    end
  end

  defp bilan_line(a, s) do
    cond do
      String.starts_with?(a, "2") -> {:actif_non_courant, s}
      String.starts_with?(a, "3") -> {:actif_courant, s}
      String.starts_with?(a, ~w(4 5)) and s > 0 -> {:actif_courant, s}
      String.starts_with?(a, ~w(4 5)) -> {:passif_courant, -s}
      String.starts_with?(a, ~w(10 11 12)) -> {:capitaux_propres, -s}
      String.starts_with?(a, ~w(6 7)) -> {:resultat, -s}
      true -> {:passif_non_courant, -s}
    end
  end

  @doc """
  HT, TVA and TTC of a typed `montant` at the rate in force on `date` (`taux`
  normal or reduit), counted from HT or from TTC (`base`). Nil when nothing
  was asked.
  """
  def tva_calc(%{"montant" => text} = p) when is_binary(text) and text != "" do
    class = if p["taux"] == "reduit", do: :reduit, else: :normal
    base = if p["base"] == "ttc", do: :ttc, else: :ht

    with {:ok, amount} <- ScfCore.Money.parse(text),
         date when is_binary(date) <- p["date"],
         {:ok, date} <- Date.from_iso8601(date),
         {:ok, pct} <- Tva.rate(class, date) do
      calc = if base == :ttc, do: Tva.from_ttc(amount, pct), else: Tva.from_ht(amount, pct)
      {:ok, Map.merge(calc, %{rate: pct, class: class, base: base, date: date})}
    else
      {:error, :no_rate_in_force} -> {:error, :no_rate_in_force}
      _ -> {:error, :invalid_tva_input}
    end
  end

  def tva_calc(_), do: nil

  @doc "`mois=YYYY-MM`, or `du`/`au` (`from`/`to`) ISO dates; else the exercice."
  def window(%{"mois" => month}, year) when is_binary(month) do
    with {:ok, first} <- Date.from_iso8601(month <> "-01"),
         do: [from: first, to: Date.end_of_month(first)],
         else: (_ -> ScfCore.exercice(year))
  end

  def window(params, year) do
    [default_from, default_to] = Keyword.values(ScfCore.exercice(year))

    case {date(params["du"] || params["from"], default_from),
          date(params["au"] || params["to"], default_to)} do
      {{:ok, from}, {:ok, to}} ->
        if Date.compare(from, to) != :gt, do: [from: from, to: to], else: ScfCore.exercice(year)

      _ ->
        ScfCore.exercice(year)
    end
  end

  defp date(nil, default), do: {:ok, default}

  defp date(text, default) when is_binary(text),
    do: if(text == "", do: {:ok, default}, else: Date.from_iso8601(text))

  defp date(_, _), do: :error

  @doc "Plain JSON data: ISO dates, integer centimes, string sides and keys."
  def to_json(%Date{} = d), do: Date.to_iso8601(d)
  def to_json(%MapSet{} = s), do: s |> MapSet.to_list() |> to_json()
  def to_json(%{__struct__: _} = s), do: s |> Map.from_struct() |> to_json()

  def to_json({side, account, amount}) when side in [:debit, :credit],
    do: %{"side" => Atom.to_string(side), "account" => account, "amount_minor" => amount}

  def to_json({account, label}) when is_binary(account) and is_binary(label),
    do: %{"account" => account, "label" => label}

  def to_json(m) when is_map(m), do: Map.new(m, fn {k, v} -> {to_string(k), to_json(v)} end)
  def to_json([{k, _} | _] = kw) when is_atom(k), do: kw |> Map.new() |> to_json()
  def to_json(l) when is_list(l), do: Enum.map(l, &to_json/1)

  def to_json(a) when is_atom(a) and a not in [nil, true, false],
    do: Atom.to_string(a)

  def to_json(v), do: v

  defp sequence("signed-scf-v1:" <> n), do: String.to_integer(n)

  defp document_hex(%{document: %{"sha256" => <<_::256>> = d}}),
    do: Base.encode16(d, case: :lower)

  defp document_hex(_), do: nil
end
