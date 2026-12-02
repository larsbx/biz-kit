// check_coverage.sh --self-test fixture, not an obligation model. With
// invariant obligation and witness deepWitness every check passes once the
// witness depth is at least 8: n = 8 is reached at step 8, so simulation
// (25 steps) finds it, and Apalache only within 8 steps. rangeWitness is
// reached at step 8 too, but Apalache rejects it (range needs constant
// bounds), so only simulation can find it. earlyWitness is reached at step 8
// in the guarded main but at step 4 in the unguarded control, so a witness
// check run on the control would pass at depth 6. No module is named after the
// file, so a check that drops --main fails: Quint has no default module to run.
module deep_witness_spec {
  const GUARDED: bool
  var n: int
  action init = n' = 0
  action step = n' = if (GUARDED and n >= 8) n else n + 1
  val obligation = n <= 8
  val deepWitness = n < 8
  val rangeWitness = range(0, n).length() < 8
  val earlyWitness = n < (if (GUARDED) 8 else 4)
}
module deep_witness_guarded { import deep_witness_spec(GUARDED = true).* }
module deep_witness_unguarded { import deep_witness_spec(GUARDED = false).* }
