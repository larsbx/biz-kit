import BizKitDispatchCoreLastMileVectors
import BizKitVectorFile

/-!
# BizKitDispatchCoreLastMileCheck — the last mile's committed vectors, checked by the kernel

Not a default target: the vectors job builds it (formal/vectors/check.sh), so kernel time stays
out of `lake build`. The committed file is a run of `BizKitDispatchCoreLastMile.P`: `checkAll`
holds of it, so by `BizKitVectors.checkAll_sound` every verdict, delta, probe, `inv` token and
final state the file records is what `P.step` computes from `P.initial`. The kernel checks the
file in parts of 50 vectors (`check_parts`), one declaration each, which bounds the memory its
caches take; `checkAll_of_parts` joins them. The literals are `noncomputable`, as the key
fences' are. The limits serve only a failing check: `decide` then re-evaluates the part, outside
the kernel, to report it false.

Pins. The registry's conformance block names this module and `last_mile_vectors_hold`; the
example after it restates the theorem, and `lastMileVectors` is pinned whole by rfl. Their
statements read `lastMileSpec`, which `BizKitDispatchCoreLastMileVectors` pins.
-/

namespace BizKitDispatchCoreLastMile.Conformance

open BizKitVectors

noncomputable def lastMileParts : List Lines :=
  vector_parts% "../../apps/dispatch_core/test/fixtures/formal/last_mile.vec" 50

noncomputable def lastMileVectors : Lines := lastMileParts.flatten

set_option maxRecDepth 1000000 in
set_option maxHeartbeats 0 in
theorem last_mile_vectors_hold : checkAll lastMileSpec lastMileVectors = true :=
  checkAll_of_parts lastMileSpec lastMileParts (by decide +kernel) (by check_parts)

example : checkAll lastMileSpec lastMileVectors = true := last_mile_vectors_hold
example : lastMileVectors = lastMileParts.flatten := rfl

end BizKitDispatchCoreLastMile.Conformance
