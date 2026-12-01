defmodule ScfHost.I18nTest do
  use ExUnit.Case, async: true

  alias ScfHost.I18n

  test "the catalog is complete: every key in French, Arabic and English, and nothing else" do
    for {key, texts} <- I18n.catalog() do
      assert Map.keys(texts) |> Enum.sort() == [:ar, :en, :fr],
             "#{key}: #{inspect(Map.keys(texts))}"

      assert Enum.all?(texts, fn {_, t} -> is_binary(t) and String.trim(t) != "" end),
             "#{key} has an empty text"
    end

    # Arabic texts are Arabic, and every text uses Western digits only.
    for {key, %{ar: ar} = texts} <- I18n.catalog() do
      assert ar =~ ~r/\p{Arabic}/u, "#{key}: Arabic text has no Arabic letters"

      refute Enum.any?(texts, fn {_, t} -> t =~ ~r/[\x{0660}-\x{0669}\x{06F0}-\x{06F9}]/u end),
             "#{key}: non-Western digits"
    end
  end

  test "bindings are filled, and the same bindings exist in every language" do
    assert I18n.t(:fr, :close_button, year: 2026) == "Clôturer au 31/12/2026"
    assert I18n.t(:en, :close_button, year: 2026) =~ "2026"
    assert I18n.t(:ar, :close_button, year: 2026) =~ "2026"

    for {key, texts} <- I18n.catalog() do
      vars =
        for {_, t} <- texts,
            into: MapSet.new(),
            do: MapSet.new(Regex.scan(~r/%\{(\w+)\}/, t, capture: :all_but_first))

      assert MapSet.size(vars) == 1, "#{key}: bindings differ between languages"
    end
  end

  test "language: ?lang, then the session, then Accept-Language, then French" do
    assert I18n.negotiate("ar", "en", "fr") == :ar
    assert I18n.negotiate("xx", "en", "fr") == :en
    assert I18n.negotiate(nil, nil, "ar-DZ,ar;q=0.9,fr;q=0.8") == :ar
    assert I18n.negotiate(nil, nil, "de-DE,en-GB;q=0.7") == :en
    assert I18n.negotiate(nil, nil, "en;q=0.2,fr-DZ;q=0.9") == :fr
    assert I18n.negotiate(nil, nil, "de") == :fr
    assert I18n.negotiate(nil, nil, nil) == :fr
    assert I18n.negotiate(nil, nil, ";;q=x,,") == :fr
  end

  test "direction and dates per language" do
    assert I18n.dir(:ar) == "rtl" and I18n.dir(:fr) == "ltr" and I18n.dir(:en) == "ltr"
    assert I18n.date(:fr, ~D[2026-03-05]) == "05/03/2026"
    assert I18n.date(:ar, ~D[2026-03-05]) == "05/03/2026"
    assert I18n.date(:en, ~D[2026-03-05]) == "2026-03-05"
  end

  test "refusals are explained in the console language" do
    assert I18n.message(:fr, :invalid_line) =~ "1 234,56"
    assert I18n.message(:en, :invalid_line) =~ "1,234.56"
    assert I18n.message(:ar, :invalid_line) =~ ~r/\p{Arabic}/u
    assert I18n.message(:en, {:invalid_entry, [{:unbalanced, 500, 400}]}) =~ "DZD 5.00"
    # In Arabic text the number is isolated left-to-right (LRI … PDI).
    assert I18n.message(:ar, {:invalid_entry, [{:unbalanced, 500, 400}]}) =~
             "\u20665,00\u2069 د.ج"

    assert I18n.amount(:fr, 500) == "5,00 DA" and I18n.amount(:en, 500) == "DZD 5.00"
    assert I18n.message(:en, :something_unexpected) =~ "something_unexpected"
  end

  # Every refusal the console can meet: host parsing (`ScfHost.Commands`,
  # `ScfHost.Pieces`, the TVA calculator), the SCF fold
  # (`ScfCore.SignedProjection`, `ScfCore.Ledger`, `ScfCore.Entry`) and the
  # Log's SCF authority checks (`CoopSubstrate.Scf`).
  @reachable [
    :invalid_line,
    :invalid_document,
    :invalid_command_id,
    :invalid_entry_text,
    :unknown_entry,
    :unknown_command,
    :unknown_invoice,
    :invoice_already_recognized,
    :document_too_large,
    :invalid_tva_input,
    :no_rate_in_force,
    :unsupported_currency,
    :outside_open_fiscal_year,
    :invalid_accounting_date,
    :entry_already_reversed,
    :reversal_before_target,
    :invalid_fiscal_close,
    :missing_document,
    :missing_reversal_target,
    :invalid_entry_lines,
    :missing_invoice_evidence,
    :unsupported_tva_treatment,
    :missing_entity,
    :scf_book_not_open,
    :scf_forbidden,
    :scf_authority_expired_or_replaced,
    :scf_idempotency_conflict,
    :scf_command_replay,
    :stale_scf_admission_time,
    {:period_closed, ~D[2025-12-31]},
    {:cannot_reopen, ~D[2025-12-31]},
    {:id_conflict, "signed-scf-v1:3"},
    {:scf_document_unavailable, :enoent},
    {:invalid_entry,
     [
       :missing_id,
       :missing_piece,
       :invalid_journal,
       :invalid_date,
       :fewer_than_two_lines,
       :invalid_lines,
       {:invalid_line, :x},
       {:invalid_account, "999"},
       {:non_positive_amount, "512"},
       {:unbalanced, 1, 2}
     ]}
  ]

  test "every reachable refusal has its own translated message, never the fallback" do
    for l <- I18n.locales(), reason <- @reachable do
      text = I18n.message(l, reason)
      fallback = I18n.t(l, :err_other, reason: "")
      refute String.starts_with?(text, fallback), "#{l}: #{inspect(reason)} → #{text}"
      # Entry refusals list each reason in words, never as an Elixir term.
      refute text =~ ~r/\{|:[a-z_]/u, "#{l}: #{inspect(reason)} → #{text}"
    end

    assert I18n.message(:fr, {:period_closed, ~D[2025-12-31]}) =~ "31/12/2025"
  end
end
