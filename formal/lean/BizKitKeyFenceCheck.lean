import BizKitKeyFenceVectors
import BizKitVectorFile

/-!
# BizKitKeyFenceCheck — the key fence's committed vectors, checked by the kernel

Not a default target: the vectors job builds it (formal/vectors/check.sh), so kernel time stays
out of `lake build`. Each link's committed file is a run of `BizKitKeyFence.P`: `checkAll`
holds of it, so by `BizKitVectors.checkAll_sound` every verdict, delta, probe, `inv` token and
final state the file records is what `P.pstep` computes from the vector's initial state. The
kernel checks each file in parts of 50 vectors (`check_parts`), one declaration each, which
bounds the memory its caches take; `checkAll_of_parts` joins them. The literals are
`noncomputable`: compiling them panicked (measured). The limits serve only a failing check:
`decide` then re-evaluates the part, outside the kernel, to report it false.
-/

namespace BizKitKeyFence.Conformance

open BizKitVectors

noncomputable def coopParts : List Lines :=
  vector_parts% "../../apps/coop_substrate/test/fixtures/formal/key_fence.vec" 50

noncomputable def coopVectors : Lines := coopParts.flatten

set_option maxRecDepth 1000000 in
set_option maxHeartbeats 0 in
theorem coop_vectors_hold : checkAll coopSpec coopVectors = true :=
  checkAll_of_parts coopSpec coopParts (by decide +kernel) (by check_parts)

noncomputable def restaurantParts : List Lines :=
  vector_parts% "../../apps/restaurant_core/test/fixtures/formal/key_fence.vec" 50

noncomputable def restaurantVectors : Lines := restaurantParts.flatten

set_option maxRecDepth 1000000 in
set_option maxHeartbeats 0 in
theorem restaurant_vectors_hold : checkAll restaurantSpec restaurantVectors = true :=
  checkAll_of_parts restaurantSpec restaurantParts (by decide +kernel) (by check_parts)

end BizKitKeyFence.Conformance
