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
end
