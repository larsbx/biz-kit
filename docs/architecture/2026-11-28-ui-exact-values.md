# UI exact value contract — Commerce pilot

The offline value checker supports closed objects with separate required and
optional fields, nullable fields, bounded arrays, literal and enum strings,
byte-length bounds, integer intervals and a canonical signed decimal-string
codec. Existing JSON integer wires remain unchanged. Conversion from the
decimal presentation encoding into a JSON number must refuse outside
the safe integer range and the target interval. No implicit float conversion,
currency conversion, or unit conversion exists.

The Commerce catalog mapping checks the actual V1 decoder's nine top-level
fields, nested variants and currency/minor-unit pairs, including duplicate
currencies. It is deliberately only a shape check: merchant and publication
authority remain separate decoder checks and actual persistence still needs
the authenticated serialized writer. The preview is offline, not a host.
Schema policy is hand-authored and source-correspondence tested, not
automatically extracted. Finite controls do not prove full equivalence.

Lean proves the integer interval/safe-wire condition and separation of
presence and nullability in an abstract model. It does not yet prove
decimal text codec round-trip, recursive validation correctness, or decoder
refinement; those are explicit remaining obligations. The tests exercise
the real CommerceCore decoder with its actual money dependency.

SCF additionally maps a bounded, proposed offline journal input with DZD
centimes encoded as signed decimal strings, then requires positive line amounts
and calls Entry.new/1. The fixture checks balanced amounts beyond JavaScript's
safe integer range and refusal of unbalanced entries. The UI candidate limits
are narrower than the domain and do not replace it. No posting or period
admission is claimed.

Remaining: general rational and unit-tagged quantity algebra, full SCF
ledger and statement correspondence, recursive Lean refinement,
Dispatch OpenAPI mapping, Quint authorization, runtime UI. No inventory
mapping-status promotion or new grants, endpoints or writers.
