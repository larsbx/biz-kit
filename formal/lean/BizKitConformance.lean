import BizKitDispatchCoreLastMileCheck
import BizKitGroupBuyCoreBindingCheck
import BizKitKeyFenceCheck
import BizKitVectorFile
import BizKitVectorsSelfTest

/-!
# BizKitConformance — every kernel check of a committed vector file

Imports every other vector library of `formal/lean/proof_ci.py` (`VECTOR_LIBS`): each obligation's
`*Check` module, the vector-file reader and the toy self-test. None is a default target, so no CI
shard replays them; `formal/vectors/check.sh --replay` runs `lake env leanchecker --fresh
BizKitConformance` instead, which replays every such proof with the environment it rests on. The
registry audit (`conformance_root_problems`) requires that this header imports exactly those
libraries.
-/
