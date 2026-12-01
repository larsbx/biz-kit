defmodule ScfHost.I18n do
  @moduledoc """
  The console's three languages: French (default), Arabic (right-to-left)
  and English. Western digits everywhere, as written in Algeria.

  One catalog holds every text in all three languages; `test/i18n_test.exs`
  fails if a key lacks a language or the languages disagree on bindings.
  The chart's account libellés stay in the official French SCF nomenclature
  (`ScfCore.Chart`) in every language until reviewed translations exist.
  Arabic and English statement captions await an accountant's review.
  """
  alias ScfCore.Money

  @type locale :: :fr | :ar | :en
  @locales [:fr, :ar, :en]
  @default :fr

  @catalog %{
    # -- navigation, layout -----------------------------------------------------------
    app: %{
      fr: "Comptabilité SCF",
      ar: "المحاسبة وفق النظام المحاسبي المالي",
      en: "SCF accounting"
    },
    nav_journal: %{fr: "Journal", ar: "اليومية", en: "Journal"},
    nav_entry: %{fr: "Nouvelle écriture", ar: "قيد جديد", en: "New entry"},
    nav_balance: %{fr: "Balance", ar: "ميزان المراجعة", en: "Trial balance"},
    nav_statements: %{fr: "États financiers", ar: "القوائم المالية", en: "Financial statements"},
    nav_tva: %{fr: "TVA (G50)", ar: "الرسم على القيمة المضافة (G50)", en: "VAT (G50)"},
    footer: %{
      fr:
        "Montants en dinars algériens. Chaque écriture est signée et admise au registre canonique ; les corrections se font par contrepassation.",
      ar:
        "المبالغ بالدينار الجزائري. كل قيد موقّع ومقبول في السجل الرسمي، وتتم التصحيحات بقيد عكسي.",
      en:
        "Amounts in Algerian dinars. Every entry is signed and admitted to the canonical ledger; corrections are made by reversal."
    },
    sign_out: %{fr: "Se déconnecter", ar: "تسجيل الخروج", en: "Sign out"},
    show: %{fr: "Afficher", ar: "عرض", en: "Show"},
    back: %{fr: "Retour", ar: "رجوع", en: "Back"},

    # -- sign-in --------------------------------------------------------------------------
    title_login: %{fr: "Connexion", ar: "تسجيل الدخول", en: "Sign in"},
    title_login_refused: %{fr: "Connexion refusée", ar: "رُفض تسجيل الدخول", en: "Sign-in refused"},
    token_label: %{
      fr: "Code Google Authenticator, ou jeton d'accès du comptable",
      ar: "رمز التحقق من Google Authenticator، أو رمز دخول المحاسب",
      en: "Google Authenticator code, or the accountant's access token"
    },
    sign_in: %{fr: "Se connecter", ar: "تسجيل الدخول", en: "Sign in"},

    # -- journal --------------------------------------------------------------------------
    title_journal: %{fr: "Journal", ar: "اليومية", en: "Journal"},
    journal_empty: %{fr: "Aucune écriture.", ar: "لا توجد قيود.", en: "No entries yet."},
    journal_first: %{
      fr: "Saisir la première écriture",
      ar: "إدخال أول قيد",
      en: "Record the first entry"
    },
    col_number: %{fr: "N°", ar: "رقم", en: "No."},
    col_date: %{fr: "Date", ar: "التاريخ", en: "Date"},
    col_journal: %{fr: "Jnl", ar: "اليومية", en: "Jnl"},
    col_piece: %{fr: "Pièce", ar: "الوثيقة", en: "Document"},
    col_label_account: %{
      fr: "Libellé / compte",
      ar: "البيان / الحساب",
      en: "Description / account"
    },
    col_debit: %{fr: "Débit", ar: "مدين", en: "Debit"},
    col_credit: %{fr: "Crédit", ar: "دائن", en: "Credit"},
    reverses_note: %{
      fr: "contrepasse n° %{n}",
      ar: "قيد عكسي للقيد رقم %{n}",
      en: "reverses no. %{n}"
    },
    reverse: %{fr: "Contrepasser", ar: "إلغاء بقيد عكسي", en: "Reverse"},
    reverse_button: %{
      fr: "Contrepasser l'écriture n° %{n}",
      ar: "إلغاء القيد رقم %{n} بقيد عكسي",
      en: "Reverse entry no. %{n}"
    },
    piece_label: %{
      fr: "Pièce justificative (n°)",
      ar: "رقم الوثيقة الثبوتية",
      en: "Supporting document (no.)"
    },
    file_label: %{fr: "Fichier", ar: "الملف", en: "File"},

    # -- entry form -----------------------------------------------------------------------
    title_entry: %{fr: "Nouvelle écriture", ar: "قيد جديد", en: "New entry"},
    field_journal: %{fr: "Journal", ar: "اليومية", en: "Journal"},
    field_label: %{fr: "Libellé", ar: "البيان", en: "Description"},
    col_account: %{fr: "Compte", ar: "الحساب", en: "Account"},
    col_amount_debit: %{fr: "Débit", ar: "مدين", en: "Debit"},
    col_amount_credit: %{fr: "Crédit", ar: "دائن", en: "Credit"},
    save_entry: %{fr: "Enregistrer l'écriture", ar: "تسجيل القيد", en: "Save entry"},
    entry_hint: %{
      fr:
        "Σ débit = Σ crédit ; comptes de la nomenclature SCF (classes 1 à 7) ou leurs sous-comptes ; montants comme 1 234,56.",
      ar:
        "مجموع المدين = مجموع الدائن؛ حسابات مدونة النظام المحاسبي المالي (الأصناف 1 إلى 7) أو حساباتها الفرعية؛ المبالغ مثل 1 234,56.",
      en:
        "Σ debit = Σ credit; SCF chart accounts (classes 1 to 7) or their sub-accounts; amounts like 1,234.56."
    },
    accounts_note: %{
      fr: "Libellés officiels de la nomenclature SCF.",
      ar: "تسميات الحسابات الرسمية لمدونة النظام المحاسبي المالي بالفرنسية.",
      en: "Account names are the official French SCF nomenclature."
    },
    journal_ac: %{fr: "Achats", ar: "المشتريات", en: "Purchases"},
    journal_ve: %{fr: "Ventes", ar: "المبيعات", en: "Sales"},
    journal_bq: %{fr: "Banque", ar: "البنك", en: "Bank"},
    journal_ca: %{fr: "Caisse", ar: "الصندوق", en: "Cash"},
    journal_od: %{fr: "Opérations diverses", ar: "عمليات متنوعة", en: "Miscellaneous"},

    # -- windows, balance -----------------------------------------------------------------
    from: %{fr: "Du", ar: "من", en: "From"},
    to: %{fr: "Au", ar: "إلى", en: "To"},
    title_balance: %{fr: "Balance générale", ar: "ميزان المراجعة العام", en: "Trial balance"},
    col_name: %{fr: "Libellé", ar: "البيان", en: "Name"},
    col_moves_debit: %{fr: "Mouvements débit", ar: "الحركة المدينة", en: "Debit movements"},
    col_moves_credit: %{fr: "Mouvements crédit", ar: "الحركة الدائنة", en: "Credit movements"},
    col_balance_debit: %{fr: "Solde débiteur", ar: "الرصيد المدين", en: "Debit balance"},
    col_balance_credit: %{fr: "Solde créditeur", ar: "الرصيد الدائن", en: "Credit balance"},
    totals: %{fr: "Totaux", ar: "المجاميع", en: "Totals"},

    # -- statements -----------------------------------------------------------------------
    title_statements: %{fr: "États financiers", ar: "القوائم المالية", en: "Financial statements"},
    tcr: %{
      fr: "Compte de résultat (par nature)",
      ar: "حساب النتائج (حسب الطبيعة)",
      en: "Income statement (by nature)"
    },
    tcr_production: %{
      fr: "I. Production de l'exercice",
      ar: "I. إنتاج السنة المالية",
      en: "I. Production for the year"
    },
    tcr_consommation: %{
      fr: "II. Consommations de l'exercice",
      ar: "II. استهلاك السنة المالية",
      en: "II. Consumption for the year"
    },
    tcr_valeur_ajoutee: %{
      fr: "III. Valeur ajoutée d'exploitation (I − II)",
      ar: "III. القيمة المضافة للاستغلال (I − II)",
      en: "III. Operating value added (I − II)"
    },
    tcr_ebe: %{
      fr: "IV. Excédent brut d'exploitation",
      ar: "IV. الفائض الإجمالي عن الاستغلال",
      en: "IV. Gross operating surplus"
    },
    tcr_resultat_operationnel: %{
      fr: "V. Résultat opérationnel",
      ar: "V. النتيجة العملياتية",
      en: "V. Operating result"
    },
    tcr_resultat_financier: %{
      fr: "VI. Résultat financier",
      ar: "VI. النتيجة المالية",
      en: "VI. Financial result"
    },
    tcr_resultat_ordinaire_avant_impots: %{
      fr: "VII. Résultat ordinaire avant impôts (V + VI)",
      ar: "VII. النتيجة العادية قبل الضرائب (V + VI)",
      en: "VII. Ordinary result before tax (V + VI)"
    },
    tcr_impots_sur_resultats: %{
      fr: "Impôts sur les résultats",
      ar: "الضرائب على النتائج",
      en: "Income taxes"
    },
    tcr_resultat_extraordinaire: %{
      fr: "VIII. Résultat extraordinaire",
      ar: "VIII. النتيجة غير العادية",
      en: "VIII. Extraordinary result"
    },
    tcr_resultat_net: %{
      fr: "IX. Résultat net de l'exercice",
      ar: "IX. النتيجة الصافية للسنة المالية",
      en: "IX. Net result for the year"
    },
    bilan_at: %{
      fr: "Bilan au %{date}",
      ar: "الميزانية في %{date}",
      en: "Balance sheet at %{date}"
    },
    actif_non_courant: %{
      fr: "Actif non courant",
      ar: "الأصول غير الجارية",
      en: "Non-current assets"
    },
    actif_courant: %{fr: "Actif courant", ar: "الأصول الجارية", en: "Current assets"},
    total_actif: %{fr: "Total actif", ar: "مجموع الأصول", en: "Total assets"},
    capitaux_propres: %{
      fr: "Capitaux propres (dont résultat %{result})",
      ar: "رؤوس الأموال الخاصة (منها النتيجة %{result})",
      en: "Equity (including result %{result})"
    },
    passif_non_courant: %{
      fr: "Passif non courant",
      ar: "الخصوم غير الجارية",
      en: "Non-current liabilities"
    },
    passif_courant: %{fr: "Passif courant", ar: "الخصوم الجارية", en: "Current liabilities"},
    total_passif: %{fr: "Total passif", ar: "مجموع الخصوم", en: "Total liabilities"},
    close_title: %{
      fr: "Clôturer l'exercice %{year}",
      ar: "إقفال السنة المالية %{year}",
      en: "Close the %{year} financial year"
    },
    close_button: %{
      fr: "Clôturer au 31/12/%{year}",
      ar: "الإقفال في 31/12/%{year}",
      en: "Close at 31/12/%{year}"
    },
    close_warning: %{
      fr: "Irréversible : aucune écriture datée de %{year} ne sera plus admise.",
      ar: "لا رجعة فيه: لن يُقبل بعد ذلك أي قيد مؤرخ في %{year}.",
      en: "Irreversible: no entry dated %{year} will be admitted afterwards."
    },

    # -- TVA ------------------------------------------------------------------------------
    title_tva: %{fr: "TVA (G50)", ar: "الرسم على القيمة المضافة (G50)", en: "VAT (G50)"},
    month: %{fr: "Mois", ar: "الشهر", en: "Month"},
    tva_position: %{
      fr: "Position TVA du %{from} au %{to}",
      ar: "وضعية الرسم على القيمة المضافة من %{from} إلى %{to}",
      en: "VAT position from %{from} to %{to}"
    },
    tva_collectee: %{
      fr: "TVA collectée (4457)",
      ar: "الرسم المحصّل (4457)",
      en: "VAT collected (4457)"
    },
    tva_deductible: %{
      fr: "TVA déductible (4456)",
      ar: "الرسم القابل للخصم (4456)",
      en: "Deductible VAT (4456)"
    },
    tva_due: %{fr: "TVA à payer", ar: "الرسم الواجب الدفع", en: "VAT payable"},
    tva_credit: %{
      fr: "Précompte (crédit à reporter)",
      ar: "رصيد دائن يُرحّل",
      en: "Credit carried forward"
    },
    tva_note: %{
      fr:
        "Base de la déclaration G50 pour la TVA seulement ; les autres impôts et taxes de la G50 ne sont pas calculés ici.",
      ar:
        "أساس تصريح G50 بالنسبة للرسم على القيمة المضافة فقط؛ لا تُحسب هنا الضرائب والرسوم الأخرى في G50.",
      en: "Basis of the G50 return for VAT only; the G50's other taxes are not computed here."
    },

    # -- refusals -------------------------------------------------------------------------
    title_refused: %{fr: "Opération refusée", ar: "رُفضت العملية", en: "Operation refused"},
    err_invalid_credentials: %{
      fr: "Code ou jeton invalide, ou habilitation du comptable inactive.",
      ar: "رمز غير صالح، أو أن ترخيص المحاسب غير نشط.",
      en: "Invalid code or token, or the accountant's grant is inactive."
    },
    err_totp_locked: %{
      fr:
        "Trop de codes erronés : la connexion par code est suspendue pour un moment. Réessayez plus tard, ou utilisez le jeton d'accès.",
      ar:
        "محاولات خاطئة كثيرة: عُلِّق الدخول برمز التحقق مؤقتًا. أعد المحاولة لاحقًا، أو استخدم رمز دخول المحاسب.",
      en:
        "Too many wrong codes: sign-in by code is paused for a while. Try again later, or use the access token."
    },
    err_invalid_document: %{
      fr: "Indiquez la pièce justificative et joignez le fichier.",
      ar: "أدخل رقم الوثيقة الثبوتية وأرفق الملف.",
      en: "Give the supporting document's number and attach the file."
    },
    err_invalid_line: %{
      fr:
        "Chaque ligne porte un compte et un seul montant, au débit ou au crédit (ex. 1 234,56).",
      ar: "يحمل كل سطر حسابًا ومبلغًا واحدًا، في المدين أو في الدائن (مثل 1 234,56).",
      en: "Each line has an account and one amount, debit or credit (e.g. 1,234.56)."
    },
    err_invalid_command_id: %{
      fr: "Formulaire expiré : rechargez la page.",
      ar: "انتهت صلاحية الاستمارة: أعد تحميل الصفحة.",
      en: "Form expired: reload the page."
    },
    err_invalid_entry_text: %{
      fr: "Champ de texte invalide.",
      ar: "حقل نصي غير صالح.",
      en: "Invalid text field."
    },
    err_unknown_entry: %{
      fr: "Écriture introuvable.",
      ar: "القيد غير موجود.",
      en: "Entry not found."
    },
    err_unsupported_currency: %{
      fr: "Seul le dinar algérien (DZD) est accepté.",
      ar: "لا يُقبل إلا الدينار الجزائري (DZD).",
      en: "Only the Algerian dinar (DZD) is accepted."
    },
    err_outside_open_fiscal_year: %{
      fr: "La date n'appartient pas à l'exercice ouvert.",
      ar: "التاريخ لا ينتمي إلى السنة المالية المفتوحة.",
      en: "The date is outside the open financial year."
    },
    err_invalid_accounting_date: %{
      fr: "Date invalide.",
      ar: "تاريخ غير صالح.",
      en: "Invalid date."
    },
    err_entry_already_reversed: %{
      fr: "Cette écriture a déjà été contrepassée.",
      ar: "سبق إلغاء هذا القيد بقيد عكسي.",
      en: "This entry has already been reversed."
    },
    err_reversal_before_target: %{
      fr: "La contrepassation ne peut précéder l'écriture d'origine.",
      ar: "لا يمكن أن يسبق القيد العكسي القيد الأصلي.",
      en: "A reversal cannot precede the original entry."
    },
    err_invalid_fiscal_close: %{
      fr: "La clôture porte sur le 31 décembre de l'exercice ouvert.",
      ar: "يكون الإقفال في 31 ديسمبر من السنة المالية المفتوحة.",
      en: "A close is at 31 December of the open financial year."
    },
    err_scf_idempotency_conflict: %{
      fr: "Ce formulaire a déjà été soumis avec un autre contenu.",
      ar: "سبق إرسال هذه الاستمارة بمحتوى مختلف.",
      en: "This form was already submitted with different content."
    },
    err_scf_forbidden: %{
      fr: "Habilitation du comptable absente ou révoquée.",
      ar: "ترخيص المحاسب غير موجود أو ملغى.",
      en: "The accountant's grant is missing or revoked."
    },
    err_scf_authority_expired_or_replaced: %{
      fr: "Session ou habilitation expirée : reconnectez-vous.",
      ar: "انتهت الجلسة أو الترخيص: أعد تسجيل الدخول.",
      en: "Session or grant expired: sign in again."
    },
    err_stale_scf_admission_time: %{
      fr: "Horloge du serveur décalée : réessayez.",
      ar: "ساعة الخادم غير متزامنة: أعد المحاولة.",
      en: "Server clock out of step: try again."
    },
    err_document_too_large: %{
      fr: "Pièce trop volumineuse (8 Mo au plus).",
      ar: "الوثيقة كبيرة جدًا (8 ميغابايت كحد أقصى).",
      en: "Document too large (8 MB at most)."
    },
    err_document_unavailable: %{
      fr: "La pièce justificative n'est pas conservée sur ce poste : joignez le fichier.",
      ar: "الوثيقة الثبوتية غير محفوظة على هذا الجهاز: أرفق الملف.",
      en: "The supporting document is not held on this machine: attach the file."
    },
    err_entry_refused: %{
      fr: "Écriture refusée : %{reasons}",
      ar: "رُفض القيد: %{reasons}",
      en: "Entry refused: %{reasons}"
    },
    err_unbalanced: %{
      fr: "total débit %{debit} ≠ total crédit %{credit}",
      ar: "مجموع المدين %{debit} ≠ مجموع الدائن %{credit}",
      en: "total debit %{debit} ≠ total credit %{credit}"
    },
    err_invalid_account: %{
      fr: "compte %{account} hors nomenclature SCF",
      ar: "الحساب %{account} خارج مدونة النظام المحاسبي المالي",
      en: "account %{account} is not in the SCF chart"
    },
    err_non_positive_amount: %{
      fr: "montant nul sur le compte %{account}",
      ar: "مبلغ معدوم في الحساب %{account}",
      en: "zero amount on account %{account}"
    },
    err_fewer_than_two_lines: %{
      fr: "au moins deux lignes",
      ar: "سطران على الأقل",
      en: "at least two lines"
    },
    err_invalid_journal: %{
      fr: "code journal invalide",
      ar: "رمز اليومية غير صالح",
      en: "invalid journal code"
    },
    err_invalid_date: %{fr: "date invalide", ar: "تاريخ غير صالح", en: "invalid date"},
    err_other: %{fr: "Refusé : %{reason}", ar: "مرفوض: %{reason}", en: "Refused: %{reason}"},
    piece_not_found: %{
      fr: "Pièce introuvable",
      ar: "الوثيقة غير موجودة",
      en: "Document not found"
    }
  }

  @names %{fr: "Français", ar: "العربية", en: "English"}

  def locales, do: @locales
  def catalog, do: @catalog
  def name(locale), do: @names[locale]
  def dir(:ar), do: "rtl"
  def dir(_), do: "ltr"

  @doc "The text of `key` in `locale`, with `%{name}` bindings filled."
  def t(locale, key, bindings \\ []) do
    text = Map.fetch!(@catalog, key)[locale]

    Enum.reduce(bindings, text, fn {k, v}, acc -> String.replace(acc, "%{#{k}}", to_string(v)) end)
  end

  @doc """
  An amount for running text. In Arabic the number is wrapped in a
  left-to-right isolate (U+2066 … U+2069): unisolated, right-to-left layout
  reorders its space-separated digit groups.
  """
  def amount(:ar, centimes),
    do: "\u2066" <> String.replace_suffix(Money.format(centimes, :ar), " د.ج", "") <> "\u2069 د.ج"

  def amount(locale, centimes), do: Money.format(centimes, locale)

  @doc "Displayed date: dd/mm/yyyy in French and Arabic, ISO in English."
  def date(:en, %Date{} = d), do: Date.to_iso8601(d)
  def date(_, %Date{} = d), do: Calendar.strftime(d, "%d/%m/%Y")

  @doc "A locale from `?lang`, then the session, then Accept-Language; French otherwise."
  def negotiate(query, session, accept) do
    parse(query) || parse(session) || from_accept(accept) || @default
  end

  @doc "A supported locale from its code, or nil."
  def parse(code) when is_binary(code), do: Enum.find(@locales, &(Atom.to_string(&1) == code))
  def parse(_), do: nil

  # Highest-weighted supported primary language; malformed parts are skipped.
  defp from_accept(header) when is_binary(header) do
    header
    |> String.split(",")
    |> Enum.flat_map(fn part ->
      case String.split(String.trim(part), ";") do
        [tag | params] -> with {:ok, q} <- weight(params), do: [{q, tag}], else: (_ -> [])
        _ -> []
      end
    end)
    |> Enum.sort_by(fn {q, _} -> -q end)
    |> Enum.find_value(fn {_, tag} ->
      tag |> String.downcase() |> String.split("-") |> hd() |> parse()
    end)
  end

  defp from_accept(_), do: nil

  defp weight([]), do: {:ok, 1.0}

  defp weight(["q=" <> q | _]) do
    case Float.parse(q) do
      {value, ""} when value >= 0 and value <= 1 ->
        {:ok, value}

      _ ->
        case Integer.parse(q) do
          {value, ""} when value in 0..1 -> {:ok, value * 1.0}
          _ -> :error
        end
    end
  end

  defp weight([_ | rest]), do: weight(rest)

  @doc "A refusal explained in `locale`."
  def message(locale, {:invalid_entry, errors}),
    do:
      t(locale, :err_entry_refused,
        reasons: Enum.map_join(errors, " ; ", &entry_error(locale, &1))
      )

  def message(locale, {:scf_document_unavailable, _}), do: t(locale, :err_document_unavailable)

  def message(locale, reason) when is_atom(reason) do
    key = :"err_#{reason}"

    if Map.has_key?(@catalog, key),
      do: t(locale, key),
      else: t(locale, :err_other, reason: inspect(reason))
  end

  def message(locale, reason), do: t(locale, :err_other, reason: inspect(reason))

  defp entry_error(l, {:unbalanced, d, c}),
    do: t(l, :err_unbalanced, debit: amount(l, d), credit: amount(l, c))

  defp entry_error(l, {:invalid_account, a}), do: t(l, :err_invalid_account, account: inspect(a))
  defp entry_error(l, {:non_positive_amount, a}), do: t(l, :err_non_positive_amount, account: a)

  defp entry_error(l, e) when e in [:fewer_than_two_lines, :invalid_journal, :invalid_date],
    do: t(l, :"err_#{e}")

  defp entry_error(_, e), do: inspect(e)
end
