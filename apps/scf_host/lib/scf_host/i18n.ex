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
    tva_calc: %{
      fr: "Calcul HT / TVA / TTC",
      ar: "حساب خارج الرسم / الرسم / متضمن الرسم",
      en: "Net / VAT / gross"
    },
    tva_calc_link: %{
      fr: "Calculer HT/TTC",
      ar: "حساب خارج الرسم/متضمن الرسم",
      en: "Compute net/gross"
    },
    tva_base: %{fr: "Montant saisi", ar: "المبلغ المُدخل", en: "Amount entered"},
    tva_from_ht: %{fr: "hors taxe (HT)", ar: "خارج الرسم", en: "net of VAT"},
    tva_from_ttc: %{fr: "toutes taxes comprises (TTC)", ar: "متضمن الرسم", en: "VAT included"},
    tva_rate: %{fr: "Taux", ar: "المعدل", en: "Rate"},
    tva_normal: %{fr: "normal", ar: "عادي", en: "standard"},
    tva_reduit: %{fr: "réduit", ar: "مخفّض", en: "reduced"},
    tva_compute: %{fr: "Calculer", ar: "احسب", en: "Compute"},
    tva_rate_in_force: %{
      fr: "Taux en vigueur le %{date}",
      ar: "المعدل الساري في %{date}",
      en: "Rate in force on %{date}"
    },
    tva_ht: %{fr: "Hors taxe (HT)", ar: "خارج الرسم", en: "Net of VAT"},
    tva_amount: %{fr: "TVA", ar: "الرسم على القيمة المضافة", en: "VAT"},
    tva_ttc: %{fr: "Toutes taxes comprises (TTC)", ar: "متضمن الرسم", en: "Gross (VAT included)"},
    tva_calc_note: %{
      fr:
        "Taux datés (19 % / 9 % depuis la LF 2017 ; 17 % / 7 % avant), arrondi au centime ; HT + TVA = TTC exactement. Aucune écriture n'est passée.",
      ar:
        "معدلات مؤرخة (19 % / 9 % منذ قانون المالية 2017؛ 17 % / 7 % قبله)، مع التقريب إلى السنتيم؛ خارج الرسم + الرسم = متضمن الرسم تمامًا. لا يُسجَّل أي قيد.",
      en:
        "Dated rates (19% / 9% since the 2017 Finance Law; 17% / 7% before), rounded to the centime; net + VAT = gross exactly. No entry is posted."
    },

    # -- book standing --------------------------------------------------------------------
    status_open_year: %{
      fr: "Exercice ouvert : %{year}",
      ar: "السنة المالية المفتوحة: %{year}",
      en: "Open financial year: %{year}"
    },
    status_first_year: %{
      fr: "premier exercice : %{year}",
      ar: "أول سنة مالية: %{year}",
      en: "first year: %{year}"
    },
    status_never_closed: %{
      fr: "aucune période clôturée",
      ar: "لا توجد فترة مقفلة",
      en: "no period closed"
    },
    status_closed_through: %{
      fr: "clôturé jusqu'au %{date}",
      ar: "مقفل حتى %{date}",
      en: "closed through %{date}"
    },
    status_accountant: %{
      fr: "comptable %{accountant} (habilitation v%{version})",
      ar: "المحاسب %{accountant} (الترخيص رقم %{version})",
      en: "accountant %{accountant} (grant v%{version})"
    },
    status_grant_until: %{
      fr: "habilitation valable jusqu'au %{at}",
      ar: "الترخيص ساري حتى %{at}",
      en: "grant valid until %{at}"
    },
    status_session_until: %{
      fr: "session jusqu'à %{at}",
      ar: "الجلسة حتى %{at}",
      en: "session until %{at}"
    },

    # -- journal links, kinds ---------------------------------------------------------------
    all_journals: %{fr: "Tous", ar: "الكل", en: "All"},
    reversed_by_note: %{
      fr: "contrepassée par n° %{n}",
      ar: "أُلغي بالقيد العكسي رقم %{n}",
      en: "reversed by no. %{n}"
    },
    invoice_note: %{
      fr: "facture, position %{n}",
      ar: "الفاتورة، الموضع %{n}",
      en: "invoice, position %{n}"
    },
    kind_entry: %{fr: "Écriture", ar: "قيد", en: "Entry"},
    kind_recognition: %{
      fr: "Constatation de recette",
      ar: "إثبات إيراد",
      en: "Revenue recognition"
    },
    kind_reversal: %{fr: "Contrepassation", ar: "قيد عكسي", en: "Reversal"},
    journal_code_hint: %{
      fr: "Journal : un code de 2 à 4 lettres (AC, VE, BQ, CA, OD ou le vôtre).",
      ar: "اليومية: رمز من 2 إلى 4 أحرف (AC أو VE أو BQ أو CA أو OD أو رمزك الخاص).",
      en: "Journal: a 2–4 letter code (AC, VE, BQ, CA, OD or your own)."
    },
    side_debit: %{fr: "D", ar: "مدين", en: "Dr"},
    side_credit: %{fr: "C", ar: "دائن", en: "Cr"},

    # -- grand livre ----------------------------------------------------------------------
    nav_grand_livre: %{fr: "Grand livre", ar: "دفتر الأستاذ", en: "General ledger"},
    title_grand_livre: %{fr: "Grand livre", ar: "دفتر الأستاذ العام", en: "General ledger"},
    grand_livre_pick: %{
      fr: "Choisissez un compte (ou une classe, ex. 4) :",
      ar: "اختر حسابًا (أو صنفًا، مثل 4):",
      en: "Choose an account (or a class, e.g. 4):"
    },
    col_running_balance: %{fr: "Solde", ar: "الرصيد", en: "Balance"},
    brought_forward: %{fr: "Solde à nouveau", ar: "الرصيد المرحّل", en: "Balance brought forward"},
    totals_to: %{
      fr: "Totaux et solde au %{date}",
      ar: "المجاميع والرصيد في %{date}",
      en: "Totals and balance at %{date}"
    },
    grand_livre_note: %{
      fr:
        "Le solde à nouveau cumule toutes les écritures antérieures à la période, sous-comptes compris.",
      ar: "يجمع الرصيد المرحّل كل القيود السابقة للفترة، بما فيها الحسابات الفرعية.",
      en: "The balance brought forward sums every earlier entry, sub-accounts included."
    },

    # -- plan comptable -------------------------------------------------------------------
    nav_chart: %{fr: "Plan comptable", ar: "مدونة الحسابات", en: "Chart of accounts"},
    title_chart: %{
      fr: "Plan comptable SCF",
      ar: "مدونة حسابات النظام المحاسبي المالي",
      en: "SCF chart of accounts"
    },
    col_balance: %{fr: "Solde", ar: "الرصيد", en: "Balance"},
    class_1: %{
      fr: "Classe 1 — Capitaux",
      ar: "الصنف 1 — رؤوس الأموال",
      en: "Class 1 — Equity and long-term funding"
    },
    class_2: %{
      fr: "Classe 2 — Immobilisations",
      ar: "الصنف 2 — التثبيتات",
      en: "Class 2 — Fixed assets"
    },
    class_3: %{
      fr: "Classe 3 — Stocks et en-cours",
      ar: "الصنف 3 — المخزونات والإنتاج الجاري",
      en: "Class 3 — Inventories and work in progress"
    },
    class_4: %{fr: "Classe 4 — Tiers", ar: "الصنف 4 — الغير", en: "Class 4 — Third parties"},
    class_5: %{
      fr: "Classe 5 — Comptes financiers",
      ar: "الصنف 5 — الحسابات المالية",
      en: "Class 5 — Financial accounts"
    },
    class_6: %{fr: "Classe 6 — Charges", ar: "الصنف 6 — الأعباء", en: "Class 6 — Expenses"},
    class_7: %{fr: "Classe 7 — Produits", ar: "الصنف 7 — المنتوجات", en: "Class 7 — Income"},
    chart_note: %{
      fr:
        "Comptes principaux de l'arrêté du 26 juillet 2008 ; tout sous-compte (ex. 41100012) est admis. Soldes sur tous les exercices, sous-comptes compris.",
      ar:
        "الحسابات الرئيسية لقرار 26 يوليو 2008؛ يُقبل أي حساب فرعي (مثل 41100012). الأرصدة لكل السنوات المالية، بما فيها الحسابات الفرعية.",
      en:
        "Headline accounts of the Arrêté of 26 July 2008; any sub-account (e.g. 41100012) is accepted. Balances cover every year, sub-accounts included."
    },

    # -- recettes -------------------------------------------------------------------------
    nav_invoices: %{fr: "Factures", ar: "الفواتير", en: "Invoices"},
    title_invoices: %{
      fr: "Factures à comptabiliser",
      ar: "فواتير للتسجيل المحاسبي",
      en: "Invoices to recognize"
    },
    invoices_empty: %{
      fr: "Aucune facture émise pour cette entité.",
      ar: "لا توجد فواتير صادرة لهذا الكيان.",
      en: "No invoices issued for this entity."
    },
    invoices_note: %{
      fr:
        "Factures émises et signées au registre (InvoiceIssued). La constatation porte sur le montant intégral, sans TVA : 411 au débit, 706 au crédit, journal VE. C'est le seul traitement admis à ce jour.",
      ar:
        "الفواتير الصادرة والموقعة في السجل (InvoiceIssued). يشمل الإثبات المبلغ كاملًا دون رسم: 411 مدين، 706 دائن، يومية VE. وهي المعالجة الوحيدة المقبولة حاليًا.",
      en:
        "Invoices issued and signed on the ledger (InvoiceIssued). Recognition is for the full amount, without VAT: debit 411, credit 706, journal VE. That is the only treatment admitted so far."
    },
    col_invoice: %{fr: "Facture", ar: "الفاتورة", en: "Invoice"},
    col_member: %{fr: "Client", ar: "الزبون", en: "Customer"},
    col_amount: %{fr: "Montant", ar: "المبلغ", en: "Amount"},
    col_recognition: %{fr: "Comptabilisation", ar: "التسجيل المحاسبي", en: "Recognition"},
    recognized_by: %{
      fr: "comptabilisée, écriture n° %{n}",
      ar: "مسجّلة، القيد رقم %{n}",
      en: "recognized, entry no. %{n}"
    },
    recognize: %{fr: "Comptabiliser", ar: "تسجيل محاسبي", en: "Recognize"},
    recognize_button: %{
      fr: "Comptabiliser la facture %{invoice}",
      ar: "تسجيل الفاتورة %{invoice}",
      en: "Recognize invoice %{invoice}"
    },

    # -- bilan detail, clôtures -------------------------------------------------------------
    bilan_accounts: %{fr: "%{n} compte(s)", ar: "%{n} حساب", en: "%{n} account(s)"},
    result_line: %{
      fr: "Résultat de l'exercice (classes 6 et 7)",
      ar: "نتيجة السنة المالية (الصنفان 6 و7)",
      en: "Result for the year (classes 6 and 7)"
    },
    closures: %{fr: "Clôtures", ar: "الإقفالات", en: "Year-end closes"},
    closures_empty: %{
      fr: "Aucun exercice clôturé.",
      ar: "لم تُقفل أي سنة مالية.",
      en: "No financial year closed yet."
    },
    col_year: %{fr: "Exercice", ar: "السنة المالية", en: "Year"},
    col_closed_at: %{fr: "Clôturé au", ar: "مقفل في", en: "Closed at"},
    col_pv: %{fr: "Procès-verbal", ar: "المحضر", en: "Minutes"},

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
    err_missing_piece: %{
      fr: "pièce justificative manquante",
      ar: "الوثيقة الثبوتية مفقودة",
      en: "supporting document missing"
    },
    err_missing_id: %{fr: "identifiant manquant", ar: "المعرّف مفقود", en: "identifier missing"},
    err_invalid_lines: %{fr: "lignes invalides", ar: "أسطر غير صالحة", en: "invalid lines"},
    err_invalid_entry_lines: %{
      fr: "Lignes d'écriture invalides : chacune porte un sens, un compte et un montant.",
      ar: "أسطر قيد غير صالحة: يحمل كل سطر جهة وحسابًا ومبلغًا.",
      en: "Invalid entry lines: each needs a side, an account and an amount."
    },
    err_missing_document: %{
      fr: "Pièce justificative manquante ou invalide.",
      ar: "الوثيقة الثبوتية مفقودة أو غير صالحة.",
      en: "Supporting document missing or invalid."
    },
    err_missing_reversal_target: %{
      fr: "L'écriture à contrepasser est introuvable.",
      ar: "القيد المراد إلغاؤه غير موجود.",
      en: "The entry to reverse was not found."
    },
    err_period_closed: %{
      fr: "Période clôturée : aucune écriture datée du %{date} ou avant n'est admise.",
      ar: "فترة مقفلة: لا يُقبل أي قيد مؤرخ في %{date} أو قبله.",
      en: "Period closed: no entry dated %{date} or earlier is admitted."
    },
    err_cannot_reopen: %{
      fr: "Une période clôturée au %{date} ne peut être rouverte.",
      ar: "لا يمكن إعادة فتح فترة مقفلة في %{date}.",
      en: "A period closed at %{date} cannot be reopened."
    },
    err_id_conflict: %{
      fr: "Une autre écriture porte déjà ce numéro.",
      ar: "يحمل قيد آخر هذا الرقم بالفعل.",
      en: "Another entry already has this number."
    },
    err_unknown_command: %{
      fr: "Opération inconnue.",
      ar: "عملية غير معروفة.",
      en: "Unknown operation."
    },
    err_scf_book_not_open: %{
      fr: "Aucun livre SCF n'est ouvert pour cette entité.",
      ar: "لا يوجد دفتر مفتوح لهذا الكيان.",
      en: "No SCF book is open for this entity."
    },
    err_missing_entity: %{
      fr: "Entité absente de l'opération.",
      ar: "الكيان غير مذكور في العملية.",
      en: "The operation names no entity."
    },
    err_scf_command_replay: %{
      fr: "Ce formulaire a déjà été soumis.",
      ar: "سبق إرسال هذه الاستمارة.",
      en: "This form was already submitted."
    },
    err_unknown_invoice: %{
      fr: "Facture introuvable dans ce livre.",
      ar: "الفاتورة غير موجودة في هذا الدفتر.",
      en: "Invoice not found in this book."
    },
    err_invoice_already_recognized: %{
      fr: "Cette facture est déjà comptabilisée.",
      ar: "سبق تسجيل هذه الفاتورة محاسبيًا.",
      en: "This invoice is already recognized."
    },
    err_missing_invoice_evidence: %{
      fr: "La facture citée ne correspond à aucune facture signée de ce livre.",
      ar: "الفاتورة المذكورة لا تطابق أي فاتورة موقعة في هذا الدفتر.",
      en: "The invoice cited matches no signed invoice in this book."
    },
    err_unsupported_tva_treatment: %{
      fr: "Seule la constatation sans TVA est admise à ce jour.",
      ar: "لا يُقبل حاليًا إلا الإثبات دون رسم.",
      en: "Only recognition without VAT is admitted so far."
    },
    err_invalid_tva_input: %{
      fr: "Indiquez un montant (ex. 1 234,56) et une date.",
      ar: "أدخل مبلغًا (مثل 1 234,56) وتاريخًا.",
      en: "Give an amount (e.g. 1,234.56) and a date."
    },
    err_no_rate_in_force: %{
      fr: "Aucun taux de TVA connu à cette date.",
      ar: "لا يوجد معدل معروف في هذا التاريخ.",
      en: "No VAT rate is known at that date."
    },
    err_other: %{fr: "Refusé : %{reason}", ar: "مرفوض: %{reason}", en: "Refused: %{reason}"},
    # -- HTML Clay view and its chat -----------------------------------------------------
    clay_invalid_layout: %{
      fr: "Cette disposition de la vue n'est pas valide.",
      ar: "تخطيط العرض هذا غير صالح.",
      en: "This view layout is not valid."
    },
    clay_assistant_disabled: %{
      fr: "L'assistant est désactivé sur ce poste (SCF_ASSISTANT=on et une clé API sont requis).",
      ar: "المساعد معطّل على هذا الجهاز (يلزم SCF_ASSISTANT=on ومفتاح API).",
      en: "The assistant is off on this machine (it needs SCF_ASSISTANT=on and an API key)."
    },
    clay_refused: %{
      fr: "L'assistant a refusé cette demande.",
      ar: "رفض المساعد هذا الطلب.",
      en: "The assistant declined this request."
    },
    clay_invalid_request: %{
      fr: "Demande invalide.",
      ar: "طلب غير صالح.",
      en: "Invalid request."
    },
    clay_assistant_unavailable: %{
      fr: "L'assistant est indisponible pour le moment ; la vue est inchangée.",
      ar: "المساعد غير متاح حاليًا؛ لم يتغير العرض.",
      en: "The assistant is unavailable right now; the view is unchanged."
    },
    chat_placeholder: %{
      fr: "Posez une question sur les comptes, ou demandez une autre vue…",
      ar: "اطرح سؤالًا عن الحسابات، أو اطلب عرضًا آخر…",
      en: "Ask about the books, or ask for a different view…"
    },
    chat_send: %{fr: "Envoyer", ar: "إرسال", en: "Send"},
    chat_working: %{
      fr: "L'assistant travaille…",
      ar: "المساعد يعمل…",
      en: "The assistant is working…"
    },
    chat_notice: %{
      fr:
        "Vos messages et les données comptables que lit l'assistant sont envoyés à l'API Claude (Anthropic).",
      ar:
        "تُرسل رسائلك والبيانات المحاسبية التي يقرؤها المساعد إلى واجهة Claude البرمجية (Anthropic).",
      en:
        "Your messages and the book data the assistant reads are sent to the Claude API (Anthropic)."
    },
    chat_helper_missing: %{
      fr: "Ouvrez ce fichier dans HTML Clay et autorisez le programme scf-assistant.",
      ar: "افتح هذا الملف في HTML Clay واسمح لبرنامج scf-assistant.",
      en: "Open this file in HTML Clay and allow the scf-assistant program."
    },
    truncated_note: %{
      fr: "Liste tronquée : affinez la période ou le filtre.",
      ar: "القائمة مختصرة: ضيّق الفترة أو عامل التصفية.",
      en: "List truncated: narrow the window or filter."
    },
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

  @doc "Displayed wall-clock time, 24-hour."
  def time(_, %DateTime{} = t), do: Calendar.strftime(t, "%H:%M")

  @doc "Displayed date and time."
  def datetime(l, %DateTime{} = t), do: date(l, DateTime.to_date(t)) <> " " <> time(l, t)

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

  def message(locale, {reason, %Date{} = d}) when reason in [:period_closed, :cannot_reopen],
    do: t(locale, :"err_#{reason}", date: date(locale, d))

  def message(locale, {:id_conflict, _}), do: t(locale, :err_id_conflict)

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

  defp entry_error(l, e)
       when e in [
              :fewer_than_two_lines,
              :invalid_journal,
              :invalid_date,
              :missing_piece,
              :missing_id,
              :invalid_lines
            ],
       do: t(l, :"err_#{e}")

  defp entry_error(l, {:invalid_line, _}), do: t(l, :err_invalid_line)
  defp entry_error(_, e), do: inspect(e)
end
