// Written by formal/sameness/probe_module.py for the S2 sameness link.
module probe_guarded {
  import tiny_spec(GUARDED = true).* from "./tiny"
  // Quint's value of each predicate at the state before this one; empty at init,
  // which cannot read the state it assigns.
  var probe: str -> bool
  action probeInit = all { init, probe' = Map() }
  action probeStep = all { step, probe' = Map("obligation" -> obligation, "pairWitness" -> pairWitness) }
}
