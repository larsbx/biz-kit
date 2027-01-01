import BizKitGroupBuyCoreBindingVectors
import BizKitVectorFile

/-!
# BizKitGroupBuyCoreBindingCheck — the binding round's committed vectors, checked by the kernel

Not a default target: the vectors job builds it (formal/vectors/check.sh), so kernel time stays
out of `lake build`. The committed file is a run of `BizKitGroupBuyCoreBinding.P`: `checkAll`
holds of it, so by `BizKitVectors.checkAll_sound` every verdict, delta, probe, `inv` token and
final state the file records is what `P.step` computes from `P.initial`. The kernel checks the
file in parts of 50 vectors (`check_parts`), one declaration each, which bounds the memory its
caches take; `checkAll_of_parts` joins them. The literals are `noncomputable`, as the last
mile's are. The limits serve only a failing check: `decide` then re-evaluates the part, outside
the kernel, to report it false.

Pins. The registry's conformance block names this module and `binding_vectors_hold`; the
example after it restates the theorem, and `bindingVectors` is pinned whole by rfl. Their
statements read `bindingSpec`, which `BizKitGroupBuyCoreBindingVectors` pins.
-/

namespace BizKitGroupBuyCoreBinding.Conformance

open BizKitVectors

noncomputable def bindingParts : List Lines :=
  vector_parts% "../../apps/group_buy_core/test/fixtures/formal/binding.vec" 50

noncomputable def bindingVectors : Lines := bindingParts.flatten

set_option maxRecDepth 1000000 in
set_option maxHeartbeats 0 in
theorem binding_vectors_hold : checkAll bindingSpec bindingVectors = true :=
  checkAll_of_parts bindingSpec bindingParts (by decide +kernel) (by check_parts)

example : checkAll bindingSpec bindingVectors = true := binding_vectors_hold
example : bindingVectors = bindingParts.flatten := rfl

end BizKitGroupBuyCoreBinding.Conformance
