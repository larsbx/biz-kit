/-!
# licence_core: the signed encoding is injective and domain-separated

`LicenceCore.Canonical.encode/2` (apps/licence_core/lib/licence_core/canonical.ex)
writes a domain tag, then each field as its byte size in four big-endian bytes
followed by its bytes. A signature covers these bytes, so the licence model's
assumption that "the signature binds every field" (formal/quint/obligations/
licence_core_verification.qnt, R2) needs two facts about the encoding, proved
here for every input rather than tested on some:

* `encode_injective`: under one tag, equal encodings have equal field lists
  (each field shorter than 2³², which `<<byte_size::32>>` requires). So a
  certificate's payload determines its id, licensee, line, date and key id
  strings, and a list's payload its date, key id and sorted ids.
* `tags_separate`: under two tags that differ at a position both have, no two
  field lists encode alike. `licence_tag` and `revocations_tag` differ at
  position 8, so no certificate payload is a revocation list payload
  (`licence_never_list`).
* `never_hawala`: every encoding under a `biz-kit.` tag starts with `biz-kit.`,
  never with Hawala's signing domain `hawala` (ADR 0004 D3), whatever the
  fields.

Bytes are naturals below 256. `encode` is executable, and `vector` pins it to
the bytes the Elixir code produces for the same input (LicenceCore.CanonicalTest).

Not established here: that `Integer.to_string/1` and `Date.to_iso8601/1` are
injective (standard library facts), and Ed25519's unforgeability.
-/

namespace BizKitLicenceCoreEncoding

abbrev Bytes := List Nat

/-- `<<n::32>>`: four big-endian bytes. -/
def be32 (n : Nat) : Bytes :=
  [n / 16777216 % 256, n / 65536 % 256, n / 256 % 256, n % 256]

def unbe32 : Bytes → Nat
  | [a, b, c, d] => a * 16777216 + b * 65536 + c * 256 + d
  | _ => 0

theorem unbe32_be32 {n : Nat} (h : n < 4294967296) : unbe32 (be32 n) = n := by
  simp only [be32, unbe32]; omega

/-- The fields after the tag: each length-prefixed. -/
def fields : List Bytes → Bytes
  | [] => []
  | f :: fs => be32 f.length ++ f ++ fields fs

/-- `Canonical.encode(tag, fields)`. -/
def encode (tag : Bytes) (fs : List Bytes) : Bytes := tag ++ fields fs

/-- Reads `fields` back: four bytes of length, that many bytes, repeat. -/
def decode (bs : Bytes) : Option (List Bytes) :=
  match bs with
  | [] => some []
  | a :: b :: c :: d :: rest =>
    let n := unbe32 [a, b, c, d]
    if n ≤ rest.length then (decode (rest.drop n)).map (rest.take n :: ·) else none
  | _ => none
termination_by bs.length
decreasing_by simp only [List.length_drop, List.length_cons]; omega

/-- Every field fits its 32-bit length prefix. -/
def Fits (fs : List Bytes) : Prop := ∀ f ∈ fs, f.length < 4294967296

theorem decode_cons {f rest : Bytes} (h : f.length < 4294967296) :
    decode (be32 f.length ++ (f ++ rest)) = (decode rest).map (f :: ·) := by
  have hn := unbe32_be32 h
  unfold be32 at hn ⊢
  simp only [List.cons_append, List.nil_append]
  rw [decode]
  simp [hn]

theorem decode_fields : ∀ {fs : List Bytes}, Fits fs → decode (fields fs) = some fs
  | [], _ => by simp [fields, decode]
  | f :: fs, h => by
    rw [fields, List.append_assoc, decode_cons (h f (List.mem_cons_self ..)),
      decode_fields fun g hg => h g (List.mem_cons_of_mem _ hg)]
    rfl

/-- Under one tag the encoding is injective: the payload determines every field. -/
theorem encode_injective {tag : Bytes} {fs gs : List Bytes} (hf : Fits fs) (hg : Fits gs)
    (h : encode tag fs = encode tag gs) : fs = gs := by
  have : fields fs = fields gs := List.append_cancel_left h
  have e := congrArg decode this
  rw [decode_fields hf, decode_fields hg] at e
  exact Option.some.inj e

/-- Two tags that differ at a position both have never encode alike. -/
theorem tags_separate {t u : Bytes} {i : Nat} (ht : i < t.length) (hu : i < u.length)
    (hd : t[i] ≠ u[i]) (fs gs : List Bytes) : encode t fs ≠ encode u gs := by
  intro h
  apply hd
  have := congrArg (fun l : Bytes => l[i]?) h
  simp only [encode, List.getElem?_append_left ht, List.getElem?_append_left hu,
    List.getElem?_eq_getElem ht, List.getElem?_eq_getElem hu, Option.some.injEq] at this
  exact this

/-- A string's bytes. The tags are ASCII, so these are their UTF-8 bytes. -/
def ascii (s : String) : Bytes := s.toList.map Char.toNat

def domain : Bytes := ascii "biz-kit."
def licence_tag : Bytes := ascii "biz-kit.licence.v1"
def revocations_tag : Bytes := ascii "biz-kit.revocations.v1"
def hawala : Bytes := ascii "hawala"

/-- A certificate payload is never a revocation list payload. -/
theorem licence_never_list (fs gs : List Bytes) :
    encode licence_tag fs ≠ encode revocations_tag gs :=
  tags_separate (i := 8) (by decide) (by decide) (by decide) fs gs

/-- Every encoding under a `biz-kit.` tag starts with `biz-kit.`, never `hawala`. -/
theorem never_hawala {tag : Bytes} (ht : domain <+: tag) (fs : List Bytes) :
    domain <+: encode tag fs ∧ ¬ hawala <+: encode tag fs := by
  have hd : domain <+: encode tag fs := ht.trans (List.prefix_append tag (fields fs))
  refine ⟨hd, fun hh => ?_⟩
  -- Both are prefixes of one list, so the shorter (`hawala`) is a prefix of `biz-kit.`.
  have := List.prefix_of_prefix_length_le hh hd (by decide)
  exact absurd this (by decide)

theorem licence_tag_in_domain : domain <+: licence_tag := by decide
theorem revocations_tag_in_domain : domain <+: revocations_tag := by decide

/-- The vector LicenceCore.CanonicalTest checks against the Elixir encoder. -/
theorem vector : encode (ascii "biz-kit.t") [ascii "a", []] =
    [98, 105, 122, 45, 107, 105, 116, 46, 116, 0, 0, 0, 1, 97, 0, 0, 0, 0] := by decide

end BizKitLicenceCoreEncoding
